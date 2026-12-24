// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Draws the outlines of fonts that come from PostScript, which are most .otf files and many
//! for Chinese, Japanese and Korean. Every access is bounds checked. No hinting, and
//! none of the arithmetic that hardly any font uses.

const std = @import("std");
const Raster = @import("Raster.zig");
const TrueType = @import("TrueType.zig");
const Cff = @This();

const Error = TrueType.Error;
const Point = Raster.Point;
const int = TrueType.int;
const slice = TrueType.slice;

glyphs: Index,
global: Index,
/// Of the whole font, if it is not divided into parts.
local: Index = .{},
parts: ?Parts = null,

/// Large fonts have several sets of subroutines, and a table that tells which glyph uses which.
const Parts = struct { data: []const u8, fonts: Index, select: []const u8 };

/// A list of byte strings.
const Index = struct {
    count: usize = 0,
    offset_size: usize = 1,
    offsets: []const u8 = &.{},
    data: []const u8 = &.{},
    /// How long all of it is.
    len: usize = 2,

    fn init(data: []const u8, start: usize) Error!Index {
        const count = try int(u16, data, start);
        if (count == 0) return .{};
        const size = try int(u8, data, start + 2);
        if (size < 1 or 4 < size) return error.InvalidFont;
        var i: Index = .{ .count = count, .offset_size = size };
        i.offsets = try slice(data, start + 3, (i.count + 1) * size);
        const at = start + 3 + i.offsets.len;
        const end = try i.offset(count);
        i.data = try slice(data, at, end);
        i.len = at + end - start;
        return i;
    }

    /// They begin at one.
    fn offset(i: Index, n: usize) Error!usize {
        var v: usize = 0;
        for (try slice(i.offsets, n * i.offset_size, i.offset_size)) |b| v = v << 8 | b;
        return if (v == 0) error.InvalidFont else v - 1;
    }

    fn get(i: Index, n: usize) Error![]const u8 {
        if (i.count <= n) return error.InvalidFont;
        const start = try i.offset(n);
        const end = try i.offset(n + 1);
        if (end < start) return error.InvalidFont;
        return slice(i.data, start, end - start);
    }

    /// The numbers of subroutines are moved, to make small ones out of most.
    fn subroutine(i: Index, number: f32) Error![]const u8 {
        const bias: f32 = if (i.count < 1240) 107 else if (i.count < 33900) 1131 else 32768;
        const n = number + bias;
        if (!(0 <= n and n < 65536)) return error.InvalidFont;
        return i.get(@intFromFloat(n));
    }
};

const Operator = enum(u16) {
    glyphs = 17,
    private = 18,
    local = 19,
    charstring_type = 0xc06,
    fonts = 0xc24,
    select = 0xc25,
    _,
};

/// The last two numbers before an operator in a dictionary. Null if it is not there.
fn operands(dict: []const u8, wanted: Operator) Error!?[2]usize {
    var numbers: [2]i64 = @splat(0);
    var i: usize = 0;
    while (i < dict.len) {
        const b = dict[i];
        i += 1;
        const v: i64 = switch (b) {
            0...21 => {
                var operator: u16 = b;
                if (b == 12) {
                    operator = 0xc00 | @as(u16, try int(u8, dict, i));
                    i += 1;
                }
                if (operator == @backingInt(wanted)) {
                    var out: [2]usize = undefined;
                    for (&out, numbers) |*o, n| o.* = std.math.cast(usize, n) orelse return error.InvalidFont;
                    return out;
                }
                numbers = @splat(0);
                continue;
            },
            28 => two: {
                i += 2;
                break :two try int(i16, dict, i - 2);
            },
            29 => four: {
                i += 4;
                break :four try int(i32, dict, i - 4);
            },
            30 => {
                // With a point, in halves of bytes up to an f. Nothing here needs it.
                while (true) {
                    const digits = try int(u8, dict, i);
                    i += 1;
                    if (digits & 15 == 15 or digits >> 4 == 15) break;
                }
                continue;
            },
            32...246 => @as(i64, b) - 139,
            247...254 => pair: {
                const low = try int(u8, dict, i);
                i += 1;
                break :pair if (b < 251) (@as(i64, b) - 247) * 256 + low + 108 else -(@as(i64, b) - 251) * 256 - low - 108;
            },
            else => return error.InvalidFont,
        };
        numbers = .{ numbers[1], v };
    }
    return null;
}

