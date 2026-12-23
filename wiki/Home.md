# Learn Zig

My learning and showcase space for Zig. The sample app is **omarchy-sysmon**,
a tiny system monitor for Omarchy/Waybar: it reads `/proc/stat`,
`/proc/meminfo`, `/proc/loadavg`, `/proc/uptime` and the first battery under
`/sys/class/power_supply`, and prints CPU, memory, load, battery and uptime
as a human summary, JSON, or Waybar custom-module JSON.

- Repo: https://github.com/sumoward/learn-zig
- Build and run: see the README (`zig build`, `zig build test`, Zig 0.14.1)
- [[Ideas]] — extension ideas found while building
- [[AI-Lessons-Learned]] — what the AI got wrong, what Zig taught
- [[Build-Log]] — short build log

Day 7 of my one-learn-repo-per-day series (Day 1 = learn-rust, 2026-12-17;
63 days to egg-timer-wear, 2027-02-17).
