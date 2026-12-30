"""Local query benchmark. Save timings and sizes only, never raw process data."""
import asyncio
import json
import os
from pathlib import Path
import platform
import re
import statistics
import subprocess
import sys
import tempfile
import time

import psutil
import tiktoken
from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

from benchmark import BT

CORE = ("cpu_percent", "memory_used_bytes", "memory_total_bytes", "disk_free_bytes", "disk_total_bytes")
WINDOWS = os.name == "nt"
MAC = sys.platform == "darwin"
ENV = dict(os.environ, LC_ALL="C")


def compact(value):
    return json.dumps(value, separators=(",", ":"), ensure_ascii=False).encode()


def project(task, data):
    if task == "top":
        return [{"pid": p["pid"], "name": p["process"], "bytes": p["footprint_bytes"]}
                for p in data["processes"]]
    return {k: data[k] for k in (CORE if task == "status" else CORE[-2:])}


def df(raw):
    fields = raw.splitlines()[-1].split()
    return {"disk_total_bytes": int(fields[-5]) * 1024, "disk_free_bytes": int(fields[-3]) * 1024}


def mac_used(raw):
    def value(label):
        return int(re.search(label + rb"\s*(\d+)", raw)[1])
    return value(b"page size of") * (max(0, value(b"Anonymous pages:") - value(b"Pages purgeable:"))
                                    + value(b"Pages wired down:") + value(b"Pages occupied by compressor:"))


def linux_cpu(start, end):
    def counters(raw):
        return list(map(int, raw.split()[1:9]))
    delta = [b - a for a, b in zip(counters(start), counters(end))]
    return round(100 * (1 - (delta[3] + delta[4]) / sum(delta)), 1)


def ps_rows(raw):
    rows = []
    for line in raw.decode(errors="replace").splitlines():
        fields = line.split(None, 2)
        if len(fields) == 3 and fields[0].isdigit() and fields[1].isdigit():
            rows.append({"pid": int(fields[0]), "name": os.path.basename(fields[2]), "bytes": int(fields[1]) * 1024})
    return sorted(rows, key=lambda row: row["bytes"], reverse=True)[:5]


def command(*args, env=ENV):
    return subprocess.check_output(args, env=env, timeout=30)


def windows(task):
    # One fresh inbox PowerShell process per query, even for combined status.
    prefix = r"""
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
"""
    disk = r"""
$d = [IO.DriveInfo]::new($env:SystemDrive)
$v = [ordered]@{disk_free_bytes=$d.AvailableFreeSpace; disk_total_bytes=$d.TotalSize}
"""
    scripts = {
        "disk": disk + "$v | ConvertTo-Json -Compress",
        "status": r"""
$cpu = [Diagnostics.PerformanceCounter]::new('Processor','% Processor Time','_Total')
$null = $cpu.NextValue()
Start-Sleep -Milliseconds 250
$busy = $cpu.NextValue()
$m = Get-CimInstance Win32_OperatingSystem
""" + disk + r"""
$v.cpu_percent = [Math]::Round($busy,1)
$v.memory_total_bytes = $m.TotalVisibleMemorySize * 1024
$v.memory_used_bytes = ($m.TotalVisibleMemorySize - $m.FreePhysicalMemory) * 1024
$v | ConvertTo-Json -Compress
""",
        "top": r"""
$who = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$mine = @{}
Get-Process -IncludeUserName | Where-Object UserName -eq $who | ForEach-Object { $mine[$_.Id] = $_.ProcessName }
$rows = @(Get-CimInstance Win32_PerfFormattedData_PerfProc_Process |
    Where-Object { $mine.ContainsKey([int]$_.IDProcess) } |
    Sort-Object WorkingSetPrivate -Descending | Select-Object -First 5 |
    ForEach-Object { [ordered]@{ pid=$_.IDProcess; name=$mine[[int]$_.IDProcess]; bytes=$_.WorkingSetPrivate } })
ConvertTo-Json -Compress -InputObject $rows
"""
    }
    raw = command("powershell.exe", "-NoProfile", "-NonInteractive", "-Command", prefix + scripts[task])
    return raw, json.loads(raw.decode("utf-8-sig"))


def native(task):
    if WINDOWS:
        return windows(task)
    if task == "top":
        raw = command("ps", "-U", str(os.getuid()), "-o", "pid=,rss=,comm=")
        return raw, ps_rows(raw)
    if task == "disk":
        raw = command("df", "-Pk", "/")
        return raw, df(raw)
    if MAC:
        top = command("top", "-l", "2", "-s", "1", "-n", "0")
        busy = round(100 - float(re.findall(rb"([\d.]+)% idle", top)[-1]), 1)
        vm = command("vm_stat")
        ram = command("sysctl", "-n", "hw.memsize")
        used, total = mac_used(vm), int(ram)
        raw = top + vm + ram
    else:
        start = command("head", "-1", "/proc/stat")
        time.sleep(0.25)
        end = command("head", "-1", "/proc/stat")
        busy = linux_cpu(start, end)
        ram = command("awk", "/^Mem(Total|Available):/ {print $2}", "/proc/meminfo")
        total, available = [int(kb) * 1024 for kb in ram.split()]
        used = total - available
        raw = start + end + ram
    disk = command("df", "-Pk", "/")
    return raw + disk, {"cpu_percent": busy, "memory_used_bytes": used, "memory_total_bytes": total, **df(disk)}


