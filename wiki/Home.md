# Learn Zig

My learning and showcase space for Zig. The sample app is **omarchy-sysmon**,
a tiny system monitor for Omarchy/Waybar: it reads `/proc/stat`,
`/proc/meminfo`, `/proc/loadavg`, `/proc/uptime` and the first battery under
`/sys/class/power_supply`, and prints CPU, memory, load, battery and uptime
as a human summary, JSON, or Waybar custom-module JSON.

- [Setup and Build](Setup-and-Build) — install Zig 0.14.1 on Linux and try the fixtures
- [Topics and Structure](Topics-and-Structure) — follow a snapshot through the source
- [Learning Notes](Learning-Notes) — explanations and exercises
- [AI Lessons Learned](AI-Lessons-Learned) — what the implementation and review uncovered
- [Ideas](Ideas) and [Build Log](Build-Log) — extensions and project history
- [Repository README](https://github.com/sumoward/learn-zig/blob/master/README.md)

Day 7 of my one-learn-repo-per-day series (Day 1 = learn-rust, 2026-12-17;
63 days to egg-timer-wear, 2027-02-17).
