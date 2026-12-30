# Blood Trail agent tools for Linux, Windows and macOS

Ask for a small JSON result without collecting a full report. The optional `bt-agent` executable uses the app's native readers on Windows and macOS and reads procfs on Linux. All platforms share the CLI, MCP, history and diagnostics in Blood. The existing `bt` report, release packaging and desktop app are unchanged.

## Build and run

Use Blood 0.0.25 on Linux (x86-64 or ARM64, glibc and C build tools), Windows x64 (Git Bash) or macOS 15+ (Apple silicon with Xcode Command Line Tools). Run from the repository root:

```sh
bash agent/build.sh
out/agent/bt-agent status --json
out/agent/bt-agent serve
```

The output is `out/agent/bt-agent.exe` on Windows and `out/agent/bt-agent` on Linux and macOS. Git Bash accepts the commands above without `.exe`. `serve` runs in the foreground. Leave it running to share measurements across CLI and MCP clients. Stop it with Ctrl-C. No login item is installed. There is no runtime dependency on Python, the Blood compiler, a model provider or the desktop app.

Try these in another terminal. All queries print JSON, including without `--json`.

```sh
out/agent/bt-agent cpu
out/agent/bt-agent cpu --top 5
out/agent/bt-agent memory --top 10
out/agent/bt-agent disk
out/agent/bt-agent app --app Brave
out/agent/bt-agent network --app Brave
out/agent/bt-agent history --last 30m
out/agent/bt-agent diagnose
```

## MCP over stdio

Point an MCP client at the absolute executable path, passing `mcp` as its only argument. For clients that use `mcpServers`:

```json
{
  "mcpServers": {
    "bloodtrail": {
      "command": "/absolute/path/to/out/agent/bt-agent",
      "args": ["mcp"]
    }
  }
}
```

| Tool | Arguments | Scope |
|---|---|---|
| `system_status` | none | CPU, memory, pressure, swap, disk, age and CPU window |
| `top_processes` | `sort` = `cpu` or `memory`, `limit` | Readable processes belonging to the current user |
| `app_details` | `app` required, `limit` | Matching processes, ordered by memory use |
| `network_connections` | `app`, `limit` | Established TCP counts by process, including loopback |
| `resource_history` | `minutes` = 1–60, default 30 | One-minute buckets with sample counts, peak CPU, peak RAM and minimum free disk |
| `system_diagnose` | none | One-sample flags: CPU ≥85%, pressure warning or critical, or <10 GiB free |

For Windows, use an absolute path such as `"C:/tools/bt-agent.exe"` in the `command` field. `limit` (`--top`) defaults to 5 and accepts 1–50. `app` matches a case-insensitive substring of the process or app name. Results can span several apps. CPU percentages use total machine capacity. Timestamps are Unix milliseconds, ages and intervals are milliseconds, sizes are bytes. Unavailable system counters are `null`. A single reading cannot establish the cause of a slowdown.

| Field | Linux | macOS | Windows |
|---|---|---|---|
| `platform` in status | `linux` | `macos` | `windows` |
| `app` | Kernel `comm` (up to 15 bytes) | Outermost `.app` name or executable | Executable name without `.exe` |
| `footprint_bytes` | Resident set size, including shared pages | Physical footprint | Private working set |
| `memory_used_bytes` | `MemTotal` minus `MemAvailable` | App, wired and compressed memory | Physical total minus available |
| `memory_pressure` | `null` | Kernel pressure level | `null` |
| `memory_psi_some_avg10_percent` | Linux PSI `some avg10` when available | `null` | `null` |
| `swap_used_bytes` | `SwapTotal` minus `SwapFree` | Swap in use | `null` |

Process memory is useful for ranking within a machine. Summing it does not yield system memory use. The pressure warning in `diagnose` uses macOS pressure categories. Linux PSI is a separate measurement: the 10-second average percentage of time at least one task was stalled on memory.

### Linux scope

The Linux agent runs headlessly as a normal user. CPU comes from `/proc/stat` (idle includes I/O wait), process CPU and RSS from `/proc/PID/stat`, memory from `/proc/meminfo`, PSI from `/proc/pressure/memory`, and disk space from `statvfs("/")`. The TCP reader matches established entries in `/proc/net/tcp` and `tcp6` to socket inodes in the selected processes' `fd` directories. Namespace boundaries and access restrictions can hide entries. The reader caps the table and output at 16,384 entries each and flags truncation.

