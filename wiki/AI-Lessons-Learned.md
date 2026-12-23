# AI Lessons Learned

What the AI got wrong, and what Zig taught, building omarchy-sysmon
(Day 7 of the learn-repo series, 2026-12-23).

## What Zig taught

- **Allocators are values you pass around.** Every allocating function
  takes an `Allocator` and returns memory the caller owns. `main` uses one
  `ArenaAllocator` freed in a single `defer` — right for a short-lived CLI —
  while the tests use `std.testing.allocator`, which fails the test on any
  leak. Same code, two allocation strategies, chosen by the caller.
- **Error unions, not exceptions.** Parsers return `ParseError!CpuTimes`;
  `try` propagates, `catch` handles, and "no battery" is modelled as an
  optional (`?Battery`) rather than an error, because a desktop without a
  battery is a normal state, not a failure.
- **`comptime` is real code generation.** The meminfo key list is a comptime
  table of (key, field-name) pairs; `inline for` unrolls the loop and
  `@field(mem, name)` assigns through the generated name. A typo'd field is
  a compile error. The battery-status matcher uses a comptime table to map
  sysfs spellings ("Charging") to enum tags with no allocation.
- **`defer`/`errdefer` make cleanup local.** Files, directories and buffers
  are released next to where they are acquired; `errdefer out.deinit()` in
  the formatters means a failed print does not leak the partial buffer.
- **No libc, no runtime.** `link_libc` defaults to false; the ReleaseSafe
  binary is a statically linked ELF that talks to the kernel directly —
  exactly what a status-bar module wants.
- **Saturating arithmetic is spelled out.** Counter diffs use `-|` so a
  wrapped or reset counter yields 0 instead of underflowing (which would
  panic in safe build modes).
- **The build script is Zig.** `build.zig` is ordinary code run at compile
  time; `zig fmt` formats everything canonically, ending style debates.

## What the AI got wrong

- **Assumed the toolchain situation again.** Zig was not installed (same
  lesson as Ruby on Day 5 and Raku on Day 6); the official 0.14.1 tarball
  was fetched instead. Tar extraction reported ownership errors for every
  file in this sandbox but extracted fine — check the binary runs before
  treating a noisy extract as a failed one.
- **`std.json` float formatting.** The first `--json` output printed
  `"cpu_percent": 1.64969450101833e1` — std.json writes raw f64s in
  scientific notation. Rounding to one decimal still gave `1.65e1`. The fix
  was to write the JSON by hand with `{d:.1}` formatting (safe here: every
  field is a number, a fixed enum name, or null), while keeping std.json
  for the Waybar payload, whose tooltip genuinely needs escaping.
- **Version pinning matters more than usual.** Zig's stdlib still changes
  between releases (`std.io.getStdOut` here is deprecated in later
  versions; ArrayList became unmanaged after 0.14). The README pins 0.14.1
  explicitly rather than saying "install Zig".
- **CPU percentage is a design problem, not a parsing problem.** One read
  of /proc/stat only gives since-boot averages. The program therefore
  either sleeps between samples or diffs against a state file from the
  previous invocation — the state-file pattern is the right one for Waybar,
  and the first run's since-boot fallback has to be documented, not hidden.

## Summary

Zig's pitch — explicit allocation, error unions, comptime, no hidden control
flow — held up well on a small systems utility: the parsers are pure and
leak-checked in tests, and the binary is static and dependency-free. The
friction was all at the edges: toolchain availability, stdlib version churn,
and std.json's float formatting.
