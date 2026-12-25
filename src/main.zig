//! omarchy-sysmon — a tiny system monitor for Omarchy/Waybar.
//!
//! Reads /proc/stat, /proc/meminfo, /proc/loadavg, /proc/uptime and the
//! first battery under /sys/class/power_supply, then prints either a human
//! summary (default), full JSON (--json), or the one-line JSON object a
//! Waybar custom module expects (--waybar).
//!
//! CPU percentage needs two samples. By default the program sleeps
//! --sample-ms (250) between reads. With --state-file it instead diffs
//! against the previous invocation and rewrites the file, which is the
//! right pattern for Waybar: no blocking sleep on every refresh, and the
//! interval is whatever Waybar's interval is. The first state-file run has
//! nothing to diff against, so it reports the since-boot average.
//!
//! --proc-root/--sys-root point the reader at fixture trees (see examples/)
//! so the whole program can be run deterministically in tests and demos.

const std = @import("std");
const monitor = @import("monitor.zig");

const Options = struct {
    mode: enum { human, json, waybar } = .human,
    proc_root: []const u8 = "/proc",
    sys_root: []const u8 = "/sys",
    sample_ns: u64 = 250 * std.time.ns_per_ms,
    state_file: ?[]const u8 = null,
};

const usage =
    \\Usage: omarchy-sysmon [--waybar|--json] [--sample-ms N]
    \\                       [--state-file PATH] [--proc-root PATH] [--sys-root PATH]
    \\
    \\  --waybar       print one-line Waybar custom-module JSON
    \\  --json         print full JSON snapshot
    \\  --sample-ms N  sleep N ms between CPU samples (default 250)
    \\  --state-file P diff CPU against previous run stored in P (no sleep)
    \\  --proc-root P  read proc files under P instead of /proc (fixtures)
    \\  --sys-root P   read sys files under P instead of /sys (fixtures)
    \\  -h, --help     this help
    \\  Prefix paths beginning with -- (or named -h) with ./.
    \\
;

pub fn main() !void {
    // One arena for the whole run: everything allocated is freed in one
    // deinit at exit. For a short-lived CLI this is the idiomatic Zig
    // choice — no per-allocation bookkeeping, no leaks, no GC.
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const args = try std.process.argsAlloc(allocator);
    const options = parseArgs(args[1..]) catch |err| {
        const message = switch (err) {
            error.MissingValue => "expected a value after the option",
            error.InvalidSampleInterval => "--sample-ms requires a nonnegative integer that fits in nanoseconds",
            error.InvalidStatePath => "--state-file requires a file path without a trailing slash",
            error.UnknownArgument => "unknown argument",
        };
        try std.io.getStdErr().writer().print("omarchy-sysmon: {s}\n", .{message});
        try std.io.getStdErr().writeAll(usage);
        std.process.exit(2);
    };
    if (options == null) { // --help
        try std.io.getStdOut().writeAll(usage);
        return;
    }
    const opts = options.?;

    const snap = collect(allocator, opts) catch |err| {
        try std.io.getStdErr().writer().print("omarchy-sysmon: {s}\n", .{@errorName(err)});
        std.process.exit(1);
    };

    const output = switch (opts.mode) {
        .human => try monitor.formatHuman(allocator, snap),
        .json => try monitor.formatJson(allocator, snap),
        .waybar => try monitor.formatWaybar(allocator, snap),
    };
    const stdout = std.io.getStdOut();
    try stdout.writeAll(output);
    if (!std.mem.endsWith(u8, output, "\n")) try stdout.writeAll("\n");
}

fn parseArgs(args: []const []const u8) !?Options {
    var opts = Options{};
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            return null;
        } else if (std.mem.eql(u8, arg, "--waybar")) {
            opts.mode = .waybar;
        } else if (std.mem.eql(u8, arg, "--json")) {
            opts.mode = .json;
        } else if (std.mem.eql(u8, arg, "--sample-ms")) {
            i += 1;
            const value = try optionValue(args, i);
            const ms = std.fmt.parseInt(u64, value, 10) catch return error.InvalidSampleInterval;
            opts.sample_ns = std.math.mul(u64, ms, std.time.ns_per_ms) catch return error.InvalidSampleInterval;
        } else if (std.mem.eql(u8, arg, "--state-file")) {
            i += 1;
            const path = try optionValue(args, i);
            if (std.fs.path.isSep(path[path.len - 1])) return error.InvalidStatePath;
            opts.state_file = path;
        } else if (std.mem.eql(u8, arg, "--proc-root")) {
            i += 1;
            opts.proc_root = try optionValue(args, i);
        } else if (std.mem.eql(u8, arg, "--sys-root")) {
            i += 1;
            opts.sys_root = try optionValue(args, i);
        } else {
            return error.UnknownArgument;
        }
    }
    return opts;
}