Inside a container, system readings reflect the visible procfs and root filesystem. CPU and memory totals may describe the host. This version does not read cgroup quotas or provide a Linux desktop app.

## Collection and privacy

- At startup, `mcp` tries to own the collector. Linux and macOS use a private Unix socket with same-user checks. Linux prefers `$XDG_RUNTIME_DIR` and falls back to a user-owned, mode-0700 directory under `/tmp`. Windows uses a local named pipe with a user SID access list and rejects remote clients. Only aggregate status and history cross this channel. No TCP listener, outbound requests, process control, shell execution or file-cleaning tools.
- The collector samples every two seconds and keeps up to 1,800 system snapshots in RAM for at most an hour. History starts when the owner starts. Sleep and missing intervals are not backfilled. History ends when that owner exits, including when its MCP input closes. Start `serve` first for history independent of individual MCP clients. A stale socket is replaced on next startup.
- Without a collector, or when the latest reading is over six seconds old, `status` and `diagnose` sample directly over about 250 ms. `history` reports `available: false` if there is no collector. `memory` and `disk` read directly. CPU uses per-core Mach counters on macOS and `GetSystemTimes` on Windows.
- Process queries are on demand. CPU rankings and app details take two process samples about 250 ms apart and match PID **and** start time. A new process can have an unknown CPU share. Memory rankings use one sample. The network tool reads sockets only on request, and cannot see UDP/QUIC or every protected process. Counts may be incomplete.
- Process names and usage can be sensitive. Only connect trusted clients: the client may forward replies to a remote model. No command lines or executable paths are returned. The CLI exposes peer IPs and ports only with `network --addresses`. For MCP, the operator must launch `mcp --allow-addresses` **and** the caller must set `include_addresses: true`. `limit` also bounds peers per returned process. No process names or addresses are stored in history.

## Verification

```sh
bash agent/build.sh test
uv run --with 'mcp==1.30.0' agent/benchmark.py
```

The first command requires Python 3 and uses the standard library. The second is optional: it uses the official Python MCP SDK to check initialization, discovery, all six tools and shared history, and reports median local latency and result bytes. It uses a separate socket directory. The warm MCP measurement excludes setup and counts the JSON text payload, excluding transport framing. Native commands use different sampling windows, units and scopes. These measurements do not measure model latency or token costs.

### Compare native tools, CLI and MCP

After building the agent, run:

```sh
uv run --with mcp==1.30.0 --with psutil==7.1.3 --with tiktoken==0.12.0 python agent/compare.py
```

The optional benchmark downloads the `o200k_base` vocabulary on first use. Tokenization runs locally. Only aggregate metrics are printed and saved in `out/agent/compare.json`. The workflow runs this comparison on manual dispatch or pushes marked `[benchmark]`. The Windows comparison uses an English PowerShell environment with permission to run `Get-Process -IncludeUserName`.

- **Status:** CPU busy percentage, RAM used/total and root disk free/total. macOS uses the second `top -l 2 -s 1 -n 0` sample plus `vm_stat`, `sysctl` and `df`. Linux uses `head` on `/proc/stat` twice, 250 ms apart, `awk` on `/proc/meminfo` and `df`. Windows launches inbox PowerShell once, using a 250 ms performance counter interval, CIM and `DriveInfo`. A separate in-process `psutil` baseline uses 250 ms on every platform. Compare within each host: intervals, memory accounting and launch costs vary.
- **Disk:** `df -Pk /` or PowerShell `DriveInfo`. **Top five:** Unix `ps` for the current user, sorted and trimmed by the harness, or PowerShell with a user filter and CIM private working set. macOS `ps` uses RSS while Blood Trail uses physical footprint, so rankings may differ.
- **Timing:** median of `n` calls following one discarded warm-up. Includes process startup for each command, parsing and selecting fields. Warm MCP uses an initialized SDK session; cached CLI uses an isolated foreground collector. Direct status measures a new CPU interval. Cached status reuses readings; a top-five MCP call still reads processes on demand.
- **Output:** raw bytes and `o200k_base` tokens count stdout or MCP text, excluding transport framing. Projected sizes use compact JSON with the same fields for each task. The harness excludes tokenization and final re-encoding from timing. Model inference, prompt wrappers and billing are outside the measurement.
- **Idle cost:** after `serve` signals readiness, observe its user + system CPU time and sample resident memory once per second for 60 seconds without sending queries. Percentages use one logical CPU. Very small CPU deltas can round to zero at the OS timer resolution. The interval measures early collector operation, not a full hour of retention.
