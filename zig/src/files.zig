// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! What the file chooser needs to know about names and directories.

const std = @import("std");
const builtin = @import("builtin");

/// If the name fits the pattern:
///   *          any number of characters
///   ?          one character
///   [a-z_]     one of these, [^...] or [!...] none of them
///   {jp,pn}g   one of these patterns. "|" is the same as ","
///   \x         just x
/// Small letters also stand for the large ones.
pub fn match(name: []const u8, pattern: []const u8) bool {
    var s = name;
    var p = pattern;
    while (0 < p.len) {
        const c = p[0];
        p = p[1..];
        switch (c) {
            '?' => {
                if (s.len == 0) return false;
                const n = std.unicode.utf8ByteSequenceLength(s[0]) catch 1;
                s = s[@min(n, s.len)..];
            },
            '*' => {
                if (p.len == 0) return true;
                while (!match(s, p)) {
                    if (s.len == 0) return false;
                    s = s[1..];
                }
                return true;
            },
            '[' => {
                if (s.len == 0) return false;
                const end = std.mem.indexOfScalarPos(u8, p, @min(p.len, 1), ']') orelse return false;
                if (!inSet(s[0], p[0..end])) return false;
                s = s[1..];
                p = p[end + 1 ..];
            },
            '{' => while (true) {
                if (match(s, p)) return true;
                p = p[(nextOption(p) orelse return false)..];
            },
            // The end of one of several, so go on after the others.
            '|', ',' => while (nextOption(p)) |n| {
                p = p[n..];
            } else {
                p = p[closing(p)..];
            },
            '}' => {},
            else => {
                var wanted = c;
                if (c == '\\' and 0 < p.len) {
                    wanted = p[0];
                    p = p[1..];
                }
                if (s.len == 0 or (s[0] != wanted and std.ascii.toLower(s[0]) != wanted)) return false;
                s = s[1..];
            },
        }
    }
    return s.len == 0;
}

fn inSet(c: u8, set: []const u8) bool {
    const reverse = 1 < set.len and (set[0] == '^' or set[0] == '!');
    const all = if (reverse) set[1..] else set;
    var found = false;
    var i: usize = 0;
    while (i < all.len) {
        if (i + 2 < all.len and all[i + 1] == '-') {
            if (all[i] <= c and c <= all[i + 2]) found = true;
            i += 3;
        } else {
            if (c == all[i]) found = true;
            i += 1;
        }
    }
    return found != reverse;
}

/// Where the next pattern in the braces starts.
fn nextOption(p: []const u8) ?usize {
    const n = endOfOption(p);
    return if (n < p.len and p[n] != '}') n + 1 else null;
}
fn closing(p: []const u8) usize {
    return @min(p.len, endOfOption(p) + 1);
}
fn endOfOption(p: []const u8) usize {
    var nesting: usize = 0;
    var i: usize = 0;
    while (i < p.len) : (i += 1) switch (p[i]) {
        '\\' => i += 1,
        '{' => nesting += 1,
        '}' => if (nesting == 0) return i else {
            nesting -= 1;
        },
        '|', ',' => if (nesting == 0) return i,
        else => {},
    };
    return p.len;
}

/// Ignores case, and compares numbers by their value: a2 comes before a10.
pub fn lessThan(a: []const u8, b: []const u8) bool {
    return order(a, b) == .lt;
}

/// The same for sorting. Only equal if they are the same.
pub fn order(a: []const u8, b: []const u8) std.math.Order {
    var i: usize = 0;
    var j: usize = 0;
    while (i < a.len and j < b.len) {
        if (std.ascii.isDigit(a[i]) and std.ascii.isDigit(b[j])) {
            const x = number(a, &i);
            const y = number(b, &j);
            // Without zeros in front the longer one is larger.
            const by_value = std.math.order(x.len, y.len);
            const o = if (by_value == .eq) std.mem.order(u8, x, y) else by_value;
            if (o != .eq) return o;
            continue;
        }
        const o = std.math.order(std.ascii.toLower(a[i]), std.ascii.toLower(b[j]));
        if (o != .eq) return o;
        i += 1;
        j += 1;
    }
    const rest = std.math.order(a.len - i, b.len - j);
    // Never equal if they are different, so that the order is always the same.
    return if (rest == .eq) std.mem.order(u8, a, b) else rest;
}