/// The subroutines that belong to this dictionary.
fn localOf(data: []const u8, dict: []const u8) Error!Index {
    const size, const start = try operands(dict, .private) orelse return .{};
    const private = try slice(data, start, size);
    const at = (try operands(private, .local) orelse return .{})[1];
    return .init(data, start + at);
}

/// The data is that of the "CFF " table, and must outlive this.
pub fn init(data: []const u8) Error!Cff {
    if (try int(u8, data, 0) != 1) return error.InvalidFont;
    const names: Index = try .init(data, try int(u8, data, 2));
    var at = @as(usize, try int(u8, data, 2)) + names.len;
    const dicts: Index = try .init(data, at);
    at += dicts.len;
    const strings: Index = try .init(data, at);
    at += strings.len;
    const top = try dicts.get(0);
    if (try operands(top, .charstring_type)) |v| if (v[1] != 2) return error.InvalidFont;
    const glyphs = try operands(top, .glyphs) orelse return error.InvalidFont;
    var c: Cff = .{ .glyphs = try .init(data, glyphs[1]), .global = try .init(data, at) };
    if (try operands(top, .fonts)) |fonts| {
        const select = (try operands(top, .select) orelse return error.InvalidFont)[1];
        c.parts = .{ .data = data, .fonts = try .init(data, fonts[1]), .select = try slice(data, select, data.len -| select) };
    } else c.local = try localOf(data, top);
    return c;
}

fn localFor(c: *const Cff, glyph: u32) Error!Index {
    const p = c.parts orelse return c.local;
    const part: usize = switch (try int(u8, p.select, 0)) {
        0 => try int(u8, p.select, 1 + @as(usize, glyph)),
        3 => find: {
            var low: usize = 0;
            var high: usize = try int(u16, p.select, 1);
            // The last one that begins at the glyph or before.
            while (1 < high - low) {
                const middle = (low + high) / 2;
                if (try int(u16, p.select, 3 + 3 * middle) <= glyph) low = middle else high = middle;
            }
            break :find try int(u8, p.select, 5 + 3 * low);
        },
        else => return error.InvalidFont,
    };
    return localOf(p.data, try p.fonts.get(part));
}

/// Around all points, also those that only bend the curves. Null for blank glyphs.
pub fn bounds(c: *const Cff, glyph: u32) Error!?TrueType.Box {
    var m: Measure = .{};
    try c.run(glyph, &m);
    return m.box;
}

pub fn draw(c: *const Cff, glyph: u32, t: TrueType.Transform, out: *Raster) Error!void {
    var d: Draw = .{ .t = t, .out = out };
    return c.run(glyph, &d);
}

const Measure = struct {
    box: ?TrueType.Box = null,

    fn add(m: *Measure, p: Point) void {
        const b = m.box orelse TrueType.Box{ .x0 = p.x, .y0 = p.y, .x1 = p.x, .y1 = p.y };
        m.box = .{ .x0 = @min(b.x0, p.x), .y0 = @min(b.y0, p.y), .x1 = @max(b.x1, p.x), .y1 = @max(b.y1, p.y) };
    }
    fn line(m: *Measure, a: Point, b: Point) void {
        m.add(a);
        m.add(b);
    }
    fn curve(m: *Measure, points: [4]Point) void {
        for (points) |p| m.add(p);
    }
};

const Draw = struct {
    t: TrueType.Transform,
    out: *Raster,

    fn line(d: *Draw, a: Point, b: Point) void {
        d.out.line(d.t.apply(a), d.t.apply(b));
    }
    fn curve(d: *Draw, points: [4]Point) void {
        const a = d.t.apply(points[0]);
        const b = d.t.apply(points[1]);
        const c = d.t.apply(points[2]);
        const e = d.t.apply(points[3]);
        const bend = @max(
            @abs(a.x - 2 * b.x + c.x) + @abs(a.y - 2 * b.y + c.y),
            @abs(b.x - 2 * c.x + e.x) + @abs(b.y - 2 * c.y + e.y),
        );
        const steps: usize = @intFromFloat(std.math.clamp(@ceil(@sqrt(bend * 6)), 1, 48));
        var pen = a;
        for (1..steps + 1) |i| {
            const s = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(steps));
            const r = 1 - s;
            const f = [4]f32{ r * r * r, 3 * r * r * s, 3 * r * s * s, s * s * s };
            const p: Point = .{
                .x = f[0] * a.x + f[1] * b.x + f[2] * c.x + f[3] * e.x,
                .y = f[0] * a.y + f[1] * b.y + f[2] * c.y + f[3] * e.y,
            };
            d.out.line(pen, p);
            pen = p;
        }
    }
};

