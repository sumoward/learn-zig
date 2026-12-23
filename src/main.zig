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
    sample_ms: u64 = 250,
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
    const options = parseArgs(args[1..]) catch {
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
            if (i >= args.len) return error.MissingValue;
            opts.sample_ms = std.fmt.parseInt(u64, args[i], 10) catch return error.InvalidValue;
        } else if (std.mem.eql(u8, arg, "--state-file")) {
            i += 1;
            if (i >= args.len) return error.MissingValue;
            opts.state_file = args[i];
        } else if (std.mem.eql(u8, arg, "--proc-root")) {
            i += 1;
            if (i >= args.len) return error.MissingValue;
            opts.proc_root = args[i];
        } else if (std.mem.eql(u8, arg, "--sys-root")) {
            i += 1;
            if (i >= args.len) return error.MissingValue;
            opts.sys_root = args[i];
        } else {
            return error.UnknownArgument;
        }
    }
    return opts;
}

fn readUnder(allocator: std.mem.Allocator, root: []const u8, sub_path: []const u8) ![]u8 {
    var dir = try std.fs.cwd().openDir(root, .{});
    defer dir.close();
    return dir.readFileAlloc(allocator, sub_path, 1 << 20);
}

fn collect(allocator: std.mem.Allocator, opts: Options) !monitor.Snapshot {
    const stat_text = try readUnder(allocator, opts.proc_root, "stat");
    const current = try monitor.parseCpuTimes(stat_text);

    const cpu_percent = if (opts.state_file) |path| blk: {
        const previous = readState(allocator, path);
        // Write the new sample even if reading the old one failed, so the
        // next run always has something fresh to diff against.
        writeState(allocator, path, current) catch {};
        break :blk if (previous) |prev|
            monitor.cpuPercent(prev, current)
        else
            current.sinceBootPercent();
    } else blk: {
        if (opts.sample_ms == 0) break :blk current.sinceBootPercent();
        std.time.sleep(opts.sample_ms * std.time.ns_per_ms);
        const second_text = try readUnder(allocator, opts.proc_root, "stat");
        const second = try monitor.parseCpuTimes(second_text);
        break :blk monitor.cpuPercent(current, second);
    };

    return .{
        .cpu_percent = cpu_percent,
        .mem = try monitor.parseMemInfo(try readUnder(allocator, opts.proc_root, "meminfo")),
        .load = try monitor.parseLoadAvg(try readUnder(allocator, opts.proc_root, "loadavg")),
        .uptime_seconds = try monitor.parseUptime(try readUnder(allocator, opts.proc_root, "uptime")),
        .battery = readBattery(allocator, opts.sys_root),
    };
}

fn readState(allocator: std.mem.Allocator, path: []const u8) ?monitor.CpuTimes {
    const text = std.fs.cwd().readFileAlloc(allocator, path, 4096) catch return null;
    return monitor.CpuTimes.parseState(text) catch null;
}

fn writeState(allocator: std.mem.Allocator, path: []const u8, times: monitor.CpuTimes) !void {
    const text = try times.formatState(allocator);
    try std.fs.cwd().writeFile(.{ .sub_path = path, .data = text });
}

/// First power-supply entry that has a capacity file wins. Any failure —
/// no /sys/class/power_supply, no battery, unreadable files — is simply
/// "no battery", which is a normal state for a desktop, not an error.
fn readBattery(allocator: std.mem.Allocator, sys_root: []const u8) ?monitor.Battery {
    var root = std.fs.cwd().openDir(sys_root, .{}) catch return null;
    defer root.close();
    var supplies = root.openDir("class/power_supply", .{ .iterate = true }) catch return null;
    defer supplies.close();

    var it = supplies.iterate();
    while (it.next() catch return null) |entry| {
        if (entry.kind != .directory and entry.kind != .sym_link) continue;
        var dir = supplies.openDir(entry.name, .{}) catch continue;
        defer dir.close();
        const capacity = dir.readFileAlloc(allocator, "capacity", 64) catch continue;
        const status = dir.readFileAlloc(allocator, "status", 64) catch "Unknown";
        if (monitor.parseBattery(capacity, status)) |battery| {
            return battery;
        } else |_| continue;
    }
    return null;
}