fn number(text: []const u8, at: *usize) []const u8 {
    while (at.* < text.len and text[at.*] == '0') at.* += 1;
    const start = at.*;
    while (at.* < text.len and std.ascii.isDigit(text[at.*])) at.* += 1;
    return text[start..at.*];
}

pub const Entry = struct {
    name: []const u8,
    is_directory: bool,

    fn before(_: void, a: Entry, b: Entry) bool {
        if (a.is_directory != b.is_directory) return a.is_directory;
        return lessThan(a.name, b.name);
    }
};

pub const Wanted = struct {
    /// For files. Directories are always there.
    pattern: []const u8 = "*",
    files: bool = true,
    /// Those that begin with a dot.
    hidden: bool = false,
};

/// Directories come first. The arena owns everything.
pub fn list(arena: std.mem.Allocator, io: std.Io, path: []const u8, wanted: Wanted) ![]Entry {
    var dir = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer dir.close(io);
    var all: std.ArrayList(Entry) = .empty;
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (!wanted.hidden and e.name[0] == '.') continue;
        const is_directory = switch (e.kind) {
            .directory => true,
            .sym_link, .unknown => if (dir.statFile(io, e.name, .{})) |s| s.kind == .directory else |_| false,
            else => false,
        };
        if (!is_directory and (!wanted.files or !match(e.name, wanted.pattern))) continue;
        try all.append(arena, .{ .name = try arena.dupe(u8, e.name), .is_directory = is_directory });
    }
    std.mem.sort(Entry, all.items, {}, Entry.before);
    return all.items;
}

/// The paths in what file managers and others pass on, one file:// address in each
/// line. Null if it has other addresses, too.
pub fn fromAddresses(arena: std.mem.Allocator, text: []const u8) error{OutOfMemory}!?[]const []const u8 {
    var all: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.tokenizeAny(u8, text, "\r\n\x00");
    while (lines.next()) |line| {
        if (line[0] == '#') continue;
        const scheme = "file:";
        if (!std.ascii.startsWithIgnoreCase(line, scheme)) return null;
        var path = line[scheme.len..];
        // After two slashes comes the name of the computer, mostly empty.
        if (std.mem.startsWith(u8, path, "//")) path = path[std.mem.indexOfScalarPos(u8, path, 2, '/') orelse return null ..];
        const decoded = std.Uri.percentDecodeInPlace(try arena.dupe(u8, path));
        if (decoded.len == 0 or std.mem.indexOfScalar(u8, decoded, 0) != null) return null;
        try all.append(arena, decoded);
    }
    return if (0 < all.items.len) all.items else null;
}

/// The other way round, for absolute paths.
pub fn appendAddresses(gpa: std.mem.Allocator, to: *std.ArrayList(u8), paths: []const []const u8) error{OutOfMemory}!void {
    for (paths) |path| {
        try to.appendSlice(gpa, "file://");
        for (path) |c| switch (c) {
            'a'...'z', 'A'...'Z', '0'...'9', '/', '-', '.', '_', '~' => try to.append(gpa, c),
            else => {
                const digits = "0123456789ABCDEF";
                try to.appendSlice(gpa, &.{ '%', digits[c >> 4], digits[c & 15] });
            },
        };
        try to.appendSlice(gpa, "\r\n");
    }
}

