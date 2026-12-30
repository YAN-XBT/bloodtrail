"""Optional interoperability and timing check: uv run --with 'mcp==1.30.0' agent/benchmark.py"""
import asyncio
import json
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

BT = str(Path(__file__).resolve().parents[1] / "out/agent" / ("bt-agent.exe" if os.name == "nt" else "bt-agent"))


async def measure(title, repeats, fn):
    durations, sizes = [], []
    for _ in range(repeats):
        start = time.perf_counter()
        data = await fn()
        durations.append((time.perf_counter() - start) * 1000)
        sizes.append(len(data))
    print(f"{title:26} {repeats:2} runs  {statistics.median(durations):8.2f} ms  "
          f"{statistics.median(sizes):7.0f} bytes")


async def run(directory):
    env = dict(os.environ, BT_AGENT_DIR=directory)

    async def command(*args):
        return await asyncio.to_thread(subprocess.check_output, args, env=env, timeout=15)

    if sys.platform == "darwin":
        await measure("vm_stat", 10, lambda: command("vm_stat"))
        await measure("df -k /", 10, lambda: command("df", "-k", "/"))
        await measure("ps (all processes)", 10, lambda: command("ps", "-axo", "pid,pcpu,rss,comm"))
        await measure("top -l 2 -n 0", 3, lambda: command("top", "-l", "2", "-n", "0"))
    await measure("direct status", 5, lambda: command(BT, "status"))
    await measure("memory --top 5", 10, lambda: command(BT, "memory", "--top", "5"))
    params = StdioServerParameters(command=BT, args=["mcp"], env={"BT_AGENT_DIR": directory})
    async with stdio_client(params) as (reader, writer):
        async with ClientSession(reader, writer) as session:
            await session.initialize()
            tools = (await session.list_tools()).tools
            assert len(tools) == 6

            async def call(name="system_status", **kwargs):
                result = await session.call_tool(name, kwargs)
                assert not result.isError
                payload = result.content[0].text
                data = json.loads(payload)
                if name == "system_status":
                    assert data["source"] == "collector" and 0 <= data["cpu_percent"] <= 100
                return payload.encode()

            for tool in tools:
                args = {"app": "bt-agent"} if tool.name in ("app_details", "network_connections") else {}
                await call(tool.name, **args)
            assert json.loads(await command(BT, "status"))["source"] == "collector"
            await measure("shared CLI status", 25, lambda: command(BT, "status"))
            await measure("warm MCP system_status", 25, call)
            # Confirm the collector continues to sample while its stdio loop is idle.
            await asyncio.sleep(2.2)
            history = json.loads(await call("resource_history", minutes=1))
            assert history["samples"][-1]["count"] >= 2
            assert history["samples"][-1]["cpu_peak_percent"] is not None
            print("PASS: SDK initialization, discovery, six calls, shared history")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        asyncio.run(run(tmp))