fn optionValue(args: []const []const u8, i: usize) error{MissingValue}![]const u8 {
    if (i >= args.len) return error.MissingValue;
    const value = args[i];
    if (value.len == 0 or std.mem.startsWith(u8, value, "--") or std.mem.eql(u8, value, "-h")) {
        return error.MissingValue;
    }
    return value;
}

fn readUnder(allocator: std.mem.Allocator, root: []const u8, sub_path: []const u8) ![]u8 {
    var dir = try std.fs.cwd().openDir(root, .{});
    defer dir.close();
    return dir.readFileAlloc(allocator, sub_path, 1 << 20);
}

fn collect(allocator: std.mem.Allocator, opts: Options) !monitor.Snapshot {
    const stat_text = try readUnder(allocator, opts.proc_root, "stat");
    const current = try monitor.parseCpuTimes(stat_text);

    const cwd = std.fs.cwd();
    const cpu_percent = if (opts.state_file) |path| blk: {
        const previous = try readState(allocator, cwd, path);
        break :blk if (previous) |prev| monitor.cpuPercent(prev, current) else current.sinceBootPercent();
    } else blk: {
        if (opts.sample_ns == 0) break :blk current.sinceBootPercent();
        std.time.sleep(opts.sample_ns);
        const second_text = try readUnder(allocator, opts.proc_root, "stat");
        const second = try monitor.parseCpuTimes(second_text);
        break :blk monitor.cpuPercent(current, second);
    };

    const snapshot = monitor.Snapshot{
        .cpu_percent = cpu_percent,
        .mem = try monitor.parseMemInfo(try readUnder(allocator, opts.proc_root, "meminfo")),
        .load = try monitor.parseLoadAvg(try readUnder(allocator, opts.proc_root, "loadavg")),
        .uptime_seconds = try monitor.parseUptime(try readUnder(allocator, opts.proc_root, "uptime")),
        .battery = try readBattery(allocator, cwd, opts.sys_root),
    };
    if (opts.state_file) |path| try writeState(allocator, cwd, path, current);
    return snapshot;
}

fn readState(allocator: std.mem.Allocator, dir: std.fs.Dir, path: []const u8) error{OutOfMemory}!?monitor.CpuTimes {
    const text = (try readOptionalFile(allocator, dir, path, 4096)) orelse return null;
    defer allocator.free(text);
    return monitor.CpuTimes.parseState(text) catch null;
}

fn writeState(allocator: std.mem.Allocator, dir: std.fs.Dir, path: []const u8, times: monitor.CpuTimes) !void {
    const text = try times.formatState(allocator);
    defer allocator.free(text);
    var file = try dir.atomicFile(path, .{ .mode = 0o600 });
    defer file.deinit();
    try file.file.writeAll(text);
    try file.finish();
}

fn readOptionalFile(allocator: std.mem.Allocator, dir: std.fs.Dir, path: []const u8, limit: usize) error{OutOfMemory}!?[]u8 {
    return dir.readFileAlloc(allocator, path, limit) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
}

fn isBattery(allocator: std.mem.Allocator, dir: std.fs.Dir) error{OutOfMemory}!?bool {
    const kind = dir.readFileAlloc(allocator, "type", 64) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.FileNotFound => return null,
        else => return false,
    };
    defer allocator.free(kind);
    return std.mem.eql(u8, std.mem.trim(u8, kind, " \t\r\n"), "Battery");
}

fn readBattery(allocator: std.mem.Allocator, base: std.fs.Dir, sys_root: []const u8) error{OutOfMemory}!?monitor.Battery {
    var root = base.openDir(sys_root, .{}) catch return null;
    defer root.close();
    var supplies = root.openDir("class/power_supply", .{ .iterate = true }) catch return null;
    defer supplies.close();

    var fallback: ?monitor.Battery = null;
    var it = supplies.iterate();
    while (it.next() catch null) |entry| {
        if (entry.kind != .directory and entry.kind != .sym_link) continue;
        var dir = supplies.openDir(entry.name, .{}) catch continue;
        defer dir.close();
        const typed_battery = try isBattery(allocator, dir);
        if (!(typed_battery orelse (fallback == null))) continue;
        const capacity = (try readOptionalFile(allocator, dir, "capacity", 64)) orelse continue;
        defer allocator.free(capacity);
        const status = try readOptionalFile(allocator, dir, "status", 64);
        defer if (status) |bytes| allocator.free(bytes);
        const battery = monitor.parseBattery(capacity, status orelse "Unknown") catch continue;
        if (typed_battery == true) return battery;
        fallback = battery;
    }
    return fallback;
}

const testing = std.testing;

test {
    _ = monitor;
}

