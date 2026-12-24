// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Reads glyph outlines and metrics from TrueType and OpenType fonts. Every access is
//! bounds checked, so that a broken font gives an error. No hinting.

const std = @import("std");
const Cff = @import("Cff.zig");
const OpenType = @import("OpenType.zig");
const Raster = @import("Raster.zig");
const TrueType = @This();

pub const Error = error{InvalidFont};

data: []const u8,
outlines: union(enum) { glyf: Glyf, cff: Cff },
hmtx: []const u8,
/// The chosen cmap subtable.
cmap: []const u8,
metric_count: u32,
/// For scripts whose letters change with their neighbors.
layout: OpenType = .{},
/// Distances between glyphs in older fonts.
kern: []const u8 = &.{},
units_per_em: f32,
ascent: f32,
descent: f32,

const Glyf = struct { data: []const u8, loca: []const u8, long_loca: bool, count: u32 };

pub fn int(comptime T: type, data: []const u8, offset: usize) Error!T {
    const size = @sizeOf(T);
    if (data.len < offset or data.len - offset < size) return error.InvalidFont;
    return std.mem.readInt(T, data[offset..][0..size], .big);
}

pub fn slice(data: []const u8, offset: usize, len: usize) Error![]const u8 {
    if (data.len < offset or data.len - offset < len) return error.InvalidFont;
    return data[offset..][0..len];
}

fn table(data: []const u8, start: usize, tag: *const [4]u8) Error![]const u8 {
    const count = try int(u16, data, start + 4);
    for (0..count) |i| {
        const record = try slice(data, start + 12 + 16 * i, 16);
        if (std.mem.eql(u8, record[0..4], tag))
            return slice(data, try int(u32, record, 8), try int(u32, record, 12));
    }
    return error.InvalidFont;
}

/// Where the font starts in the file. Some have several, and then this is the one with this
/// number, or the first if there are not so many. 16 bytes per font and 12 more are enough.
pub fn startOf(data: []const u8, index: u32) Error!u32 {
    if (!std.mem.startsWith(u8, data, "ttcf")) return 0;
    const n: usize = if (index < try int(u32, data, 8)) index else 0;
    return int(u32, data, 12 + 4 * n);
}

/// `data` must outlive the font. See startOf() for the index.
pub fn init(data: []const u8, index: u32) Error!TrueType {
    const start = try startOf(data, index);
    const head = try table(data, start, "head");
    const hhea = try table(data, start, "hhea");
    const units = try int(u16, head, 18);
    if (units == 0) return error.InvalidFont;
    return .{
        .data = data,
        .outlines = if (table(data, start, "CFF ")) |cff| .{ .cff = try .init(cff) } else |_| .{ .glyf = .{
            .data = try table(data, start, "glyf"),
            .loca = try table(data, start, "loca"),
            .long_loca = try int(i16, head, 50) != 0,
            .count = try int(u16, try table(data, start, "maxp"), 4),
        } },
        .hmtx = try table(data, start, "hmtx"),
        .cmap = try pickCmap(try table(data, start, "cmap")),
        .metric_count = try int(u16, hhea, 34),
        .layout = .{
            .gsub = table(data, start, "GSUB") catch &.{},
            .gpos = table(data, start, "GPOS") catch &.{},
            .gdef = table(data, start, "GDEF") catch &.{},
        },
        .kern = table(data, start, "kern") catch &.{},
        .units_per_em = @floatFromInt(units),
        .ascent = @floatFromInt(try int(i16, hhea, 4)),
        .descent = @floatFromInt(-@as(i32, try int(i16, hhea, 6))),
    };
}

pub fn pickCmap(cmap: []const u8) Error![]const u8 {
    var best: ?[]const u8 = null;
    for (0..try int(u16, cmap, 2)) |i| {
        const platform = try int(u16, cmap, 4 + 8 * i);
        const encoding = try int(u16, cmap, 6 + 8 * i);
        if (platform != 0 and !(platform == 3 and (encoding == 1 or encoding == 10))) continue;
        const offset = try int(u32, cmap, 8 + 8 * i);
        if (cmap.len < offset) return error.InvalidFont;
        switch (try int(u16, cmap, offset)) {
            12 => return cmap[offset..],
            4 => best = cmap[offset..],
            else => {},
        }
    }
    return best orelse error.InvalidFont;
}

