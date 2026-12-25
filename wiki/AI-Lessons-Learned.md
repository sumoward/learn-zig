# AI Lessons Learned

What the AI got wrong, and what Zig taught, building omarchy-sysmon
(Day 7 of the learn-repo series, 2026-12-23).

## What Zig taught

- **Allocators are values you pass around.** Each formatter takes an
  `Allocator` and gives the caller
  ownership of that text. `main` uses an `ArenaAllocator` for short-lived
  CLI data. Its `defer` runs on return, not on `std.process.exit`; in that
  case Linux reclaims the process memory. Formatter tests use
  `std.testing.allocator` to detect leaks.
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
- **A reset is not a zero delta.** The original saturating subtraction
  could turn a counter reset into 0%. Now regression falls back to the
  since-boot value, while an unchanged total still reports 0%.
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

## What the review and checks caught

- **Test the optimized safe build.** ReleaseSafe still trapped on a CPU
  counter sum and an oversized sleep interval that overflowed. That
  feedback led to checked `std.math.add` and `std.math.mul` with ordinary
  error handling. Non-finite load values also exposed why a JSON test
  should decode the output, not just search for field names.
- **Parse numbers in the representation you want.** Even a valid maximum
  `u64` uptime rounded to 2⁶⁴ via `f64`, then trapped on conversion. The
  parser now validates the fraction and reads whole seconds as an integer.
- **Test the state transition, not just serialization.** Sequential
  fixture runs verify that a bad metric leaves the baseline intact and a
  write failure exits nonzero. The unit test keeps an old file descriptor
  open across replacement to distinguish rename from in-place truncation.
  Atomic replacement prevents partial reads but does not lock out writers.
- **Make the feedback loop executable.** The first build rejected
  `catch break` in a loop condition; compiling both the test and release
  artifacts caught it before any push. The
  [workflow](https://github.com/sumoward/learn-zig/blob/master/.github/workflows/ci.yml)
  replaces the inert staged copy and runs formatting, both modules' tests,
  a ReleaseSafe build and deterministic CLI checks.

## Summary

Zig's pitch — explicit allocation, error unions, comptime, no hidden control
flow — held up well on a small systems utility: the parsers are pure and
leak-checked in tests, and the binary is static and dependency-free. The
friction was all at the edges: toolchain availability, stdlib version churn,
and std.json's float formatting.
