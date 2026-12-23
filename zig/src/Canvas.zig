// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Draws into a Surface: the equivalent of fltk/draw.h, but with its state in
//! an object instead of globals.

const std = @import("std");
const Surface = @import("Surface.zig");
const Raster = @import("Raster.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Color = @import("color.zig").Color;
const Flags = @import("flags.zig").Flags;
const text_fonts = @import("fonts.zig");
const Style = @import("Style.zig");
const Canvas = @This();

pub const Error = error{OutOfMemory};
pub const Point = Raster.Point;

gpa: std.mem.Allocator,
surface: *Surface,
fonts: *text_fonts.Fonts,
/// In surface coordinates.
clip: Rectangle,
clips: std.ArrayList(Rectangle) = .empty,
matrix: Matrix = .{},
matrices: std.ArrayList(Matrix) = .empty,

color: Color = .black,
/// What boxes are filled with.
background: Color = .white,
/// Tells boxes, glyphs and labels how to draw themselves.
flags: Flags = .{},
font: text_fonts.Font = .helvetica,
size: f32 = 12,
/// Zero gives lines that are one pixel wide and not antialiased.
line_width: f32 = 0,
/// Leaves out the line below the shortcut letter in labels.
hide_shortcuts: bool = false,

/// Already transformed.
points: std.ArrayList(Point) = .empty,
/// Where in `points` each finished part of the path ends.
ends: std.ArrayList(usize) = .empty,
raster: Raster = .{},
coverage: std.ArrayList(u8) = .empty,

pub const Matrix = struct {
    a: f32 = 1,
    b: f32 = 0,
    c: f32 = 0,
    d: f32 = 1,
    x: f32 = 0,
    y: f32 = 0,

    pub fn apply(m: Matrix, x: f32, y: f32) Point {
        return .{ .x = m.a * x + m.c * y + m.x, .y = m.b * x + m.d * y + m.y };
    }

    /// As `inner` within `outer`.
    pub fn concat(outer: Matrix, inner: Matrix) Matrix {
        const origin = outer.apply(inner.x, inner.y);
        return .{
            .a = outer.a * inner.a + outer.c * inner.b,
            .b = outer.b * inner.a + outer.d * inner.b,
            .c = outer.a * inner.c + outer.c * inner.d,
            .d = outer.b * inner.c + outer.d * inner.d,
            .x = origin.x,
            .y = origin.y,
        };
    }
};

pub fn init(gpa: std.mem.Allocator, surface: *Surface, font_store: *text_fonts.Fonts) Canvas {
    return .{ .gpa = gpa, .surface = surface, .fonts = font_store, .clip = surface.bounds() };
}

pub fn deinit(c: *Canvas) void {
    c.clips.deinit(c.gpa);
    c.matrices.deinit(c.gpa);
    c.points.deinit(c.gpa);
    c.ends.deinit(c.gpa);
    c.raster.deinit(c.gpa);
    c.coverage.deinit(c.gpa);
    c.* = undefined;
}

// Transformation

pub fn pushMatrix(c: *Canvas) Error!void {
    try c.matrices.append(c.gpa, c.matrix);
}
pub fn popMatrix(c: *Canvas) void {
    c.matrix = c.matrices.pop().?;
}
pub fn translate(c: *Canvas, x: i32, y: i32) void {
    c.matrix = c.matrix.concat(.{ .x = @floatFromInt(x), .y = @floatFromInt(y) });
}
pub fn scale(c: *Canvas, x: f32, y: f32) void {
    c.matrix = c.matrix.concat(.{ .a = x, .d = y });
}
/// Counterclockwise, in degrees.
pub fn rotate(c: *Canvas, degrees: f32) void {
    const angle = std.math.degreesToRadians(degrees);
    c.matrix = c.matrix.concat(.{ .a = @cos(angle), .b = -@sin(angle), .c = @sin(angle), .d = @cos(angle) });
}

/// From local to surface coordinates.
pub fn transform(c: *const Canvas, r: Rectangle) Rectangle {
    const p = c.matrix.apply(@floatFromInt(r.x), @floatFromInt(r.y));
    const q = c.matrix.apply(@floatFromInt(r.right()), @floatFromInt(r.bottom()));
    const x = round(@min(p.x, q.x));
    const y = round(@min(p.y, q.y));
    return .init(x, y, round(@max(p.x, q.x)) - x, round(@max(p.y, q.y)) - y);
}

fn round(v: f32) i32 {
    return @intFromFloat(std.math.clamp(@floor(v + 0.5), -1e6, 1e6));
}

// Clipping

pub fn pushClip(c: *Canvas, r: Rectangle) Error!void {
    try c.clips.append(c.gpa, c.clip);
    c.clip = c.clip.intersect(if (r.isEmpty()) .{} else c.transform(r));
}
pub fn popClip(c: *Canvas) void {
    c.clip = c.clips.pop().?;
}
pub fn isVisible(c: *const Canvas, r: Rectangle) bool {
    return !c.clip.intersect(c.transform(r)).isEmpty();
}

// Style

/// Sets the colors and the font. With flags.output they are those of the
/// label, otherwise those of the text.
pub fn setStyle(c: *Canvas, style: *const Style, flags: Flags) void {
    c.flags = flags;
    var bg = if (flags.output) style.get(.button_color) else style.get(.color);
    var fg = if (flags.output) style.get(.label_color) else style.get(.text_color);
    if (flags.highlight and style.get(.highlight_color) != .none) {
        bg = style.get(.highlight_color);
        fg = style.get(.highlight_text_color).contrast(bg);
    }
    if (flags.inactive_r) fg = fg.lerp(bg, 0.5);
    c.color = fg;
    c.background = bg;
    c.font = if (flags.output) style.get(.label_font) else style.get(.text_font);
    c.size = if (flags.output) style.get(.label_size) else style.get(.text_size);
}

// Rectangles and lines

pub fn fillRect(c: *Canvas, r: Rectangle) void {
    if (!r.isEmpty()) c.fillDevice(c.transform(r));
}

fn fillDevice(c: *Canvas, r: Rectangle) void {
    const v = r.intersect(c.clip);
    if (v.isEmpty()) return;
    const pixel = c.color.pixel();
    var y = v.y;
    while (y < v.bottom()) : (y += 1) @memset(c.surface.row(v.x, y, v.w), pixel);
    c.touch(v);
}

fn touch(c: *Canvas, r: Rectangle) void {
    c.surface.dirty = c.surface.dirty.merge(r);
}

/// The outermost pixels of the rectangle.
pub fn strokeRect(c: *Canvas, r: Rectangle) void {
    if (r.isEmpty()) return;
    const x = r.right() - 1;
    const y = r.bottom() - 1;
    c.drawLine(r.x, r.y, x, r.y);
    c.drawLine(r.x, y, x, y);
    c.drawLine(r.x, r.y, r.x, y);
    c.drawLine(x, r.y, x, y);
}

/// One pixel wide, both ends included.
pub fn drawLine(c: *Canvas, x0: i32, y0: i32, x1: i32, y1: i32) void {
    const p = c.matrix.apply(@floatFromInt(x0), @floatFromInt(y0));
    const q = c.matrix.apply(@floatFromInt(x1), @floatFromInt(y1));
    c.thinLine(round(p.x), round(p.y), round(q.x), round(q.y));
}

fn thinLine(c: *Canvas, x0: i32, y0: i32, x1: i32, y1: i32) void {
    if (x0 == x1 or y0 == y1) {
        const x = @min(x0, x1);
        const y = @min(y0, y1);
        return c.fillDevice(.init(x, y, @max(x0, x1) - x + 1, @max(y0, y1) - y + 1));
    }
    const dx: i32 = @intCast(@abs(x1 - x0));
    const dy: i32 = -@as(i32, @intCast(@abs(y1 - y0)));
    const sx: i32 = if (x0 < x1) 1 else -1;
    const sy: i32 = if (y0 < y1) 1 else -1;
    var err = dx + dy;
    var x = x0;
    var y = y0;
    while (true) {
        c.fillDevice(.init(x, y, 1, 1));
        if (x == x1 and y == y1) return;
        const e2 = 2 * err;
        if (e2 >= dy) {
            err += dy;
            x += sx;
        }
        if (e2 <= dx) {
            err += dx;
            y += sy;
        }
    }
}

/// Dots that invert what is below them.
pub fn focusRect(c: *Canvas, r: Rectangle) void {
    const d = c.transform(r);
    if (d.isEmpty()) return;
    const v = d.intersect(c.clip);
    var y = v.y;
    while (y < v.bottom()) : (y += 1) {
        const edge = y == d.y or y == d.bottom() - 1;
        for (c.surface.row(v.x, y, v.w), 0..) |*p, i| {
            const x = v.x + @as(i32, @intCast(i));
            if (!edge and x != d.x and x != d.right() - 1) continue;
            if ((x - d.x + y - d.y) & 1 == 0) p.* ^= 0xffffff;
        }
    }
    c.touch(v);
}

// Paths. Filling or stroking the path also clears it.

pub fn addVertex(c: *Canvas, x: f32, y: f32) Error!void {
    try c.points.append(c.gpa, c.matrix.apply(x, y));
}

/// Joins the end of this part to its start; the next vertex begins another.
pub fn closePath(c: *Canvas) Error!void {
    const start = if (c.ends.items.len > 0) c.ends.items[c.ends.items.len - 1] else 0;
    if (c.points.items.len == start) return;
    try c.points.append(c.gpa, c.points.items[start]);
    try c.ends.append(c.gpa, c.points.items.len);
}

/// Part of the ellipse that fits the box. Degrees, counterclockwise from
/// three o'clock.
pub fn addArc(c: *Canvas, x: f32, y: f32, w: f32, h: f32, start: f32, end: f32) Error!void {
    const m = c.matrix;
    const radius = 0.5 * @sqrt(@abs(m.a * m.d - m.b * m.c) * @abs(w * h));
    const step = std.math.acos(@max(0.5, 1 - 0.125 / @max(radius, 0.125)));
    const from = std.math.degreesToRadians(start);
    const sweep = std.math.degreesToRadians(end) - from;
    const n: usize = @intFromFloat(@max(1, @ceil(@abs(sweep) / step)));
    for (0..n + 1) |i| {
        const angle = from + sweep * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
        try c.addVertex(x + w / 2 * (1 + @cos(angle)), y + h / 2 * (1 - @sin(angle)));
    }
}

fn clearPath(c: *Canvas) void {
    c.points.clearRetainingCapacity();
    c.ends.clearRetainingCapacity();
}

fn parts(c: *Canvas) Error![]const usize {
    const n = c.ends.items.len;
    const done = if (n > 0) c.ends.items[n - 1] else 0;
    if (done != c.points.items.len) try c.ends.append(c.gpa, c.points.items.len);
    return c.ends.items;
}

pub fn fillPath(c: *Canvas) Error!void {
    defer c.clearPath();
    try c.fillParts();
}

/// Fills with the current color, and outlines with another.
pub fn fillStrokePath(c: *Canvas, outline: Color) Error!void {
    defer c.clearPath();
    try c.fillParts();
    const saved = c.color;
    defer c.color = saved;
    c.color = outline;
    try c.strokeParts(true);
}

pub fn strokePath(c: *Canvas) Error!void {
    defer c.clearPath();
    try c.strokeParts(false);
}

fn fillParts(c: *Canvas) Error!void {
    const ends = try c.parts();
    const area = c.boundsOf(c.points.items);
    if (area.isEmpty()) return;
    try c.raster.reset(c.gpa, @intCast(area.w), @intCast(area.h));
    var start: usize = 0;
    for (ends) |end| {
        c.rasterize(area, c.points.items[start..end]);
        start = end;
    }
    try c.composite(area);
}

/// The visible pixels that the shape may touch.
fn boundsOf(c: *const Canvas, points: []const Point) Rectangle {
    if (points.len == 0) return .{};
    var lo = points[0];
    var hi = lo;
    for (points[1..]) |p| {
        lo = .{ .x = @min(lo.x, p.x), .y = @min(lo.y, p.y) };
        hi = .{ .x = @max(hi.x, p.x), .y = @max(hi.y, p.y) };
    }
    const x = round(lo.x - 0.5);
    const y = round(lo.y - 0.5);
    return c.clip.intersect(.init(x, y, round(hi.x + 1) - x, round(hi.y + 1) - y));
}

fn rasterize(c: *Canvas, area: Rectangle, points: []const Point) void {
    const dx: f32 = @floatFromInt(area.x);
    const dy: f32 = @floatFromInt(area.y);
    for (points, 0..) |p, i| {
        const q = points[(i + 1) % points.len];
        c.raster.line(.{ .x = p.x - dx, .y = p.y - dy }, .{ .x = q.x - dx, .y = q.y - dy });
    }
}

fn composite(c: *Canvas, area: Rectangle) Error!void {
    try c.coverage.resize(c.gpa, @intCast(area.w));
    const pixel = c.color.pixel();
    for (0..@intCast(area.h)) |y| {
        c.raster.coverage(y, c.coverage.items);
        for (c.surface.row(area.x, area.y + @as(i32, @intCast(y)), area.w), c.coverage.items) |*p, a|
            if (a != 0) Surface.blend(p, pixel, a);
    }
    c.touch(area);
}

fn strokeParts(c: *Canvas, close: bool) Error!void {
    var start: usize = 0;
    for (try c.parts()) |end| {
        const points = c.points.items[start..end];
        start = end;
        for (points, 0..) |p, i| {
            if (i + 1 == points.len and !close) break;
            const q = points[(i + 1) % points.len];
            if (c.line_width == 0) {
                c.thinLine(round(p.x), round(p.y), round(q.x), round(q.y));
            } else {
                try c.thickLine(p, q);
            }
        }
    }
}

fn thickLine(c: *Canvas, p: Point, q: Point) Error!void {
    const length = std.math.hypot(q.x - p.x, q.y - p.y);
    if (length == 0) return;
    const x = (q.x - p.x) / length * c.line_width / 2;
    const y = (q.y - p.y) / length * c.line_width / 2;
    const corners = [_]Point{
        .{ .x = p.x - y, .y = p.y + x }, .{ .x = q.x - y, .y = q.y + x },
        .{ .x = q.x + y, .y = q.y - x }, .{ .x = p.x + y, .y = p.y - x },
    };
    const area = c.boundsOf(&corners);
    if (area.isEmpty()) return;
    try c.raster.reset(c.gpa, @intCast(area.w), @intCast(area.h));
    c.rasterize(area, &corners);
    try c.composite(area);
}

// Text

pub fn textWidth(c: *Canvas, text: []const u8) Error!f32 {
    return c.fonts.width(c.font, c.size, text);
}

/// The left end of the baseline goes at x,y. The matrix only moves text.
pub fn drawText(c: *Canvas, text: []const u8, x: f32, y: f32) Error!void {
    const origin = c.matrix.apply(x, y);
    var pen = origin.x;
    const baseline = round(origin.y);
    const pixel = c.color.pixel();
    var it: text_fonts.Codepoints = .{ .bytes = text };
    while (it.next()) |codepoint| {
        if (codepoint < ' ') continue;
        const quarters = round(pen * 4);
        const glyph = try c.fonts.glyphBitmap(c.font, c.size, codepoint, @intCast(quarters & 3));
        pen += try c.fonts.advance(c.font, c.size, codepoint);
        const all: Rectangle = .init(
            (quarters >> 2) + glyph.left,
            baseline + glyph.top,
            @intCast(glyph.width),
            @intCast(glyph.height),
        );
        const v = all.intersect(c.clip);
        if (v.isEmpty()) continue;
        var row = v.y;
        while (row < v.bottom()) : (row += 1) {
            const from = @as(usize, @intCast(row - all.y)) * glyph.width + @as(usize, @intCast(v.x - all.x));
            for (c.surface.row(v.x, row, v.w), glyph.coverage[from..][0..@intCast(v.w)]) |*p, a|
                if (a != 0) Surface.blend(p, pixel, a);
        }
        c.touch(v);
    }
}

// Images

/// Copies all of the other one. Not scaled.
pub fn drawSurface(c: *Canvas, other: *const Surface, x: i32, y: i32) void {
    const at = c.transform(.init(x, y, 1, 1));
    const all: Rectangle = .init(at.x, at.y, @intCast(other.width), @intCast(other.height));
    const v = all.intersect(c.clip);
    if (v.isEmpty()) return;
    var row = v.y;
    while (row < v.bottom()) : (row += 1) {
        const from = @as(usize, @intCast(row - all.y)) * other.width + @as(usize, @intCast(v.x - all.x));
        @memcpy(c.surface.row(v.x, row, v.w), other.pixels[from..][0..@intCast(v.w)]);
    }
    c.touch(v);
}

/// Four bytes per pixel, alpha not premultiplied. Not scaled.
pub fn drawImage(c: *Canvas, rgba: []const u8, width: u32, x: i32, y: i32) void {
    if (width == 0) return;
    const at = c.transform(.init(x, y, 1, 1));
    const all: Rectangle = .init(at.x, at.y, @intCast(width), @intCast(rgba.len / 4 / width));
    const v = all.intersect(c.clip);
    if (v.isEmpty()) return;
    var row = v.y;
    while (row < v.bottom()) : (row += 1) {
        const from = @as(usize, @intCast(row - all.y)) * width + @as(usize, @intCast(v.x - all.x));
        for (c.surface.row(v.x, row, v.w), 0..) |*p, i| {
            const s = rgba[4 * (from + i) ..][0..4];
            Surface.blend(p, @as(u32, s[0]) << 16 | @as(u32, s[1]) << 8 | s[2], s[3]);
        }
    }
    c.touch(v);
}