pub const Range = struct { first: u21, last: u21 };

/// All characters that this subtable of a cmap has a glyph for, in order.
pub fn coverage(gpa: std.mem.Allocator, cmap: []const u8) (Error || error{OutOfMemory})![]Range {
    var list: std.ArrayList(Range) = .empty;
    errdefer list.deinit(gpa);
    if (try int(u16, cmap, 0) == 12) {
        for (0..try int(u32, cmap, 12)) |i| {
            const group = try slice(cmap, 16 + 12 * i, 12);
            try addRange(gpa, &list, try int(u32, group, 0), try int(u32, group, 4));
        }
    } else {
        const seg2 = try int(u16, cmap, 6);
        var i: usize = 0;
        while (i < seg2) : (i += 2) {
            const last = try int(u16, cmap, 14 + i);
            const first = try int(u16, cmap, 16 + seg2 + i);
            const range_at = 16 + 3 * @as(usize, seg2) + i;
            const range = try int(u16, cmap, range_at);
            if (first == 0xffff) break;
            if (range == 0) {
                try addRange(gpa, &list, first, last);
            } else if (first <= last) for (first..@as(usize, last) + 1) |c| {
                if (try int(u16, cmap, range_at + range + 2 * (c - first)) != 0) try addRange(gpa, &list, @intCast(c), @intCast(c));
            };
        }
    }
    return list.toOwnedSlice(gpa);
}

fn addRange(gpa: std.mem.Allocator, list: *std.ArrayList(Range), first: u32, last: u32) (Error || error{OutOfMemory})!void {
    if (last < first or 0x10ffff < last) return;
    if (0 < list.items.len) {
        const old = &list.items[list.items.len - 1];
        // Or else it could not be searched.
        if (first <= old.last) return error.InvalidFont;
        if (first == @as(u32, old.last) + 1) {
            old.last = @intCast(last);
            return;
        }
    }
    try list.append(gpa, .{ .first = @intCast(first), .last = @intCast(last) });
}

/// Zero, the "missing" glyph, if the font does not have it.
pub fn glyphIndex(f: *const TrueType, codepoint: u21) u32 {
    return f.lookup(codepoint) catch 0;
}

fn lookup(f: *const TrueType, c: u21) Error!u32 {
    if (try int(u16, f.cmap, 0) == 12) {
        var lo: usize = 0;
        var hi: usize = try int(u32, f.cmap, 12);
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const group = 16 + 12 * mid;
            const first = try int(u32, f.cmap, group);
            if (c < first) {
                hi = mid;
            } else if (try int(u32, f.cmap, group + 4) < c) {
                lo = mid + 1;
            } else {
                return (try int(u32, f.cmap, group + 8)) +% (c - first);
            }
        }
        return 0;
    }
    if (0xffff < c) return 0;
    const seg2 = try int(u16, f.cmap, 6);
    var i: usize = 0;
    while (i < seg2) : (i += 2) {
        if (try int(u16, f.cmap, 14 + i) < c) continue;
        const start = try int(u16, f.cmap, 16 + seg2 + i);
        if (c < start) return 0;
        const delta = try int(u16, f.cmap, 16 + 2 * @as(usize, seg2) + i);
        const range_at = 16 + 3 * @as(usize, seg2) + i;
        const range = try int(u16, f.cmap, range_at);
        const code: u16 = @intCast(c);
        if (range == 0) return code +% delta;
        const glyph = try int(u16, f.cmap, range_at + range + 2 * @as(usize, code - start));
        return if (glyph == 0) 0 else glyph +% delta;
    }
    return 0;
}

/// In font units.
/// What the table "kern" adds between two glyphs. Only used if there is nothing about it in GPOS.
pub fn oldKerning(f: *const TrueType, left: u16, right: u16) i32 {
    return f.findKerning(left, right) catch 0;
}

