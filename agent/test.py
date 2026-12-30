"""Black-box checks against the native CLI, shared collector and stdio transport."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import unittest

WINDOWS = os.name == "nt"
LINUX = sys.platform.startswith("linux")
BT = Path(__file__).resolve().parents[1] / "out/agent" / ("bt-agent.exe" if WINDOWS else "bt-agent")


class Agent(unittest.TestCase):
    def setUp(self):
        self.assertTrue(BT.is_file(), "build bt-agent first")
        # A separate, short socket path keeps tests independent of a running collector.
        tmp = tempfile.TemporaryDirectory(dir=os.environ.get("TMPDIR"))
        self.addCleanup(tmp.cleanup)
        self.env = dict(os.environ, BT_AGENT_DIR=tmp.name)

    def cli(self, *args, error=False):
        p = subprocess.run([BT, *args], env=self.env, capture_output=True, timeout=10)
        if error:
            self.assertNotEqual(p.returncode, 0)
            self.assertTrue(p.stderr)
            return
        self.assertEqual(p.returncode, 0, p.stderr)
        return json.loads(p.stdout)

    def child(self, cmd):
        p = subprocess.Popen([BT, cmd], env=self.env, stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, text=True)
        def stop():
            if p.poll() is None:
                p.terminate()
                p.wait(timeout=5)
            p.stdin.close()
            p.stdout.close()
        self.addCleanup(stop)
        return p

    def test_metrics(self):
        status = self.cli("status", "--json")
        self.assertEqual(status["source"], "direct")
        self.assertTrue(0 <= status["cpu_percent"] <= 100)
        self.assertEqual(status["platform"], "windows" if WINDOWS else "linux" if LINUX else "macos")
        total = status["memory_total_bytes"]
        if LINUX:
            mem = dict(line.split(":", 1) for line in Path("/proc/meminfo").read_text().splitlines())
            self.assertEqual(total, int(mem["MemTotal"].split()[0]) * 1024)
            self.assertGreaterEqual(status["swap_used_bytes"], 0)
            self.assertIsNone(status["memory_pressure"])
            psi = status["memory_psi_some_avg10_percent"]
            if os.access("/proc/pressure/memory", os.R_OK):
                self.assertIsNotNone(psi)
                self.assertTrue(0 <= psi <= 100)
            else:
                self.assertIsNone(psi)
            self.assertEqual(status["disk_total_bytes"], os.statvfs("/").f_blocks * os.statvfs("/").f_frsize)
        elif not WINDOWS:
            self.assertEqual(total, int(subprocess.check_output(["sysctl", "-n", "hw.memsize"])))
        else:
            self.assertIsNone(status["memory_pressure"])
            self.assertIsNone(status["swap_used_bytes"])
        self.assertTrue(0 < status["memory_used_bytes"] <= total)
        self.assertIn("swap_used_bytes", status)
        self.assertIn("memory_pressure", status)
        self.assertGreater(self.cli("disk")["disk_free_bytes"], 0)
        self.assertIn("findings", self.cli("diagnose"))
        self.assertEqual(self.cli("history")["samples"], [])
        self.assertEqual(set(self.cli("disk")), {"disk_total_bytes", "disk_free_bytes"})
        self.assertEqual(set(self.cli("memory")), {"memory_total_bytes", "memory_used_bytes",
                                                  "memory_pressure", "swap_used_bytes", "memory_psi_some_avg10_percent"})

    def test_processes(self):
        for key, field in (("cpu", "cpu_percent"), ("memory", "footprint_bytes")):
            rows = self.cli(key, "--top", "3")["processes"]
            self.assertTrue(1 <= len(rows) <= 3)
            values = [r[field] for r in rows]
            self.assertEqual(values, sorted(values, reverse=True))
            if key == "cpu":
                self.assertTrue(all(0 <= r[field] <= 100 for r in rows))
        rows = self.cli("app", "--app", "bt-agent")["processes"]
        self.assertTrue(any(r["app"].lower() == "bt-agent" for r in rows))
        self.assertNotIn("address", json.dumps(self.cli("network", "--app", "python")))
        self.assertEqual(self.cli("app", "--app", "no-such-app-99z87")["processes"], [])

    @unittest.skipUnless(LINUX, "Linux procfs command names")
    def test_linux_comm(self):
        # A comm may contain a right parenthesis, whitespace and a newline.
        original = Path("/proc/self/comm").read_text().rstrip("\n")
        try:
            Path("/proc/self/comm").write_text("bt ) odd\nname")
            rows = self.cli("app", "--app", "bt ) odd")["processes"]
            row = next(r for r in rows if r["pid"] == os.getpid())
            self.assertEqual(row["process"], "bt ) odd\nname")
            self.assertGreater(row["footprint_bytes"], 0)
        finally:
            Path("/proc/self/comm").write_text(original)

    def test_flags(self):
        for args in [("kill",), ("cpu", "--top", "-1"), ("memory", "--top", "51"),
                     ("disk", "--app", "x"), ("app",), ("network", "--app", " "),
                     ("history", "--last", "2h"), ("status", "--unknown")]:
            self.cli(*args, error=True)

    def test_loopback(self):
        # A local fixture, no external traffic. Only the explicit flag may reveal the endpoint.
        self.check_peer(socket.AF_INET, "127.0.0.1")

    @unittest.skipUnless(LINUX and socket.has_ipv6, "Linux tcp6 parser")
    def test_linux_ipv6(self):
        self.check_peer(socket.AF_INET6, "::1")

    def check_peer(self, family, host):
        with socket.socket(family) as listener:
            try:
                listener.bind((host, 0))
            except OSError:
                if family == socket.AF_INET6:
                    self.skipTest("IPv6 loopback unavailable")
                raise
            listener.listen()
            with socket.create_connection((host, listener.getsockname()[1])) as client:
                args = ["network", "--app", "python", "--top", "50"]
                self.assertNotIn("peers", json.dumps(self.cli(*args)))
                rows = self.cli(*args, "--addresses")["processes"]
                peer = {"address": host, "port": client.getpeername()[1]}
                self.assertTrue(any(peer in r["peers"] for r in rows if r["pid"] == os.getpid()))

    def test_shared(self):
        server = self.child("serve")
        self.assertEqual(server.stdout.readline().strip(), "ready")
        self.cli("serve", error=True)
        status = self.cli("status")
        self.assertEqual(status["source"], "collector")
        self.assertLess(status["sample_age_ms"], 6000)
        self.assertTrue(self.cli("history", "--last", "30m")["samples"])
        self.assertEqual(self.cli("diagnose")["status"]["source"], "collector")
        server.terminate()
        server.wait(timeout=5)
        self.assertEqual(self.cli("status")["source"], "direct")
        # A stale socket after an abrupt exit should not prevent restarting.
        self.assertEqual(self.child("serve").stdout.readline().strip(), "ready")

    def test_external_collector(self):
        server = self.child("serve")
        self.assertEqual(server.stdout.readline().strip(), "ready")
        self.check_stdio()
        self.assertEqual(self.cli("status")["source"], "collector")

    @unittest.skipIf(WINDOWS, "Windows uses a local named pipe with a per-user ACL")
    def test_insecure_directory(self):
        os.chmod(self.env["BT_AGENT_DIR"], 0o755)
        self.cli("serve", error=True)

    def test_stdio(self):
        self.check_stdio()

    def check_stdio(self):
        p = self.child("mcp")
        def rpc(method, params=None, notify=False):
            msg = {"jsonrpc": "2.0", "method": method, "params": params or {}}
            if not notify:
                msg["id"] = 1
            p.stdin.write(json.dumps(msg) + "\n")
            p.stdin.flush()
            if not notify:
                reply = json.loads(p.stdout.readline())
                self.assertEqual(reply["id"], 1)
                return reply
        self.assertIn("error", rpc("tools/list"))
        init = rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                  "clientInfo": {"name": "tests", "version": "1"}})
        self.assertEqual(init["result"]["protocolVersion"], "2025-06-18")
        rpc("notifications/initialized", notify=True)
        self.assertEqual(rpc("ping")["result"], {})
        p.stdin.write("not-json\n")
        p.stdin.flush()
        self.assertEqual(json.loads(p.stdout.readline())["error"]["code"], -32700)
        tools = rpc("tools/list")["result"]["tools"]
        self.assertEqual(len(tools), 6)
        for tool in tools:
            self.assertTrue(tool["annotations"]["readOnlyHint"])
            name = tool["name"]
            args = {"app": "python"} if name in ("app_details", "network_connections") else {}
            result = rpc("tools/call", {"name": name, "arguments": args})["result"]
            self.assertFalse(result.get("isError"))
            self.assertIsInstance(json.loads(result["content"][0]["text"]), dict)
        for args in [{"limit": True}, {"limit": 999}, {"limit": 1.5}, {"sort": "bad"}, {"extra": 1}]:
            self.assertIn("error", rpc("tools/call", {"name": "top_processes", "arguments": args}))
        self.assertIn("error", rpc("tools/call", {"name": "kill"}))
        denied = rpc("tools/call", {"name": "network_connections",
                                    "arguments": {"app": "bt-agent", "include_addresses": True}})
        self.assertIn("error", denied)
        self.assertEqual(self.cli("status")["source"], "collector")
        # A malformed UTF-8 frame and a valid request in one write.
        bad = b'{"jsonrpc":"2.0","id":9,"method":"\xff"}\n'
        ping = b'{"jsonrpc":"2.0","id":"after","method":"ping"}\n'
        p.stdin.buffer.write(bad + ping)
        p.stdin.buffer.flush()
        self.assertEqual(json.loads(p.stdout.readline())["error"]["code"], -32700)
        self.assertEqual(json.loads(p.stdout.readline())["id"], "after")
        p.stdin.close()
        self.assertEqual(p.wait(timeout=5), 0)


if __name__ == "__main__":
    unittest.main()
