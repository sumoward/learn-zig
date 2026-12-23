# Build Log

## 2026-12-23 — Day 7: omarchy-sysmon

- Checked the live repo first: scaffold-only at 766b8bab (README, MIT
  LICENSE, CONTRIBUTING, SECURITY, ACCESSIBILITY, plain CODE_OF_CONDUCT,
  issue/PR templates, wiki seeds) — no code, so no duplicate push.
- Zig was not installed; fetched the official Zig 0.14.1 x86_64 Linux
  tarball from ziglang.org (extraction complained about file ownership in
  this sandbox but the binary runs).
- Built `src/monitor.zig` (pure parsers/formatters: /proc/stat CPU times,
  meminfo, loadavg, uptime, battery; classify thresholds; human/JSON/
  Waybar formatting) and `src/main.zig` (args, arena allocator, file
  reading, state-file CPU diffing, --proc-root/--sys-root fixtures).
- 15 unit tests pass under `zig build test` (std.testing.allocator
  leak-checks them). Also verified end to end: live /proc run, --waybar,
  --json, --help, unknown-flag exit code 2, fixture runs, and a two-run
  state-file diff giving exactly 25.0% on a mutated fixture.
- Fixed std.json scientific-notation floats by hand-writing the --json
  output; kept std.json for Waybar (tooltip escaping).
- README replaced with what/why/how-to-run plus captured demo output
  (examples/demo-output.txt). Community-standards scaffold files left
  untouched. CI staged at docs/github-actions-ci.yml (the GitHub App cannot
  write .github/workflows/). Wiki sources in wiki/; GitHub wiki-UI publish
  still pending a browser session, as on Days 1-6.
- Next: Day 8 learn-lua — Neovim/Omarchy scratchpad plugin.