fn findKerning(f: *const TrueType, left: u16, right: u16) Error!i32 {
    if (f.kern.len == 0) return 0;
    // Apple has its own header.
    const is_apple = try int(u16, f.kern, 0) == 1;
    const count = if (is_apple) try int(u32, f.kern, 4) else try int(u16, f.kern, 2);
    const head: usize = if (is_apple) 8 else 6;
    var at: usize = if (is_apple) 8 else 4;
    var total: i32 = 0;
    for (0..@min(count, 64)) |_| {
        const length: usize = if (is_apple) try int(u32, f.kern, at) else try int(u16, f.kern, at + 2);
        const coverage_bits = try int(u16, f.kern, at + 4);
        // Horizontal, only between two glyphs, and a sorted list of pairs.
        const usable = if (is_apple) coverage_bits & 0xe0ff == 0 else coverage_bits & 0xff07 == 1;
        if (usable) {
            var low: usize = 0;
            var high: usize = try int(u16, f.kern, at + head);
            while (low < high) {
                const half = low + (high - low) / 2;
                const pair = at + head + 8 + 6 * half;
                const l = try int(u16, f.kern, pair);
                const r = try int(u16, f.kern, pair + 2);
                if (l == left and r == right) {
                    const v = try int(i16, f.kern, pair + 4);
                    total = if (!is_apple and coverage_bits & 8 != 0) v else total + v;
                    break;
                }
                if (l < left or (l == left and r < right)) low = half + 1 else high = half;
            }
        }
        if (length == 0) break;
        at += length;
    }
    return total;
}

pub fn advance(f: *const TrueType, glyph: u32) f32 {
    if (f.metric_count == 0) return 0;
    const v = int(u16, f.hmtx, 4 * @as(usize, @min(glyph, f.metric_count - 1))) catch 0;
    return @floatFromInt(v);
}

fn glyphData(f: *const Glyf, glyph: u32) Error![]const u8 {
    if (f.count <= glyph) return error.InvalidFont;
    const g: usize = glyph;
    const start: usize, const end: usize = if (f.long_loca)
        .{ try int(u32, f.loca, 4 * g), try int(u32, f.loca, 4 * g + 4) }
    else
        .{ 2 * @as(usize, try int(u16, f.loca, 2 * g)), 2 * @as(usize, try int(u16, f.loca, 2 * g + 2)) };
    if (end < start) return error.InvalidFont;
    return slice(f.data, start, end - start);
}

pub const Box = struct { x0: f32, y0: f32, x1: f32, y1: f32 };

/// In font units with y going up. Null for blank glyphs such as space.
pub fn bounds(f: *const TrueType, glyph: u32) Error!?Box {
    const outlines = switch (f.outlines) {
        .cff => |*c| return c.bounds(glyph),
        .glyf => |*g| g,
    };
    const g = try glyphData(outlines, glyph);
    if (g.len == 0) return null;
    return .{
        .x0 = @floatFromInt(try int(i16, g, 2)),
        .y0 = @floatFromInt(try int(i16, g, 4)),
        .x1 = @floatFromInt(try int(i16, g, 6)),
        .y1 = @floatFromInt(try int(i16, g, 8)),
    };
}

/// Maps font units to pixels.
pub const Transform = struct {
    xx: f32,
    xy: f32 = 0,
    yx: f32 = 0,
    yy: f32,
    dx: f32 = 0,
    dy: f32 = 0,

    pub fn apply(t: Transform, p: Raster.Point) Raster.Point {
        return .{ .x = t.xx * p.x + t.xy * p.y + t.dx, .y = t.yx * p.x + t.yy * p.y + t.dy };
    }

    /// First `inner`, then `outer`.
    fn compose(outer: Transform, inner: Transform) Transform {
        const origin = outer.apply(.{ .x = inner.dx, .y = inner.dy });
        return .{
            .xx = outer.xx * inner.xx + outer.xy * inner.yx,
            .xy = outer.xx * inner.xy + outer.xy * inner.yy,
            .yx = outer.yx * inner.xx + outer.yy * inner.yx,
            .yy = outer.yx * inner.xy + outer.yy * inner.yy,
            .dx = origin.x,
            .dy = origin.y,
        };
    }
};

pub fn draw(f: *const TrueType, glyph: u32, t: Transform, out: *Raster) Error!void {
    switch (f.outlines) {
        .cff => |*c| return c.draw(glyph, t, out),
        .glyf => |*g| return drawNested(g, glyph, t, out, 0),
    }
}