def library():
    # Same 250 ms CPU interval without launching tools. Memory accounting varies by OS.
    busy = psutil.cpu_percent(interval=0.25)
    ram = psutil.virtual_memory()
    disk = psutil.disk_usage(os.environ["SystemDrive"] + "\\" if WINDOWS else "/")
    data = dict(zip(CORE, [busy, ram.total - ram.available, ram.total, disk.free, disk.total]))
    return compact(data), data


def blood(task, raw, expected=None):
    data = json.loads(raw)
    if expected:
        assert data["source"] == expected and 0 <= data["sample_age_ms"] <= 6000
    return raw, project(task, data)


def record(task, start, raw, data, encoding):
    elapsed = (time.perf_counter_ns() - start) / 1e6
    if task == "top":
        assert 1 <= len(data) <= 5 and data[0]["bytes"] > 0
    else:
        assert 0 < data["disk_free_bytes"] <= data["disk_total_bytes"]
        if task == "status":
            assert 0 <= data["cpu_percent"] <= 100
            assert 0 < data["memory_used_bytes"] <= data["memory_total_bytes"]
    trimmed = compact(data)
    def tokens(blob):
        return len(encoding.encode_ordinary(blob.decode(errors="replace")))
    return dict(ms=elapsed, bytes=len(raw), tokens=tokens(raw),
                projected_bytes=len(trimmed), projected_tokens=tokens(trimmed))


def summarize(results, label, rows):
    row = {k: round(statistics.median(r[k] for r in rows), 4) for k in rows[0]}
    row["n"] = len(rows)
    results[label] = row
    print(label, json.dumps(row), flush=True)


def idle(pid):
    proc = psutil.Process(pid)
    def cpu():
        t = proc.cpu_times()
        return t.user + t.system
    start = time.monotonic()
    base = cpu()
    rss = []
    for _ in range(60):
        time.sleep(1)
        rss.append(proc.memory_info().rss)
    elapsed = time.monotonic() - start
    seconds = cpu() - base
    return dict(elapsed_s=round(elapsed, 2), cpu_ms=round(seconds*1000, 3),
                one_core_pct=round(100*seconds/elapsed, 4), median_rss_mib=round(statistics.median(rss)/2**20, 2),
                peak_sampled_rss_mib=round(max(rss)/2**20, 2))


async def run(directory):
    encoding = tiktoken.get_encoding("o200k_base")
    results = {"system": platform.system(), "arch": platform.machine(), "tokenizer": encoding.name}
    print(results, flush=True)
    env = dict(ENV, BT_AGENT_DIR=directory)

    def measure(label, task, n, fn):
        rows = []
        for i in range(n + 1):
            start = time.perf_counter_ns()
            raw, data = fn()
            row = record(task, start, raw, data, encoding)
            if i:
                rows.append(row)
        summarize(results, label, rows)

    for task, args, n in [("status", ["status"], 7), ("disk", ["disk"], 10),
                          ("top", ["memory", "--top", "5"], 10)]:
        measure("native_" + task, task, n, lambda: native(task))
        measure("direct_" + task, task, n,
                lambda: blood(task, command(BT, *args, env=env), "direct" if task == "status" else None))
    measure("psutil_status", "status", 7, library)

    with subprocess.Popen([BT, "serve"], env=env, stdout=subprocess.PIPE) as server:
        try:
            assert server.stdout.readline().strip() == b"ready"
            results["idle"] = idle(server.pid)
            print("idle", json.dumps(results["idle"]), flush=True)
            assert sum(b["count"] for b in json.loads(command(BT, "history", env=env))["samples"]) >= 25
            measure("cached_status", "status", 25, lambda: blood("status", command(BT, "status", env=env), "collector"))
        finally:
            server.terminate()
            server.wait(timeout=10)

    params = StdioServerParameters(command=BT, args=["mcp"], env={"BT_AGENT_DIR": directory})
    async with stdio_client(params) as (reader, writer):
        async with ClientSession(reader, writer) as session:
            await session.initialize()
            for task, name, args in [("status", "system_status", {}), ("top", "top_processes", {"sort": "memory"})]:
                rows = []
                for i in range(26):
                    start = time.perf_counter_ns()
                    result = await session.call_tool(name, args)
                    assert not result.isError
                    raw, data = blood(task, result.content[0].text.encode(), "collector" if task == "status" else None)
                    row = record(task, start, raw, data, encoding)
                    if i:
                        rows.append(row)
                summarize(results, "mcp_" + task, rows)
    Path(BT).with_name("compare.json").write_text(json.dumps(results, indent=2) + "\n")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        asyncio.run(run(tmp))