fn run(c: *const Cff, glyph: u32, sink: anytype) Error!void {
    var m: Machine(@TypeOf(sink)) = .{ .sink = sink, .global = c.global, .local = try c.localFor(glyph) };
    _ = try m.run(try c.glyphs.get(glyph), 0);
    m.close();
}

/// Each glyph is a small program that puts numbers on a stack and then moves the pen by them.
fn Machine(Sink: type) type {
    return struct {
        sink: Sink,
        global: Index,
        local: Index,
        stack: [48]f32 = undefined,
        len: usize = 0,
        stems: usize = 0,
        pen: Point = .{ .x = 0, .y = 0 },
        start: Point = .{ .x = 0, .y = 0 },
        /// Broken ones could call each other for years.
        left: u32 = 200_000,

        const Self = @This();

        fn push(m: *Self, v: f32) Error!void {
            if (m.len == m.stack.len) return error.InvalidFont;
            m.stack[m.len] = v;
            m.len += 1;
        }

        fn pop(m: *Self) Error!f32 {
            if (m.len == 0) return error.InvalidFont;
            m.len -= 1;
            return m.stack[m.len];
        }

        fn close(m: *Self) void {
            if (m.pen.x != m.start.x or m.pen.y != m.start.y) m.sink.line(m.pen, m.start);
        }

        /// The first number may be the width, which is known already.
        fn move(m: *Self, count: usize, x: usize, y: usize) Error!void {
            if (m.len < count) return error.InvalidFont;
            const v = m.stack[m.len - count ..];
            m.close();
            if (x < count) m.pen.x += v[x];
            if (y < count) m.pen.y += v[y];
            m.start = m.pen;
        }

        fn line(m: *Self, dx: f32, dy: f32) void {
            const to: Point = .{ .x = m.pen.x + dx, .y = m.pen.y + dy };
            m.sink.line(m.pen, to);
            m.pen = to;
        }

        fn curve(m: *Self, d: [6]f32) void {
            const a: Point = .{ .x = m.pen.x + d[0], .y = m.pen.y + d[1] };
            const b: Point = .{ .x = a.x + d[2], .y = a.y + d[3] };
            const to: Point = .{ .x = b.x + d[4], .y = b.y + d[5] };
            m.sink.curve(.{ m.pen, a, b, to });
            m.pen = to;
        }

        /// Curves that begin along one axis and end along the other, in turns.
        fn turns(m: *Self, starts_flat: bool) Error!void {
            const v = m.stack[0..m.len];
            if (v.len < 4) return error.InvalidFont;
            var flat = starts_flat;
            var i: usize = 0;
            while (i + 4 <= v.len) : (i += 4) {
                // The last one may end in any direction.
                const extra = if (v.len - i == 5) v[i + 4] else 0;
                m.curve(if (flat) .{ v[i], 0, v[i + 1], v[i + 2], extra, v[i + 3] } else .{ 0, v[i], v[i + 1], v[i + 2], v[i + 3], extra });
                flat = !flat;
            }
        }

        /// True if the glyph is complete.
        fn run(m: *Self, code: []const u8, depth: u32) Error!bool {
            if (10 < depth) return error.InvalidFont;
            var i: usize = 0;
            while (i < code.len) {
                if (m.left == 0) return error.InvalidFont;
                m.left -= 1;
                const b = code[i];
                i += 1;
                switch (b) {
                    28 => {
                        try m.push(@floatFromInt(try int(i16, code, i)));
                        i += 2;
                        continue;
                    },
                    32...246 => {
                        try m.push(@floatFromInt(@as(i32, b) - 139));
                        continue;
                    },
                    247...254 => {
                        const low: i32 = try int(u8, code, i);
                        i += 1;
                        try m.push(@floatFromInt(if (b < 251) (@as(i32, b) - 247) * 256 + low + 108 else -(@as(i32, b) - 251) * 256 - low - 108));
                        continue;
                    },
                    255 => {
                        try m.push(@as(f32, @floatFromInt(try int(i32, code, i))) / 65536);
                        i += 4;
                        continue;
                    },
                    // These leave the other numbers for what comes next.
                    10 => {
                        if (try m.run(try m.local.subroutine(try m.pop()), depth + 1)) return true;
                        continue;
                    },
                    29 => {
                        if (try m.run(try m.global.subroutine(try m.pop()), depth + 1)) return true;
                        continue;
                    },
                    11 => return false,
                    14 => return true,
                    else => {},
                }
                const v = m.stack[0..m.len];
                switch (b) {
                    // Hints: only how many there are matters, for the size of the masks.
                    1, 3, 18, 23 => m.stems += v.len / 2,
                    19, 20 => {
                        m.stems += v.len / 2;
                        i += (m.stems + 7) / 8;
                    },
                    21 => try m.move(2, 0, 1),
                    22 => try m.move(1, 0, 1),
                    4 => try m.move(1, 1, 0),
                    5 => {
                        var n: usize = 0;
                        while (n + 2 <= v.len) : (n += 2) m.line(v[n], v[n + 1]);
                    },
                    6, 7 => for (v, 0..) |d, n| if ((n % 2 == 0) == (b == 6)) m.line(d, 0) else m.line(0, d),
                    8, 24, 25 => {
                        var n: usize = 0;
                        // Lines first, and one curve at the end.
                        if (b == 25) while (n + 8 <= v.len) : (n += 2) m.line(v[n], v[n + 1]);
                        while (n + 6 <= v.len) : (n += 6) m.curve(v[n..][0..6].*);
                        if (b == 24 and n + 2 <= v.len) m.line(v[n], v[n + 1]);
                    },
                    26, 27 => {
                        var n = v.len % 4;
                        var side: f32 = if (0 < n) v[0] else 0;
                        while (n + 4 <= v.len) : (n += 4) {
                            m.curve(if (b == 26) .{ side, v[n], v[n + 1], v[n + 2], 0, v[n + 3] } else .{ v[n], side, v[n + 1], v[n + 2], v[n + 3], 0 });
                            side = 0;
                        }
                    },
                    30 => try m.turns(false),
                    31 => try m.turns(true),
                    12 => {
                        try m.flex(try int(u8, code, i));
                        i += 1;
                    },
                    else => return error.InvalidFont,
                }
                m.len = 0;
            }
            return false;
        }

        /// Two curves that are almost a line.
        fn flex(m: *Self, kind: u8) Error!void {
            const v = m.stack[0..m.len];
            const needs: usize = switch (kind) {
                34 => 7,
                35 => 12,
                36 => 9,
                37 => 11,
                else => return error.InvalidFont,
            };
            if (v.len < needs) return error.InvalidFont;
            switch (kind) {
                34 => {
                    m.curve(.{ v[0], 0, v[1], v[2], v[3], 0 });
                    m.curve(.{ v[4], 0, v[5], -v[2], v[6], 0 });
                },
                35 => {
                    m.curve(v[0..6].*);
                    m.curve(v[6..12].*);
                },
                36 => {
                    m.curve(.{ v[0], v[1], v[2], v[3], v[4], 0 });
                    m.curve(.{ v[5], 0, v[6], v[7], v[8], -(v[1] + v[3] + v[7]) });
                },
                else => {
                    const dx = v[0] + v[2] + v[4] + v[6] + v[8];
                    const dy = v[1] + v[3] + v[5] + v[7] + v[9];
                    m.curve(v[0..6].*);
                    // It ends at the height, or else at the side, where it began.
                    m.curve(if (@abs(dy) < @abs(dx)) .{ v[6], v[7], v[8], v[9], v[10], -dy } else .{ v[6], v[7], v[8], v[9], -dx, v[10] });
                },
            }
        }
    };
}
