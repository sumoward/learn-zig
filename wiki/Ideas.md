# Ideas

Extension ideas found while building omarchy-sysmon:

1. **Per-core CPU** — the parser deliberately skips `cpu0`..`cpuN` lines;
   keeping them would give a per-core tooltip and a "hottest core" class.
2. **Temperature and fan** — `/sys/class/hwmon` and
   `/sys/class/thermal/thermal_zone*/temp` fit the same read-a-file pattern;
   a hot CPU is the third thing a status bar should warn about.
3. **Network throughput** — `/proc/net/dev` counters diffed through the
   same state file as CPU would give up/down rates with no extra sleep.
4. **Disk and pressure** — `statvfs` for `/` and `/home`, plus
   `/proc/pressure/cpu|memory|io` (PSI), which is arguably a better
   "is my machine struggling" signal than load average.
5. **History sparkline** — keep the last N snapshots in the state file and
   render a Unicode block sparkline in the Waybar tooltip.
6. **Config file** — thresholds (75/90, battery 30/15) are constants in
   `classify`; a small `~/.config/omarchy-sysmon/config` or CLI flags would
   make them tunable without recompiling.
7. **Cross-compile check** — `zig build -Dtarget=aarch64-linux-musl` should
   just work; worth verifying and noting, since that is a headline Zig
   feature this build did not exercise.
8. **Fuzz the parsers** — Zig has built-in fuzzing (`zig build test --fuzz`
   in recent versions); the /proc parsers are ideal fuzz targets because
   their input is untrusted-shaped text.