test "parseArgs uses defaults and converts milliseconds once" {
    const defaults = (try parseArgs(&.{})).?;
    try testing.expectEqual(@as(u64, 250 * std.time.ns_per_ms), defaults.sample_ns);
    const opts = (try parseArgs(&.{ "--json", "--sample-ms", "0", "--state-file", "./--state" })).?;
    try testing.expectEqual(@as(u64, 0), opts.sample_ns);
    try testing.expect(opts.mode == .json);
    try testing.expectEqualStrings("./--state", opts.state_file.?);
    try testing.expectEqual(null, try parseArgs(&.{"--help"}));
}

test "parseArgs reports missing values, bad intervals and unknown flags" {
    for ([_][]const u8{ "--sample-ms", "--state-file", "--proc-root", "--sys-root" }) |flag| {
        try testing.expectError(error.MissingValue, parseArgs(&.{flag}));
        try testing.expectError(error.MissingValue, parseArgs(&.{ flag, "--json" }));
        try testing.expectError(error.MissingValue, parseArgs(&.{ flag, "-h" }));
        try testing.expectError(error.MissingValue, parseArgs(&.{ flag, "" }));
    }
    for ([_][]const u8{ "-1", "slow", "18446744073710", "18446744073709551616" }) |value| {
        try testing.expectError(error.InvalidSampleInterval, parseArgs(&.{ "--sample-ms", value }));
    }
    const opts = (try parseArgs(&.{ "--sample-ms", "18446744073709" })).?;
    try testing.expectEqual(@as(u64, 18446744073709 * std.time.ns_per_ms), opts.sample_ns);
    try testing.expectError(error.UnknownArgument, parseArgs(&.{"--bogus"}));
}

test "parseArgs rejects a state file path with a trailing slash" {
    try testing.expectError(error.InvalidStatePath, parseArgs(&.{ "--state-file", "cache/cpu.state/" }));
}

test "writeState replaces the destination atomically" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const before = monitor.CpuTimes{ .busy = 5, .total = 10 };
    const after = monitor.CpuTimes{ .busy = 10, .total = 100 };
    try testing.expectEqual(null, try readState(testing.allocator, tmp.dir, "state"));
    try writeState(testing.allocator, tmp.dir, "state", before);
    var old_file = try tmp.dir.openFile("state", .{});
    defer old_file.close();
    try writeState(testing.allocator, tmp.dir, "state", after);
    const old_text = try old_file.readToEndAlloc(testing.allocator, 64);
    defer testing.allocator.free(old_text);
    try testing.expectEqual(before, try monitor.CpuTimes.parseState(old_text));
    try testing.expectEqual(after, (try readState(testing.allocator, tmp.dir, "state")).?);
}

test "writeState reports errors and cleans up a failed replacement" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const times = monitor.CpuTimes{ .busy = 5, .total = 10 };
    try testing.expectError(error.FileNotFound, writeState(testing.allocator, tmp.dir, "missing/state", times));
    try tmp.dir.makeDir("state-dir");
    try testing.expectError(error.IsDir, writeState(testing.allocator, tmp.dir, "state-dir", times));
    var entries = tmp.dir.iterate();
    try testing.expectEqualStrings("state-dir", (try entries.next()).?.name);
    try testing.expectEqual(null, try entries.next());
}

test "readBattery prefers a typed battery and propagates allocation failure" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try testing.expectEqual(null, try readBattery(testing.allocator, tmp.dir, "."));
    const supplies = "class/power_supply";
    try tmp.dir.makePath(supplies ++ "/legacy");
    try tmp.dir.makePath(supplies ++ "/mains");
    try tmp.dir.writeFile(.{ .sub_path = supplies ++ "/legacy/capacity", .data = "25\n" });
    try tmp.dir.writeFile(.{ .sub_path = supplies ++ "/mains/capacity", .data = "100\n" });
    try tmp.dir.writeFile(.{ .sub_path = supplies ++ "/mains/type", .data = "Mains\n" });
    const legacy = (try readBattery(testing.allocator, tmp.dir, ".")).?;
    try testing.expectEqual(@as(u8, 25), legacy.percent);
    try testing.expectEqual(monitor.BatteryState.unknown, legacy.state);
    try tmp.dir.makePath(supplies ++ "/battery");
    try tmp.dir.writeFile(.{ .sub_path = supplies ++ "/battery/type", .data = "Battery\n" });
    try tmp.dir.writeFile(.{ .sub_path = supplies ++ "/battery/capacity", .data = "75\n" });
    try tmp.dir.writeFile(.{ .sub_path = supplies ++ "/battery/status", .data = "Charging\n" });
    const battery = (try readBattery(testing.allocator, tmp.dir, ".")).?;
    try testing.expectEqual(@as(u8, 75), battery.percent);
    try testing.expectEqual(monitor.BatteryState.charging, battery.state);
    try testing.expectError(error.OutOfMemory, readBattery(testing.failing_allocator, tmp.dir, "."));
}
