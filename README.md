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

Requires Zig 0.14.1 (the version this was built and tested with; Zig's
standard library still moves between releases, so the pin matters).

```sh
zig build -Doptimize=ReleaseSafe
./zig-out/bin/omarchy-sysmon              # human summary, 250 ms CPU sample
./zig-out/bin/omarchy-sysmon --json       # full JSON snapshot
./zig-out/bin/omarchy-sysmon --waybar     # Waybar custom-module JSON
zig build test                            # 15 unit tests, leak-checked
```

CPU percentage needs two samples. By default the program sleeps
`--sample-ms` (250) between reads of `/proc/stat`. For Waybar, prefer
`--state-file`: each run diffs against the previous run's counters stored in
that file and rewrites it, so there is no blocking sleep on every refresh and
the interval is Waybar's own. The first state-file run reports the since-boot
average. `--sample-ms 0` also reports the since-boot average.

`--proc-root` / `--sys-root` point the reader at fixture trees, so the
program runs deterministically against [`examples/`](examples/):

```sh
./zig-out/bin/omarchy-sysmon --proc-root examples/proc --sys-root examples/sys --sample-ms 0
```

## Waybar

```jsonc
"custom/sysmon": {
  "exec": "omarchy-sysmon --waybar --state-file ~/.cache/omarchy-sysmon.state",
  "return-type": "json",
  "interval": 5,
  "tooltip": true
}
```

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

$ omarchy-sysmon --waybar
{"text":"CPU 16% · RAM 50% · BAT 87%","tooltip":"CPU    16.5% ...","class":"normal","percentage":16}
```

## Layout

- `src/monitor.zig` — pure parsing/formatting logic plus the unit tests;
  text in, values out, every allocation explicit.
- `src/main.zig` — argument parsing, file reading, the arena allocator.
- `build.zig` — the build script is Zig too; no libc is linked.
- `examples/` — fixture `/proc` and `/sys` trees and captured demo output.
- `wiki/` — wiki seed pages (Home, Ideas, AI-Lessons-Learned, Build-Log).
- `docs/github-actions-ci.yml` — CI workflow, staged here because the
  pushing GitHub App cannot write `.github/workflows/`; move it to
  `.github/workflows/ci.yml` to enable.

## Documentation

- Wiki: https://github.com/sumoward/learn-zig/wiki
- AI lessons learned: https://github.com/sumoward/learn-zig/wiki/AI-Lessons-Learned

Seed pages for the wiki are kept in [`wiki/`](wiki/) in this repository until
they are published to the GitHub wiki.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Participation is covered by
[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md). For security issues, see
[SECURITY.md](SECURITY.md).

## Licence

MIT — see [LICENSE](LICENSE).
