//! Core logic for omarchy-sysmon: parse Linux /proc and /sys files into a
//! snapshot, classify it, and format it for a terminal or for Waybar.
//!
//! Everything here is pure text-in/value-out so it can be tested without a
//! real machine: the fixtures under examples/ are exactly the strings the
//! tests feed in. Allocation is always explicit — every function that
//! allocates takes an allocator and returns memory the caller owns.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const ParseError = error{
    MissingField,
    InvalidFormat,
};

/// Busy vs idle jiffies from the aggregate "cpu" line of /proc/stat.
pub const CpuTimes = struct {
    busy: u64,
    total: u64,

    /// CPU use since boot, as a percentage. Used on the first run with a
    /// state file, before there is a previous sample to diff against.
    pub fn sinceBootPercent(self: CpuTimes) f64 {
        if (self.total == 0) return 0;
        return percent(self.busy, self.total);
    }

    /// State-file format: one line, "busy total". Deliberately boring.
    pub fn formatState(self: CpuTimes, allocator: Allocator) ![]u8 {
        return std.fmt.allocPrint(allocator, "{d} {d}\n", .{ self.busy, self.total });
    }

    pub fn parseState(text: []const u8) ParseError!CpuTimes {
        var it = std.mem.tokenizeAny(u8, text, " \t\r\n");
        const busy = try parseU64(it.next() orelse return error.InvalidFormat);
        const total = try parseU64(it.next() orelse return error.InvalidFormat);
        if (it.next() != null or busy > total) return error.InvalidFormat;
        return .{ .busy = busy, .total = total };
    }
};

pub const MemInfo = struct {
    total_kb: u64,
    available_kb: u64,
    swap_total_kb: u64 = 0,
    swap_free_kb: u64 = 0,

    pub fn usedPercent(self: MemInfo) f64 {
        if (self.total_kb == 0) return 0;
        return percent(self.total_kb -| self.available_kb, self.total_kb);
    }
};

pub const LoadAvg = struct {
    one: f64,
    five: f64,
    fifteen: f64,
};

pub const BatteryState = enum {
    charging,
    discharging,
    full,
    unknown,

    pub fn parse(text: []const u8) BatteryState {
        const trimmed = std.mem.trim(u8, text, " \t\r\n");
        // std.meta.stringToEnum does the string->enum mapping for us.
        return std.meta.stringToEnum(BatteryState, lowerAscii(trimmed)) orelse
            if (std.ascii.eqlIgnoreCase(trimmed, "Not charging")) .full else .unknown;
    }

    fn lowerAscii(text: []const u8) []const u8 {
        // The /sys values are "Charging", "Discharging", "Full", "Unknown".
        // Matching case-insensitively via a comptime table keeps parse()
        // allocation-free: no lowercased copy is ever made.
        const table = comptime .{
            .{ "Charging", "charging" },
            .{ "Discharging", "discharging" },
            .{ "Full", "full" },
            .{ "Unknown", "unknown" },
        };
        inline for (table) |pair| {
            if (std.ascii.eqlIgnoreCase(text, pair[0])) return pair[1];
        }
        return text;
    }
};

pub const Battery = struct {
    percent: u8,
    state: BatteryState,
};

pub const Status = enum {
    normal,
    warning,
    critical,

    pub fn name(self: Status) []const u8 {
        return @tagName(self);
    }
};

pub const Snapshot = struct {
    cpu_percent: f64,
    mem: MemInfo,
    load: LoadAvg,
    uptime_seconds: u64,
    battery: ?Battery = null,

    pub fn status(self: Snapshot) Status {
        return classify(self.cpu_percent, self.mem.usedPercent(), self.battery);
    }
};

fn percent(part: u64, whole: u64) f64 {
    if (whole == 0) return 0;
    const p = @as(f64, @floatFromInt(part)) / @as(f64, @floatFromInt(whole)) * 100.0;
    return std.math.clamp(p, 0, 100);
}

fn parseU64(text: []const u8) ParseError!u64 {
    return std.fmt.parseInt(u64, text, 10) catch return error.InvalidFormat;
}

