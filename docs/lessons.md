# Learn Zig by building and testing a system monitor

Work from the repository root on Linux with [Zig 0.14.1](https://ziglang.org/download/#release-0.14.1)
on your `PATH`. Check with `zig version`. No Omarchy or Waybar installation
is needed: the fixture files stand in for Linux's live `/proc` and `/sys`.

## 1. Build and test with Zig

[`build.zig`](../build.zig) defines a graph of steps. `addExecutable`
creates the binary from `src/main.zig`, and `installArtifact` places it under
`zig-out/bin/`. The `run` step runs the program and forwards arguments from
`b.args`. The `test` step runs tests rooted at `src/main.zig`; its unnamed
`test` block references `monitor` so the imported module's tests run too.

```sh
zig build test --summary all
zig build run -- --help
```

**Exercise:** Add a test to `src/main.zig` that checks `parseArgs(&.{"--waybar"})`
selects Waybar mode. Run the tests again and look for one more passing test.

## 2. Slice input without copying it

In [`src/monitor.zig`](../src/monitor.zig), `parseLoadAvg` receives a
`[]const u8`: a read-only view of a byte buffer. `std.mem.tokenizeAny`
walks the buffer, skips runs of delimiters, and returns slices into the
same bytes rather than allocating new strings. The slices borrow the
input; do not keep them after its buffer is freed. The parser returns
three numbers, which do not borrow the input.

In [`src/main.zig`](../src/main.zig), `readUnder` opens a directory,
calls `readFileAlloc` with a 1 MiB limit, and closes the directory with
`defer`. Limiting the read caps input size; it does not make a custom
fixture directory a sandbox.

**Exercise:** Add a test for `parseLoadAvg(" 0.25\t 0.50  \n0.75 1/42 99")`.
Check that the three returned numbers are unchanged by the whitespace
and that the extra kernel fields are ignored.

## 3. Distinguish absence from failure

`?T` is a value or `null`. `readBattery` uses an optional because a desktop
without a battery is an ordinary result. An error union such as
`ParseError!LoadAvg` is a value or an error from a known error set.
`try` unwraps the value or returns the error to the caller; `catch` handles
or substitutes for an error. `readBattery` returns both layers:
`error{OutOfMemory}!?monitor.Battery`. Missing hardware can be ignored;
allocation failure is propagated.

**Exercise:** Build with `zig build`, then run
`./zig-out/bin/omarchy-sysmon --proc-root examples/proc --sys-root examples --sample-ms 0 --json`.
Expect `"battery_percent": null`. Repeat with `--proc-root examples`;
now a required file is missing, so expect `FileNotFound` on stderr and
exit status 1 (check `echo $?` immediately after the command).

## 4. Follow allocator ownership and cleanup

`main` supplies an `ArenaAllocator` backed by `page_allocator` for
short-lived CLI data. In contrast, formatter tests pass
`std.testing.allocator` and free each returned owned slice, letting the
test runner detect leaks. In `formatHuman`, `errdefer out.deinit()` cleans up
the list if formatting returns an error. On success, `toOwnedSlice`
transfers the bytes to the caller. The temporary uptime string is freed
with `defer` regardless of how the formatter returns.

`defer arena.deinit()` runs when control leaves its scope normally,
including by returning an error. `std.process.exit` terminates the process
immediately without unwinding Zig scopes, so those CLI error branches
skip the defer; Linux reclaims the process memory.

**Exercise:** Temporarily remove `defer testing.allocator.free(text)`
from the `formatHuman shows every section` test. Run `zig build test` to
see the leak report, restore the line, and rerun.

## 5. Turn overflow into an ordinary error

`parseCpuTimes` checks each addition with `std.math.add`; an overflowing
sum becomes `error.InvalidFormat`. `parseArgs` checks the
milliseconds-to-nanoseconds conversion with `std.math.mul`. Ordinary
overflowing arithmetic can trap in ReleaseSafe, which keeps runtime
safety checks even though the code is optimized. Checked operations let
the program report bad input instead of panicking.

`parseUptime` avoids a different numeric hazard: parsing
`18446744073709551615.99` through an `f64` can round up to 2⁶⁴ before
conversion. It validates decimal digits and parses the whole part
directly as a `u64`.

**Exercise:** Run `zig build -Doptimize=ReleaseSafe` and try
`./zig-out/bin/omarchy-sysmon --sample-ms 18446744073710`. The
milliseconds fit in a `u64` but the nanoseconds do not. Expect a
`--sample-ms` diagnostic and exit status 2, not an overflow panic.

## 6. Generate field assignments at compile time

In `parseMemInfo`, the `comptime` tuple pairs Linux keys such as
`"SwapFree"` with Zig field names such as `"swap_free_kb"`. The `inline for`
expands the body for each pair so the field name is known at compile
time. `@field(mem, pair[1])` selects that struct field. The input line
matching and numeric parsing still happen at runtime. A typo in the Zig
field name fails compilation; a typo in the input key string does not.

**Exercise:** Add an assertion for `mem.swap_free_kb` in
`parseMemInfo picks the fields it needs`; it should be `4194304`. Then
temporarily rename the field string in the tuple to `"swap_fre_kb"`, see
the compiler error, and restore it.

## 7. Replace state atomically and test with fixtures

In `collect`, the previous state provides a CPU baseline, but the new
state is written only after all required metrics parse successfully.
`writeState` uses `Dir.atomicFile`: write to a unique temporary file in
the destination directory, then `finish` renames it into place. Readers
see complete old or new contents, not a truncated intermediate file.
This is not locking or a durability guarantee; use a private directory
and one writer per state file.

```sh
zig build -Doptimize=ReleaseSafe
state_dir=$(mktemp -d)
for run in 1 2; do
  ./zig-out/bin/omarchy-sysmon --proc-root examples/proc --sys-root examples/sys \
    --state-file "$state_dir/cpu.state" --json
done
rm "$state_dir/cpu.state"
rmdir "$state_dir"
```

The first run reports the fixture's since-boot average (16.5%). The
second reports 0% because reading the same fixture again advances no
counters. [`tests/cli_smoke.py`](../tests/cli_smoke.py) uses copies of the
fixtures to exercise changing counters and a failed parse.

**Exercise:** Repeat the two runs but copy `examples/proc` into your
temporary directory first and point `--proc-root` there. Before the
second run, replace its `uptime` contents with `inf 0`. Expect exit 1
and the same contents in `cpu.state` as after the first run. Remove
your temporary copy when finished.
