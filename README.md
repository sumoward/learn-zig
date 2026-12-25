# Learn Zig — omarchy-sysmon

I use this repository as my learning and showcase space for Zig. The sample
app is **omarchy-sysmon**, a tiny system monitor for my Omarchy desktop: it
reads `/proc/stat`, `/proc/meminfo`, `/proc/loadavg`, `/proc/uptime` and the
first battery under `/sys/class/power_supply`, and prints CPU, memory, load,
battery and uptime as a human summary, as JSON, or as the one-line JSON
object a Waybar custom module expects.

Why Zig for this: a status-bar module should be a small, fast, dependency-free
binary with no runtime and no libc surprises. Zig gives me explicit
allocators, error unions instead of exceptions, compile-time (`comptime`)
code generation, and a test runner with leak detection built in — and it
cross-compiles from one toolchain. The whole program is two files and the
standard library only.

## Run it

Requires **Linux** for live metrics from `/proc` and `/sys`. Omarchy and
Waybar are optional. Download **Zig 0.14.1** for your Linux architecture from
the [official downloads page](https://ziglang.org/download/#release-0.14.1),
extract it, and add the directory containing `zig` to your `PATH`. Check the
version before building: Zig's standard library changes between releases.

```sh
zig version                              # must print 0.14.1
zig build -Doptimize=ReleaseSafe
./zig-out/bin/omarchy-sysmon              # human summary, 250 ms CPU sample
./zig-out/bin/omarchy-sysmon --json       # full JSON snapshot
./zig-out/bin/omarchy-sysmon --waybar     # Waybar custom-module JSON
zig build test                            # tests for the monitor and CLI
```

CPU percentage needs two samples. By default the program sleeps
`--sample-ms` (250) between reads of `/proc/stat`. For Waybar, prefer
`--state-file`: each run diffs against the previous run's counters stored in
that file and rewrites it, so there is no blocking sleep on every refresh and
the interval is Waybar's own. The first state-file run reports the since-boot
average, as does a run with invalid saved counters or counters that went
backwards. Unchanged counters report 0%. Without a state file,
`--sample-ms 0` reports the since-boot average.

`--proc-root` / `--sys-root` point the reader at fixture trees, so the
program runs deterministically against [`examples/`](examples/):

```sh
./zig-out/bin/omarchy-sysmon --proc-root examples/proc --sys-root examples/sys --sample-ms 0
```

## Waybar

Build and install as your regular user:

```sh
zig build -Doptimize=ReleaseSafe
install -d "$HOME/.local/bin"
install -m 0755 zig-out/bin/omarchy-sysmon "$HOME/.local/bin/omarchy-sysmon"
mkdir -p "$HOME/.cache"
install -d -m 0700 "$HOME/.cache/omarchy-sysmon"
```

Make sure Waybar's session has `$HOME/.local/bin` on `PATH` (check
`command -v omarchy-sysmon`), or use the binary's absolute path in `exec`.
In your active Waybar config (usually `~/.config/waybar/config.jsonc` or
`~/.config/waybar/config`), add the `custom/sysmon` block at the top level
of the bar configuration that you want to use. Add `"custom/sysmon"` to
that bar's `modules-left`, `modules-center`, or `modules-right` array.

```jsonc
"custom/sysmon": {
  "exec": "omarchy-sysmon --waybar --state-file \"$HOME/.cache/omarchy-sysmon/cpu.state\"",
  "return-type": "json",
  "interval": 5,
  "tooltip": true
}
```

Restart Waybar to load the config. Each module instance should have its
own state file in the private directory. Atomic replacement prevents
partial reads; it does not coordinate multiple writers. A failed state
write exits nonzero instead of silently giving up.

The `class` field is `normal`, `warning` (CPU or memory ≥ 75%, or battery
≤ 30% while discharging) or `critical` (≥ 90%, or battery ≤ 15% while
discharging), ready for CSS styling.

## Demo

Real output, captured in [`examples/demo-output.txt`](examples/demo-output.txt):

```text
$ omarchy-sysmon --proc-root examples/proc --sys-root examples/sys --sample-ms 0
CPU    16.5%  (load 0.52 0.58 0.59)
Memory 50.0%  (7.8 of 15.6 GiB available)
Swap   4.0 of 4.0 GiB free
Battery 87% (charging)
Uptime 1d 1h 1m
Status normal

$ omarchy-sysmon --waybar --proc-root examples/proc --sys-root examples/sys --sample-ms 0
{"text":"CPU 16% · RAM 50% · BAT 87%","tooltip":"CPU    16.5% ...","class":"normal","percentage":16}
```

## Layout

- `src/monitor.zig` — pure parsing/formatting logic plus the unit tests;
  text in, values out, every allocation explicit.
- `src/main.zig` — argument parsing, file reading, the arena allocator.
- `build.zig` — the build script is Zig too; no libc is linked.
- `examples/` — fixture `/proc` and `/sys` trees and captured demo output.
- [`tests/cli_smoke.py`](tests/cli_smoke.py) — end-to-end fixture checks against
  the built binary.
- [`.github/workflows/ci.yml`](.github/workflows/ci.yml) — formatting, unit
  tests, ReleaseSafe build, and CLI smoke checks on Ubuntu.

## Learn Zig with this project

Follow the seven [hands-on lessons](docs/lessons.md) in order:

1. Start in [`build.zig`](build.zig): run `zig build test --summary all`, then
   forward `--help` via `zig build run -- --help`.
2. Trace file reads in [`src/main.zig`](src/main.zig) into the string slices
   parsed by [`src/monitor.zig`](src/monitor.zig). Try a missing battery and
   a malformed required metric; compare the results.
3. Follow an allocator from `main` into `formatHuman` and its tests. Then
   run the ReleaseSafe build with an overflowing `--sample-ms` and check
   for a diagnostic instead of a panic.
4. Add an assertion for a field assigned by the `comptime` meminfo table,
   then step through two fixture runs using the same state file.

## Documentation

The source pages in [`wiki/`](wiki/) are ready to publish once the
[GitHub wiki's first page](https://github.com/sumoward/learn-zig/wiki) is
created. Read them directly in the repository for now:
[Home](wiki/Home.md), [Setup and Build](wiki/Setup-and-Build.md),
[Topics and Structure](wiki/Topics-and-Structure.md),
[Learning Notes](wiki/Learning-Notes.md),
[AI Lessons Learned](wiki/AI-Lessons-Learned.md), and
[Sidebar](wiki/_Sidebar.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Participation is covered by
[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md). For security issues, see
[SECURITY.md](SECURITY.md).

## Licence

MIT — see [LICENSE](LICENSE).