test appendAddresses {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var text: std.ArrayList(u8) = .empty;
    try appendAddresses(a, &text, &.{ "/tmp/a b", "/c\xc3\xa4" });
    try std.testing.expectEqualStrings("file:///tmp/a%20b\r\nfile:///c%C3%A4\r\n", text.items);
    const names = [_][]const u8{ "/a%20b", "/#x?y=1&z", "/two\nlines\r", "/\xff\x01", "/~a-b_c.d/", "/'\"\\;:@+" };
    text.clearRetainingCapacity();
    try appendAddresses(a, &text, &names);
    const back = (try fromAddresses(a, text.items)).?;
    try std.testing.expectEqual(names.len, back.len);
    for (names, back) |name, b| try std.testing.expectEqualStrings(name, b);
}

test "addresses of files" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const all = (try fromAddresses(a, "# two\r\nfile:///tmp/a%20b\r\nfile://host/c%C3%A4\r\nfile:/d\r\n\x00")).?;
    try std.testing.expectEqual(3, all.len);
    try std.testing.expectEqualStrings("/tmp/a b", all[0]);
    try std.testing.expectEqualStrings("/c\xc3\xa4", all[1]);
    try std.testing.expectEqualStrings("/d", all[2]);
    for ([_][]const u8{ "", "\r\n", "http://a/b", "file:///a\nhttp://b", "file://", "file:", "file:///a%00b" }) |bad|
        try std.testing.expectEqual(null, try fromAddresses(a, bad));
}

pub const Kind = enum { nothing, file, directory, other };

/// Follows links.
pub fn kindOf(io: std.Io, path: []const u8) Kind {
    const s = std.Io.Dir.cwd().statFile(io, path, .{}) catch return .nothing;
    return switch (s.kind) {
        .file => .file,
        .directory => .directory,
        else => .other,
    };
}

/// As in "1.2 MB".
pub fn writeSize(buffer: *[16]u8, size: u64) []const u8 {
    if (size < 1000) return std.fmt.bufPrint(buffer, "{d} B", .{size}) catch unreachable;
    var v = @as(f64, @floatFromInt(size)) / 1000;
    for ([_][]const u8{ "kB", "MB", "GB", "TB", "PB" }) |unit| {
        // What would be shown as 1000 is one of the next unit.
        if (v < 9.95) return std.fmt.bufPrint(buffer, "{d:.1} {s}", .{ v, unit }) catch unreachable;
        if (v < 999.5) return std.fmt.bufPrint(buffer, "{d:.0} {s}", .{ v, unit }) catch unreachable;
        v /= 1000;
    }
    return "huge";
}

const has_local_time = builtin.link_libc and builtin.os.tag != .windows;

const libc = struct {
    /// All systems have more fields after these, but not more than fit here.
    const Tm = extern struct { sec: c_int, min: c_int, hour: c_int, mday: c_int, mon: c_int, year: c_int, more: [16]c_long };
    extern "c" fn localtime_r(time: *const std.c.time_t, result: *Tm) ?*Tm;
};

pub const LocalTime = struct { year: u32, month: u32, day: u32, hour: u32, minute: u32, second: u32 };

/// In the time zone of the user if the C library is there to tell, else in UTC.
pub fn localTime(seconds: i64) ?LocalTime {
    if (has_local_time) {
        var tm: libc.Tm = undefined;
        const t = std.math.cast(std.c.time_t, seconds) orelse return null;
        if (libc.localtime_r(&t, &tm) == null) return null;
        return .{
            .year = std.math.cast(u32, @as(i64, tm.year) + 1900) orelse return null,
            .month = @intCast(tm.mon + 1),
            .day = @intCast(tm.mday),
            .hour = @intCast(tm.hour),
            .minute = @intCast(tm.min),
            .second = @intCast(tm.sec),
        };
    }
    // The end of the year 9999.
    if (seconds < 0 or 253402300799 < seconds) return null;
    const e: std.time.epoch.EpochSeconds = .{ .secs = @intCast(seconds) };
    const day = e.getEpochDay().calculateYearDay();
    const month = day.calculateMonthDay();
    const time = e.getDaySeconds();
    return .{
        .year = day.year,
        .month = month.month.numeric(),
        .day = month.day_index + 1,
        .hour = time.getHoursIntoDay(),
        .minute = time.getMinutesIntoHour(),
        .second = time.getSecondsIntoMinute(),
    };
}