fn parseLoad(text: []const u8) ParseError!f64 {
    const load = std.fmt.parseFloat(f64, text) catch return error.InvalidFormat;
    if (load < 0 or std.math.isNan(load) or std.math.isInf(load)) return error.InvalidFormat;
    return load;
}

fn addCounters(a: u64, b: u64) ParseError!u64 {
    return std.math.add(u64, a, b) catch return error.InvalidFormat;
}

/// Parse the aggregate cpu line: "cpu  user nice system idle iowait irq
/// softirq steal guest guest_nice". Per-core lines ("cpu0 ...") are skipped
/// because they do not start with "cpu ".
pub fn parseCpuTimes(text: []const u8) ParseError!CpuTimes {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "cpu ")) continue;
        var fields = std.mem.tokenizeAny(u8, line[4..], " \t");
        var values: [8]u64 = .{0} ** 8;
        var count: usize = 0;
        while (fields.next()) |field| {
            if (count >= values.len) break;
            values[count] = try parseU64(field);
            count += 1;
        }
        if (count < 5) return error.InvalidFormat;
        // user, nice, system, irq, softirq, steal are busy;
        // idle and iowait are not.
        var busy: u64 = 0;
        for ([_]usize{ 0, 1, 2, 5, 6, 7 }) |i| busy = try addCounters(busy, values[i]);
        const idle = try addCounters(values[3], values[4]);
        return .{ .busy = busy, .total = try addCounters(busy, idle) };
    }
    return error.MissingField;
}

/// A regressed counter falls back to the since-boot average. An unchanged
/// total (e.g. a very short interval) reports 0%, not a division by zero.
pub fn cpuPercent(previous: CpuTimes, current: CpuTimes) f64 {
    if (current.total < previous.total or current.busy < previous.busy) return current.sinceBootPercent();
    return percent(current.busy - previous.busy, current.total - previous.total);
}

/// Parse the fields we need out of /proc/meminfo. The key list is comptime:
/// the loop over keys is unrolled at compile time with `inline for`, and a
/// typo'd key is a compile error rather than a silent miss at runtime.
pub fn parseMemInfo(text: []const u8) ParseError!MemInfo {
    var mem = MemInfo{ .total_kb = 0, .available_kb = 0 };
    var found_total = false;
    var found_available = false;

    const keys = comptime .{
        .{ "MemTotal", "total_kb" },
        .{ "MemAvailable", "available_kb" },
        .{ "SwapTotal", "swap_total_kb" },
        .{ "SwapFree", "swap_free_kb" },
    };

    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        inline for (keys) |pair| {
            if (std.mem.startsWith(u8, line, pair[0] ++ ":")) {
                var fields = std.mem.tokenizeAny(u8, line[pair[0].len + 1 ..], " \t");
                const value = try parseU64(fields.next() orelse return error.InvalidFormat);
                @field(mem, pair[1]) = value;
                if (comptime std.mem.eql(u8, pair[0], "MemTotal")) found_total = true;
                if (comptime std.mem.eql(u8, pair[0], "MemAvailable")) found_available = true;
            }
        }
    }
    if (!found_total or !found_available) return error.MissingField;
    return mem;
}

pub fn parseLoadAvg(text: []const u8) ParseError!LoadAvg {
    var fields = std.mem.tokenizeAny(u8, text, " \t\r\n");
    return .{
        .one = try parseLoad(fields.next() orelse return error.InvalidFormat),
        .five = try parseLoad(fields.next() orelse return error.InvalidFormat),
        .fifteen = try parseLoad(fields.next() orelse return error.InvalidFormat),
    };
}

/// /proc/uptime is "seconds_up seconds_idle", both fractional.
pub fn parseUptime(text: []const u8) ParseError!u64 {
    var fields = std.mem.tokenizeAny(u8, text, " \t\r\n");
    const seconds = fields.next() orelse return error.InvalidFormat;
    var parts = std.mem.splitScalar(u8, seconds, '.');
    const whole = parts.first();
    if (!isDecimal(whole)) return error.InvalidFormat;
    if (parts.next()) |fraction| {
        if (!isDecimal(fraction) or parts.next() != null) return error.InvalidFormat;
    }
    return parseU64(whole);
}