fn drawNested(f: *const Glyf, glyph: u32, t: Transform, out: *Raster, depth: u32) Error!void {
    if (5 < depth) return error.InvalidFont;
    const g = try glyphData(f, glyph);
    if (g.len == 0) return;
    const contours = try int(i16, g, 0);
    if (contours < 0) return drawCompound(f, g, t, out, depth);
    if (contours == 0) return;

    const count: usize = @intCast(contours);
    const points = @as(usize, try int(u16, g, 10 + 2 * (count - 1))) + 1;
    const flags_at = 10 + 2 * count + 2 + @as(usize, try int(u16, g, 10 + 2 * count));

    // The coordinates follow the flags, so find out how long those are.
    var pos = flags_at;
    var x_len: usize = 0;
    var i: usize = 0;
    while (i < points) {
        const flag = try int(u8, g, pos);
        pos += 1;
        var repeat: usize = 1;
        if (flag & 8 != 0) {
            repeat += try int(u8, g, pos);
            pos += 1;
        }
        repeat = @min(repeat, points - i);
        x_len += repeat * coordSize(flag, 2, 16);
        i += repeat;
    }

    var reader: PointReader = .{ .g = g, .flag_at = flags_at, .x_at = pos, .y_at = pos + x_len };
    var done: usize = 0;
    for (0..count) |c| {
        const end = @as(usize, try int(u16, g, 10 + 2 * c)) + 1;
        if (end < done or points < end) return error.InvalidFont;
        try drawContour(&reader, end - done, t, out);
        done = end;
    }
}

fn coordSize(flag: u8, short: u8, same: u8) usize {
    if (flag & short != 0) return 1;
    return if (flag & same != 0) 0 else 2;
}

const PointReader = struct {
    g: []const u8,
    flag_at: usize,
    x_at: usize,
    y_at: usize,
    flag: u8 = 0,
    repeat: u8 = 0,
    x: i32 = 0,
    y: i32 = 0,

    const OutlinePoint = struct { p: Raster.Point, on: bool };

    fn next(r: *PointReader) Error!OutlinePoint {
        if (0 < r.repeat) {
            r.repeat -= 1;
        } else {
            r.flag = try int(u8, r.g, r.flag_at);
            r.flag_at += 1;
            if (r.flag & 8 != 0) {
                r.repeat = try int(u8, r.g, r.flag_at);
                r.flag_at += 1;
            }
        }
        r.x += try r.delta(&r.x_at, 2, 16);
        r.y += try r.delta(&r.y_at, 4, 32);
        return .{ .p = .{ .x = @floatFromInt(r.x), .y = @floatFromInt(r.y) }, .on = r.flag & 1 != 0 };
    }

    fn delta(r: *PointReader, at: *usize, short: u8, same: u8) Error!i32 {
        const pos = at.*;
        at.* += coordSize(r.flag, short, same);
        if (r.flag & short != 0) {
            const v: i32 = try int(u8, r.g, pos);
            return if (r.flag & same != 0) v else -v;
        }
        return if (r.flag & same != 0) 0 else try int(i16, r.g, pos);
    }
};

fn middle(a: Raster.Point, b: Raster.Point) Raster.Point {
    return .{ .x = (a.x + b.x) / 2, .y = (a.y + b.y) / 2 };
}

fn drawContour(reader: *PointReader, count: usize, t: Transform, out: *Raster) Error!void {
    if (count == 0) return;
    const first = try reader.next();
    const first_p = t.apply(first.p);
    // A contour may start with a control point. It is then drawn last.
    var start: ?Raster.Point = if (first.on) first_p else null;
    var pen = first_p;
    var control: ?Raster.Point = null;
    for (1..count) |_| {
        const o = try reader.next();
        const p = t.apply(o.p);
        if (start == null) {
            start = if (o.on) p else middle(first_p, p);
            pen = start.?;
            if (!o.on) control = p;
            continue;
        }
        if (control) |c| {
            const to = if (o.on) p else middle(c, p);
            curve(pen, c, to, out);
            pen = to;
            control = if (o.on) null else p;
        } else if (o.on) {
            out.line(pen, p);
            pen = p;
        } else {
            control = p;
        }
    }
    const home = start orelse return;
    if (!first.on) {
        if (control) |c| {
            const to = middle(c, first_p);
            curve(pen, c, to, out);
            pen = to;
        }
        control = first_p;
    }
    if (control) |c| curve(pen, c, home, out) else out.line(pen, home);
}