/// As in "2026-12-22 18:30".
pub fn writeTime(buffer: *[24]u8, seconds: i64) []const u8 {
    const t = localTime(seconds) orelse return "";
    return print(buffer, t.year, t.month, t.day, t.hour, t.minute);
}

fn print(buffer: *[24]u8, year: u32, month: u32, day: u32, hour: u32, minute: u32) []const u8 {
    return std.fmt.bufPrint(buffer, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}", .{ year, month, day, hour, minute }) catch "";
}

/// Null if it is not known.
pub fn home() ?[]const u8 {
    if (!builtin.link_libc) return null;
    const path = std.mem.span(std.c.getenv(if (builtin.os.tag == .windows) "USERPROFILE" else "HOME") orelse return null);
    return if (std.fs.path.isAbsolute(path)) path else null;
}

test writeSize {
    var b: [16]u8 = undefined;
    for ([_]struct { u64, []const u8 }{
        .{ 0, "0 B" },          .{ 999, "999 B" },      .{ 1000, "1.0 kB" },
        .{ 9_949, "9.9 kB" },   .{ 9_950, "10 kB" },    .{ 999_499, "999 kB" },
        .{ 999_500, "1.0 MB" }, .{ 1 << 40, "1.1 TB" }, .{ std.math.maxInt(u64), "huge" },
    }) |v| try std.testing.expectEqualStrings(v[1], writeSize(&b, v[0]));
}

test writeTime {
    var b: [24]u8 = undefined;
    // The time zone is not known.
    const text = writeTime(&b, 1_000_000_000);
    try std.testing.expectEqual(16, text.len);
    try std.testing.expect(std.mem.startsWith(u8, text, "2001-09-"));
    _ = writeTime(&b, std.math.maxInt(i64));
    _ = writeTime(&b, -1);
}

test match {
    const expect = std.testing.expect;
    try expect(match("main.zig", "*.zig"));
    try expect(match("MAIN.ZIG", "*.zig"));
    try expect(!match("main.zig", "*.ZIG"));
    try expect(!match("main.zig", "*.zi"));
    try expect(match("a.png", "*.{jp,pn}g") and match("a.jpg", "*.{jp|pn}g"));
    try expect(!match("a.gif", "*.{jpg,png}"));
    try expect(match("ab", "a{b,c{d,e}}") and match("ace", "a{b,c{d,e}}"));
    try expect(!match("acf", "a{b,c{d,e}}") and match("abx", "a{b,c{d,e}}x"));
    try expect(match("x7", "x[0-9]") and !match("xa", "x[0-9]") and match("xa", "x[^0-9]"));
    try expect(match("x-", "x[a-]") and match("x]", "x[]]"));
    try expect(match("\u{fc}.c", "?.c") and match("a*", "a\\*") and !match("ab", "a\\*"));
    try expect(match("", "*") and match("", "") and !match("", "?") and !match("", "[a]"));
    // Unfinished patterns while they are typed.
    for ([_][]const u8{ "[", "[a", "{", "{a", "{a,", "\\", "[^", "[]", "a{b{" }) |p| _ = match("a", p);
}

test lessThan {
    const names = [_][]const u8{ "a", "A1", "a2", "a010", "a10b", "B", "c" };
    for (names[0 .. names.len - 1], names[1..]) |a, b| {
        try std.testing.expect(lessThan(a, b));
        try std.testing.expect(!lessThan(b, a));
    }
    try std.testing.expect(lessThan("A", "a") != lessThan("a", "A"));
}