fn isDecimal(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

pub fn parseBattery(capacity_text: []const u8, status_text: []const u8) ParseError!Battery {
    const trimmed = std.mem.trim(u8, capacity_text, " \t\r\n");
    const value = std.fmt.parseInt(u16, trimmed, 10) catch return error.InvalidFormat;
    if (value > 100) return error.InvalidFormat;
    return .{
        .percent = @intCast(value),
        .state = BatteryState.parse(status_text),
    };
}

/// One place decides what "bad" means, so the terminal view, the JSON view
/// and the Waybar CSS class can never disagree.
pub fn classify(cpu_percent: f64, mem_percent: f64, battery: ?Battery) Status {
    if (cpu_percent >= 90 or mem_percent >= 90) return .critical;
    if (battery) |bat| {
        if (bat.state == .discharging and bat.percent <= 15) return .critical;
        if (bat.state == .discharging and bat.percent <= 30) return .warning;
    }
    if (cpu_percent >= 75 or mem_percent >= 75) return .warning;
    return .normal;
}

pub fn formatUptime(allocator: Allocator, total_seconds: u64) ![]u8 {
    const days = total_seconds / 86_400;
    const hours = (total_seconds % 86_400) / 3_600;
    const minutes = (total_seconds % 3_600) / 60;
    if (days > 0) return std.fmt.allocPrint(allocator, "{d}d {d}h {d}m", .{ days, hours, minutes });
    if (hours > 0) return std.fmt.allocPrint(allocator, "{d}h {d}m", .{ hours, minutes });
    return std.fmt.allocPrint(allocator, "{d}m", .{minutes});
}

fn gib(kb: u64) f64 {
    return @as(f64, @floatFromInt(kb)) / 1024.0 / 1024.0;
}

pub fn formatHuman(allocator: Allocator, snap: Snapshot) ![]u8 {
    var out = std.ArrayList(u8).init(allocator);
    errdefer out.deinit();
    const w = out.writer();

    try w.print("CPU    {d:.1}%  (load {d:.2} {d:.2} {d:.2})\n", .{
        snap.cpu_percent, snap.load.one, snap.load.five, snap.load.fifteen,
    });
    try w.print("Memory {d:.1}%  ({d:.1} of {d:.1} GiB available)\n", .{
        snap.mem.usedPercent(), gib(snap.mem.available_kb), gib(snap.mem.total_kb),
    });
    if (snap.mem.swap_total_kb > 0) {
        try w.print("Swap   {d:.1} of {d:.1} GiB free\n", .{
            gib(snap.mem.swap_free_kb), gib(snap.mem.swap_total_kb),
        });
    }
    if (snap.battery) |bat| {
        try w.print("Battery {d}% ({s})\n", .{ bat.percent, @tagName(bat.state) });
    } else {
        try w.writeAll("Battery none found\n");
    }
    const uptime = try formatUptime(allocator, snap.uptime_seconds);
    defer allocator.free(uptime);
    try w.print("Uptime {s}\nStatus {s}\n", .{ uptime, snap.status().name() });

    return out.toOwnedSlice();
}

/// The shape Waybar's custom module expects on stdout:
/// {"text": ..., "tooltip": ..., "class": ..., "percentage": ...}
const WaybarJson = struct {
    text: []const u8,
    tooltip: []const u8,
    class: []const u8,
    percentage: u8,
};

pub fn formatWaybar(allocator: Allocator, snap: Snapshot) ![]u8 {
    var text = std.ArrayList(u8).init(allocator);
    defer text.deinit();
    try text.writer().print("CPU {d:.0}% · RAM {d:.0}%", .{ snap.cpu_percent, snap.mem.usedPercent() });
    if (snap.battery) |bat| {
        try text.writer().print(" · BAT {d}%", .{bat.percent});
    }

    const tooltip = try formatHuman(allocator, snap);
    defer allocator.free(tooltip);

    const payload = WaybarJson{
        .text = text.items,
        .tooltip = std.mem.trimRight(u8, tooltip, "\n"),
        .class = snap.status().name(),
        .percentage = @intFromFloat(@round(snap.cpu_percent)),
    };
    return std.json.stringifyAlloc(allocator, payload, .{});
}

pub fn formatJson(allocator: Allocator, snap: Snapshot) ![]u8 {
    // Written by hand rather than via std.json: std.json prints f64 values
    // in scientific notation (1.65e1), and every field here is a number, a
    // fixed enum name, or null, so there is nothing to escape. The Waybar
    // formatter above does use std.json, because its tooltip needs escaping.
    var out = std.ArrayList(u8).init(allocator);
    errdefer out.deinit();
    const w = out.writer();
    try w.print(
        \\{{
        \\  "cpu_percent": {d:.1},
        \\  "mem_used_percent": {d:.1},
        \\  "mem_total_kb": {d},
        \\  "mem_available_kb": {d},
        \\  "load_1": {d:.2},
        \\  "load_5": {d:.2},
        \\  "load_15": {d:.2},
        \\  "uptime_seconds": {d},
        \\
    , .{
        snap.cpu_percent,
        snap.mem.usedPercent(),
        snap.mem.total_kb,
        snap.mem.available_kb,
        snap.load.one,
        snap.load.five,
        snap.load.fifteen,
        snap.uptime_seconds,
    });
    if (snap.battery) |bat| {
        try w.print("  \"battery_percent\": {d},\n  \"battery_state\": \"{s}\",\n", .{ bat.percent, @tagName(bat.state) });
    } else {
        try w.writeAll("  \"battery_percent\": null,\n  \"battery_state\": null,\n");
    }
    try w.print("  \"status\": \"{s}\"\n}}\n", .{snap.status().name()});
    return out.toOwnedSlice();
}

// ---------------------------------------------------------------------------
// Tests. `zig build test` runs these with std.testing.allocator, which fails
// the test if anything allocated is not freed — leak-checking for free.
// ---------------------------------------------------------------------------

const testing = std.testing;

const sample_stat =
    \\cpu  1000 20 500 8000 200 0 100 0 0 0
    \\cpu0 500 10 250 4000 100 0 50 0 0 0
    \\intr 12345
    \\
;

test "parseCpuTimes reads the aggregate line, not cpu0" {
    const times = try parseCpuTimes(sample_stat);
    // busy = 1000+20+500+0+100+0, idle = 8000+200
    try testing.expectEqual(@as(u64, 1620), times.busy);
    try testing.expectEqual(@as(u64, 9820), times.total);
}

test "parseCpuTimes errors when there is no aggregate line" {
    try testing.expectError(error.MissingField, parseCpuTimes("cpu0 1 2 3 4 5\n"));
    try testing.expectError(error.InvalidFormat, parseCpuTimes("cpu  a b c d e\n"));
}

test "parseCpuTimes rejects overflowing counter sums" {
    try testing.expectError(error.InvalidFormat, parseCpuTimes("cpu 18446744073709551615 1 0 0 0"));
    try testing.expectError(error.InvalidFormat, parseCpuTimes("cpu 0 0 0 18446744073709551615 1"));
    try testing.expectError(error.InvalidFormat, parseCpuTimes("cpu 18446744073709551615 0 0 1 0"));
    const max = try parseCpuTimes("cpu 18446744073709551615 0 0 0 0");
    try testing.expectEqual(std.math.maxInt(u64), max.total);
}

test "cpuPercent diffs two samples" {
    const prev = CpuTimes{ .busy = 1620, .total = 9820 };
    const cur = CpuTimes{ .busy = 1870, .total = 10820 };
    // 250 busy of 1000 total jiffies.
    try testing.expectApproxEqAbs(@as(f64, 25.0), cpuPercent(prev, cur), 0.001);
}

test "cpuPercent with no elapsed jiffies is zero, not NaN" {
    const times = CpuTimes{ .busy = 10, .total = 100 };
    try testing.expectEqual(@as(f64, 0), cpuPercent(times, times));
}

test "cpuPercent falls back when either counter regresses" {
    const current = CpuTimes{ .busy = 25, .total = 100 };
    try testing.expectEqual(@as(f64, 25), cpuPercent(.{ .busy = 20, .total = 200 }, current));
    try testing.expectEqual(@as(f64, 25), cpuPercent(.{ .busy = 30, .total = 50 }, current));
}

test "sinceBootPercent and state round-trip" {
    const times = CpuTimes{ .busy = 250, .total = 1000 };
    try testing.expectApproxEqAbs(@as(f64, 25.0), times.sinceBootPercent(), 0.001);

    const text = try times.formatState(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings("250 1000\n", text);
    try testing.expectEqual(times, try CpuTimes.parseState(text));
    try testing.expectError(error.InvalidFormat, CpuTimes.parseState("soon\n"));
}

test "parseState rejects empty or inconsistent state" {
    try testing.expectError(error.InvalidFormat, CpuTimes.parseState(""));
    try testing.expectError(error.InvalidFormat, CpuTimes.parseState("1 2 extra\n"));
    try testing.expectError(error.InvalidFormat, CpuTimes.parseState("3 2\n"));
}

const sample_meminfo =
    \\MemTotal:       16384000 kB
    \\MemFree:         1024000 kB
    \\MemAvailable:    8192000 kB
    \\Buffers:          512000 kB
    \\SwapTotal:       4194304 kB
    \\SwapFree:        4194304 kB
    \\
;

test "parseMemInfo picks the fields it needs" {
    const mem = try parseMemInfo(sample_meminfo);
    try testing.expectEqual(@as(u64, 16384000), mem.total_kb);
    try testing.expectEqual(@as(u64, 8192000), mem.available_kb);
    try testing.expectEqual(@as(u64, 4194304), mem.swap_total_kb);
    try testing.expectApproxEqAbs(@as(f64, 50.0), mem.usedPercent(), 0.001);
}

test "parseMemInfo requires total and available" {
    try testing.expectError(error.MissingField, parseMemInfo("MemFree: 1 kB\n"));
}

test "parseLoadAvg and parseUptime" {
    const load = try parseLoadAvg("0.52 0.58 0.59 2/1234 5678\n");
    try testing.expectApproxEqAbs(@as(f64, 0.52), load.one, 0.001);
    try testing.expectApproxEqAbs(@as(f64, 0.59), load.fifteen, 0.001);
    try testing.expectError(error.InvalidFormat, parseLoadAvg("busy\n"));

    try testing.expectEqual(@as(u64, 90061), try parseUptime("90061.42 700000.10\n"));
    try testing.expectError(error.InvalidFormat, parseUptime("-5 0\n"));
}

test "parseLoadAvg requires finite nonnegative values" {
    for ([_][]const u8{ "", "NaN 0 0", "0 inf 0", "0 0 -inf", "0 0 -0.1" }) |text| {
        try testing.expectError(error.InvalidFormat, parseLoadAvg(text));
    }
    const load = try parseLoadAvg("0 0 0");
    try testing.expectEqual(@as(f64, 0), load.one);
}

test "parseUptime truncates only a valid decimal fraction without rounding" {
    try testing.expectEqual(@as(u64, 0), try parseUptime("0"));
    try testing.expectEqual(@as(u64, 9007199254740993), try parseUptime("9007199254740993.42 0"));
    try testing.expectEqual(std.math.maxInt(u64), try parseUptime("18446744073709551615.99 0"));
    for ([_][]const u8{ "", "inf", "NaN", "-0.1", ".5", "1.", "1.2.3", "1.2e3", "1.2_3", "18446744073709551616" }) |text| {
        try testing.expectError(error.InvalidFormat, parseUptime(text));
    }
}

test "parseBattery handles sysfs spellings" {
    const charging = try parseBattery("87\n", "Charging\n");
    try testing.expectEqual(@as(u8, 87), charging.percent);
    try testing.expectEqual(BatteryState.charging, charging.state);

    const draining = try parseBattery("12", "Discharging");
    try testing.expectEqual(BatteryState.discharging, draining.state);

    try testing.expectEqual(BatteryState.full, BatteryState.parse("Not charging"));
    try testing.expectEqual(BatteryState.unknown, BatteryState.parse("Banana"));
    try testing.expectError(error.InvalidFormat, parseBattery("101", "Full"));
    try testing.expectError(error.InvalidFormat, parseBattery("lots", "Full"));
}

test "classify thresholds, including battery" {
    try testing.expectEqual(Status.normal, classify(10, 50, null));
    try testing.expectEqual(Status.warning, classify(80, 50, null));
    try testing.expectEqual(Status.warning, classify(10, 76, null));
    try testing.expectEqual(Status.critical, classify(95, 50, null));
    try testing.expectEqual(Status.critical, classify(10, 91, null));

    const low = Battery{ .percent = 12, .state = .discharging };
    const low_but_plugged = Battery{ .percent = 12, .state = .charging };
    const middling = Battery{ .percent = 25, .state = .discharging };
    try testing.expectEqual(Status.critical, classify(10, 50, low));
    try testing.expectEqual(Status.normal, classify(10, 50, low_but_plugged));
    try testing.expectEqual(Status.warning, classify(10, 50, middling));
}

test "formatUptime scales" {
    const cases = .{
        .{ 300, "5m" },
        .{ 3900, "1h 5m" },
        .{ 90061, "1d 1h 1m" },
    };
    inline for (cases) |case| {
        const text = try formatUptime(testing.allocator, case[0]);
        defer testing.allocator.free(text);
        try testing.expectEqualStrings(case[1], text);
    }
}

fn sampleSnapshot() Snapshot {
    return .{
        .cpu_percent = 25,
        .mem = .{ .total_kb = 16384000, .available_kb = 8192000, .swap_total_kb = 4194304, .swap_free_kb = 4194304 },
        .load = .{ .one = 0.52, .five = 0.58, .fifteen = 0.59 },
        .uptime_seconds = 90061,
        .battery = .{ .percent = 87, .state = .charging },
    };
}

test "formatHuman shows every section" {
    const text = try formatHuman(testing.allocator, sampleSnapshot());
    defer testing.allocator.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "CPU    25.0%") != null);
    try testing.expect(std.mem.indexOf(u8, text, "Memory 50.0%") != null);
    try testing.expect(std.mem.indexOf(u8, text, "Battery 87% (charging)") != null);
    try testing.expect(std.mem.indexOf(u8, text, "Uptime 1d 1h 1m") != null);
    try testing.expect(std.mem.indexOf(u8, text, "Status normal") != null);
}

test "formatHuman without a battery says so" {
    var snap = sampleSnapshot();
    snap.battery = null;
    snap.mem.swap_total_kb = 0;
    const text = try formatHuman(testing.allocator, snap);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "Battery none found") != null);
    try testing.expect(std.mem.indexOf(u8, text, "Swap") == null);
}

test "formatWaybar emits the Waybar JSON shape" {
    const text = try formatWaybar(testing.allocator, sampleSnapshot());
    defer testing.allocator.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "\"text\":\"CPU 25% · RAM 50% · BAT 87%\"") != null);
    try testing.expect(std.mem.indexOf(u8, text, "\"class\":\"normal\"") != null);
    try testing.expect(std.mem.indexOf(u8, text, "\"percentage\":25") != null);
    // Tooltip newlines must be escaped, not literal, or Waybar rejects it.
    try testing.expect(std.mem.indexOf(u8, text, "\\n") != null);
}

test "formatJson includes nulls when there is no battery" {
    var snap = sampleSnapshot();
    snap.battery = null;
    const text = try formatJson(testing.allocator, snap);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "\"battery_percent\": null") != null);
    try testing.expect(std.mem.indexOf(u8, text, "\"status\": \"normal\"") != null);
}