fn curve(a: Raster.Point, c: Raster.Point, b: Raster.Point, out: *Raster) void {
    const bend = @abs(a.x - 2 * c.x + b.x) + @abs(a.y - 2 * c.y + b.y);
    const steps: usize = @intFromFloat(std.math.clamp(@ceil(@sqrt(bend * 2)), 1, 32));
    var pen = a;
    for (1..steps + 1) |i| {
        const s = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(steps));
        const r = 1 - s;
        const p: Raster.Point = .{
            .x = r * r * a.x + 2 * r * s * c.x + s * s * b.x,
            .y = r * r * a.y + 2 * r * s * c.y + s * s * b.y,
        };
        out.line(pen, p);
        pen = p;
    }
}

fn drawCompound(f: *const Glyf, g: []const u8, t: Transform, out: *Raster, depth: u32) Error!void {
    var pos: usize = 10;
    while (true) {
        const flags = try int(u16, g, pos);
        const glyph = try int(u16, g, pos + 2);
        pos += 4;
        var part: Transform = .{ .xx = 1, .yy = 1 };
        // Without bit 1 the arguments are points to line up, which is rare.
        const offsets = flags & 2 != 0;
        if (flags & 1 != 0) {
            if (offsets) {
                part.dx = @floatFromInt(try int(i16, g, pos));
                part.dy = @floatFromInt(try int(i16, g, pos + 2));
            }
            pos += 4;
        } else {
            if (offsets) {
                part.dx = @floatFromInt(try int(i8, g, pos));
                part.dy = @floatFromInt(try int(i8, g, pos + 1));
            }
            pos += 2;
        }
        if (flags & 8 != 0) {
            part.xx = try fixed(g, pos);
            part.yy = part.xx;
            pos += 2;
        } else if (flags & 0x40 != 0) {
            part.xx = try fixed(g, pos);
            part.yy = try fixed(g, pos + 2);
            pos += 4;
        } else if (flags & 0x80 != 0) {
            part.xx = try fixed(g, pos);
            part.yx = try fixed(g, pos + 2);
            part.xy = try fixed(g, pos + 4);
            part.yy = try fixed(g, pos + 6);
            pos += 8;
        }
        try drawNested(f, glyph, t.compose(part), out, depth + 1);
        if (flags & 0x20 == 0) return;
    }
}

fn fixed(g: []const u8, pos: usize) Error!f32 {
    return @as(f32, @floatFromInt(try int(i16, g, pos))) / 16384;
}

test "kerning in old fonts" {
    // One list with two pairs, in the two ways to write it.
    const pairs = [_]u8{ 0, 2, 0, 0, 0, 0, 0, 0 } ++ [_]u8{ 0, 5, 0, 7, 0xff, 0xf6 } ++ [_]u8{ 0, 5, 0, 9, 0, 3 };
    const usual = [_]u8{ 0, 0, 0, 1 } ++ [_]u8{ 0, 0, 0, 6 + pairs.len, 0, 1 } ++ pairs;
    const apple = [_]u8{ 0, 1, 0, 0, 0, 0, 0, 1 } ++ [_]u8{ 0, 0, 0, 8 + pairs.len, 0, 0, 0, 0 } ++ pairs;
    var font: TrueType = undefined;
    for ([_][]const u8{ &usual, &apple }) |bytes| {
        font.kern = bytes;
        try std.testing.expectEqual(-10, font.oldKerning(5, 7));
        try std.testing.expectEqual(3, font.oldKerning(5, 9));
        try std.testing.expectEqual(0, font.oldKerning(7, 5));
        // Cut off anywhere.
        for (0..bytes.len) |n| {
            font.kern = bytes[0..n];
            _ = font.oldKerning(5, 9);
        }
    }
    // Vertical.
    var other = usual;
    other[9] = 0;
    font.kern = &other;
    try std.testing.expectEqual(0, font.oldKerning(5, 7));
}

test "junk is rejected" {
    try std.testing.expectError(error.InvalidFont, init("", 0));
    try std.testing.expectError(error.InvalidFont, init("ttcf", 0));
    try std.testing.expectError(error.InvalidFont, init(&@as([64]u8, @splat(0xff)), 0));
}
