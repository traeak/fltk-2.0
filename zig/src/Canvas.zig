// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Draws into a Surface: the equivalent of fltk/draw.h, but with its state in
//! an object instead of globals.
//!
//! Coordinates are in units, which are pixels only if the surface has a scale of 1.
//! Rectangles that touch each other also do so on the surface, whatever its scale
//! is; for that some lines may be a pixel wider than others.

const std = @import("std");
const bidi = @import("bidi.zig");
const shape = @import("shape.zig");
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
/// Pixels per unit, from the surface. Also part of the matrix.
density: f32 = 1,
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
/// Zero gives lines that are one unit wide, and not antialiased at a scale of 1.
line_width: f32 = 0,
/// Leaves out the line below the shortcut letter in labels.
hide_shortcuts: bool = false,

/// Of the window that is drawn, see drawAgain().
later: ?*std.ArrayList(Later) = null,

/// Already transformed.
points: std.ArrayList(Point) = .empty,
/// Where in `points` each finished part of the path ends.
ends: std.ArrayList(usize) = .empty,
raster: Raster = .{},
coverage: std.ArrayList(u8) = .empty,

/// A part of a window, in units, and when it has to be drawn again.
pub const Later = struct { area: Rectangle, at: i96 };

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
    return .{
        .gpa = gpa,
        .surface = surface,
        .fonts = font_store,
        .density = surface.scale,
        .clip = surface.bounds(),
        .matrix = .{ .a = surface.scale, .d = surface.scale },
    };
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
    const x = c.snap(@min(p.x, q.x));
    const y = c.snap(@min(p.y, q.y));
    return .init(x, y, c.snap(@max(p.x, q.x)) - x, c.snap(@max(p.y, q.y)) - y);
}

/// The matrix is a sum that is not exact, so what is in the middle between two pixels
/// needs a push to always go to the same one.
fn snap(c: *const Canvas, v: f32) i32 {
    return if (c.density == 1) round(v) else round(v + 1.0 / 256.0);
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

/// For what changes with time, such as a moving picture: what can be seen of the rectangle now is drawn
/// again at that time of app.now(), with all that is behind and above it. As only drawing asks for this, it ends
/// when the rectangle cannot be seen anymore. Does nothing if this is no window.
pub fn drawAgain(c: *Canvas, r: Rectangle, at: i96) Error!void {
    const list = c.later orelse return;
    const v = c.transform(r).intersect(c.clip);
    if (v.isEmpty()) return;
    const left = c.unitsBelow(v.x);
    const top = c.unitsBelow(v.y);
    const area: Rectangle = .init(left, top, -c.unitsBelow(-v.right()) - left, -c.unitsBelow(-v.bottom()) - top);
    for (list.items) |*l| if (l.at == at) {
        l.area = l.area.merge(area);
        return;
    };
    try list.append(c.gpa, .{ .area = area, .at = at });
}

fn unitsBelow(c: *const Canvas, pixels: i32) i32 {
    return @intFromFloat(@floor(@as(f32, @floatFromInt(pixels)) / c.density));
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

/// The outermost units of the rectangle.
pub fn strokeRect(c: *Canvas, r: Rectangle) void {
    if (r.isEmpty()) return;
    const x = r.right() - 1;
    const y = r.bottom() - 1;
    c.drawLine(r.x, r.y, x, r.y);
    c.drawLine(r.x, y, x, y);
    c.drawLine(r.x, r.y, r.x, y);
    c.drawLine(x, r.y, x, y);
}

/// One unit wide, both ends included.
pub fn drawLine(c: *Canvas, x0: i32, y0: i32, x1: i32, y1: i32) void {
    const p = c.matrix.apply(@floatFromInt(x0), @floatFromInt(y0));
    const q = c.matrix.apply(@floatFromInt(x1), @floatFromInt(y1));
    c.thinLine(p, q);
}

/// How many pixels the dots of focusRect() have.
fn thickness(c: *const Canvas) i32 {
    return @max(1, round(c.density));
}

fn thinLine(c: *Canvas, p: Point, q: Point) void {
    const x0 = c.snap(p.x);
    const y0 = c.snap(p.y);
    const x1 = c.snap(q.x);
    const y1 = c.snap(q.y);
    if (x0 == x1 or y0 == y1) {
        const x = @min(x0, x1);
        const y = @min(y0, y1);
        const right = c.snap(@max(p.x, q.x) + c.density);
        const bottom = c.snap(@max(p.y, q.y) + c.density);
        return c.fillDevice(.init(x, y, @max(1, right - x), @max(1, bottom - y)));
    }
    // Blocks of several pixels would look like stairs.
    if (c.density != 1) {
        const half = c.density / 2;
        if (c.thickLine(.{ .x = p.x + half, .y = p.y + half }, .{ .x = q.x + half, .y = q.y + half }, c.density)) |_| return else |_| {}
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
        if (dy <= e2) {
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
    const dot = c.thickness();
    var y = v.y;
    while (y < v.bottom()) : (y += 1) {
        const edge = y < d.y + dot or d.bottom() - dot <= y;
        for (c.surface.row(v.x, y, v.w), 0..) |*p, i| {
            const x = v.x + @as(i32, @intCast(i));
            if (!edge and d.x + dot <= x and x < d.right() - dot) continue;
            if ((@divTrunc(x - d.x, dot) + @divTrunc(y - d.y, dot)) & 1 == 0) p.* ^= 0xffffff;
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
    const start = if (0 < c.ends.items.len) c.ends.items[c.ends.items.len - 1] else 0;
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
    const done = if (0 < n) c.ends.items[n - 1] else 0;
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
                c.thinLine(p, q);
            } else {
                try c.thickLine(p, q, c.line_width * c.density);
            }
        }
    }
}

fn thickLine(c: *Canvas, p: Point, q: Point, width: f32) Error!void {
    const length = std.math.hypot(q.x - p.x, q.y - p.y);
    if (length == 0) return;
    const half = width / 2;
    const x = (q.x - p.x) / length * half;
    const y = (q.y - p.y) / length * half;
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

/// The left end of the baseline goes at x,y. The matrix only moves text, its size
/// follows the scale of the surface. Characters are drawn in the order of the text, see
/// drawTextLine() for Hebrew and Arabic.
pub fn drawText(c: *Canvas, text: []const u8, x: f32, y: f32) Error!void {
    try c.drawPart(text, 0, text.len, x, y, false);
}

/// Draws a part of the text that is written in one direction. The rest of the text is there for
/// letters that join. The left end goes at x,y, also if it is written from right to left.
pub fn drawPart(c: *Canvas, text: []const u8, start: usize, end: usize, x: f32, y: f32, rtl: bool) Error!void {
    const origin = c.matrix.apply(x, y);
    var pen = origin.x;
    const baseline = round(origin.y);
    const size = c.size * c.density;
    var at = start;
    if (rtl) while (at < end) {
        pen += try c.fonts.widthAt(c.font, size, text, &at);
    };
    at = start;
    // The last letter, for the marks on it.
    var letter: struct { x: f32, w: f32 } = .{ .x = pen, .w = 0 };
    while (at < end) {
        if (try c.fonts.pieceAt(c.font, text, at)) |p| {
            const stop = @min(p.end, end);
            const left, const right = p.sides(at, stop, size);
            const origin_x = pen - if (rtl) right else left;
            const unit = size / p.units_per_em;
            const clip = c.clip;
            defer c.clip = clip;
            if (p.is_cut) {
                // Each part of a ligature shows its own side of it.
                const from = if (p.start < at) round(origin_x + left) else clip.x;
                const to = if (stop < p.end) round(origin_x + right) else clip.right();
                c.clip = clip.intersect(.init(from, clip.y, @max(0, to -| from), clip.h));
            }
            for (p.glyphs) |g| {
                const from = p.start + g.cluster;
                if (g.glyph == 0xffff or (!p.is_cut and (from < at or stop <= from))) continue;
                const quarters = round((origin_x + g.x * unit) * 4);
                const glyph = try c.fonts.pieceBitmap(p.face, size, g.glyph, @intCast(quarters & 3));
                try c.drawBitmap(glyph, quarters >> 2, baseline - round(g.y * unit));
            }
            letter = .{ .x = origin_x + left, .w = right - left };
            const w = right - left + if (stop == p.end) try c.fonts.spaceAfter(c.font, size, text, stop) else 0;
            pen += if (rtl) -w else w;
            at = stop;
            continue;
        }
        const s = try shape.at(c.fonts, c.font, text, at);
        at = s.next;
        const codepoint = s.code orelse continue;
        if (codepoint < ' ') continue;
        if (s.is_mark) {
            const glyph = try c.fonts.glyphBitmap(c.font, size, codepoint, 0);
            const w: f32 = @floatFromInt(glyph.width);
            const left: f32 = @floatFromInt(glyph.left);
            try c.drawGlyph(codepoint, size, letter.x + (letter.w - w) / 2 - left, baseline);
            continue;
        }
        const w = try c.fonts.advance(c.font, size, codepoint) + try c.fonts.spaceAfter(c.font, size, text, at);
        if (rtl) pen -= w;
        try c.drawGlyph(if (rtl) bidi.mirrorOf(codepoint) else codepoint, size, pen, baseline);
        if (0 < w) letter = .{ .x = pen, .w = w };
        if (!rtl) pen += w;
    }
}

/// In pixels of the surface.
fn drawGlyph(c: *Canvas, codepoint: u21, size: f32, x: f32, baseline: i32) Error!void {
    const quarters = round(x * 4);
    try c.drawBitmap(try c.fonts.glyphBitmap(c.font, size, codepoint, @intCast(quarters & 3)), quarters >> 2, baseline);
}

fn drawBitmap(c: *Canvas, glyph: text_fonts.Glyph, x: i32, baseline: i32) Error!void {
    const pixel = c.color.pixel();
    const all: Rectangle = .init(
        x + glyph.left,
        baseline + glyph.top,
        @intCast(glyph.width),
        @intCast(glyph.height),
    );
    const v = all.intersect(c.clip);
    if (v.isEmpty()) return;
    var row = v.y;
    while (row < v.bottom()) : (row += 1) {
        const from = @as(usize, @intCast(row - all.y)) * glyph.width + @as(usize, @intCast(v.x - all.x));
        for (c.surface.row(v.x, row, v.w), glyph.coverage[from..][0..@intCast(v.w)]) |*p, a|
            if (a != 0) Surface.blend(p, pixel, a);
    }
    c.touch(v);
}

/// A whole line, with Hebrew and Arabic in their order. It is as wide as textWidth() says.
pub fn drawTextLine(c: *Canvas, text: []const u8, x: f32, y: f32) Error!void {
    if (!bidi.isNeeded(text)) return c.drawText(text, x, y);
    const p: bidi.Paragraph = try .init(c.gpa, text, .automatic);
    defer p.deinit(c.gpa);
    const levels = try c.gpa.alloc(u8, p.chars.len);
    defer c.gpa.free(levels);
    const order = try c.gpa.alloc(u32, p.chars.len);
    defer c.gpa.free(order);
    for (p.chars, levels) |char, *level| level.* = char.level;
    bidi.order(levels, order);
    var pen = x;
    var i: usize = 0;
    while (i < order.len) {
        const from = i;
        while (i < order.len and levels[order[i]] == levels[order[from]]) i += 1;
        const first = @min(order[from], order[i - 1]);
        const last = @max(order[from], order[i - 1]) + 1;
        const start = p.chars[first].at;
        const end = if (last < p.chars.len) p.chars[last].at else text.len;
        try c.drawPart(text, start, end, pen, y, levels[first] & 1 != 0);
        var at: usize = start;
        while (at < end) pen += try c.fonts.widthAt(c.font, c.size, text, &at);
    }
}

// Images

/// Shows all of the other one, with the same size in units.
pub fn drawSurface(c: *Canvas, other: *const Surface, x: i32, y: i32) void {
    if (other.pixels.len == 0) return;
    const p = c.matrix.apply(@floatFromInt(x), @floatFromInt(y));
    const zoom = c.density / other.scale;
    const left = c.snap(p.x);
    const top = c.snap(p.y);
    if (zoom != 1) return c.sample(SurfacePixels{ .surface = other }, .init(
        left,
        top,
        @max(1, c.snap(p.x + zoom * @as(f32, @floatFromInt(other.width))) - left),
        @max(1, c.snap(p.y + zoom * @as(f32, @floatFromInt(other.height))) - top),
    ));
    const all: Rectangle = .init(left, top, @intCast(other.width), @intCast(other.height));
    const v = all.intersect(c.clip);
    if (v.isEmpty()) return;
    var row = v.y;
    while (row < v.bottom()) : (row += 1) {
        const from = @as(usize, @intCast(row - all.y)) * other.width + @as(usize, @intCast(v.x - all.x));
        @memcpy(c.surface.row(v.x, row, v.w), other.pixels[from..][0..@intCast(v.w)]);
    }
    c.touch(v);
}

/// Four bytes per pixel, alpha not premultiplied. Each pixel is one unit large.
pub fn drawImage(c: *Canvas, rgba: []const u8, width: u32, x: i32, y: i32) void {
    if (width == 0) return;
    c.drawImageIn(rgba, width, .init(x, y, @intCast(width), @intCast(rgba.len / 4 / width)));
}

/// Fills the rectangle with it. To avoid scaling give it as many pixels as
/// transform() says.
pub fn drawImageIn(c: *Canvas, rgba: []const u8, width: u32, r: Rectangle) void {
    if (width == 0 or rgba.len < 4 * @as(usize, width) or r.isEmpty()) return;
    const height: u32 = @intCast(rgba.len / 4 / width);
    const all = c.transform(r);
    if (all.w != width or all.h != height) {
        return c.sample(ImagePixels{ .rgba = rgba, .width = width, .height = height }, all);
    }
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

const ImagePixels = struct {
    rgba: []const u8,
    width: u32,
    height: u32,
    fn size(s: ImagePixels) [2]u32 {
        return .{ s.width, s.height };
    }
    fn get(s: ImagePixels, x: usize, y: usize) [4]u32 {
        const p = s.rgba[4 * (y * s.width + x) ..][0..4];
        return .{ p[0], p[1], p[2], p[3] };
    }
};
const SurfacePixels = struct {
    surface: *const Surface,
    fn size(s: SurfacePixels) [2]u32 {
        return .{ s.surface.width, s.surface.height };
    }
    fn get(s: SurfacePixels, x: usize, y: usize) [4]u32 {
        const p = s.surface.pixels[y * s.surface.width + x];
        return .{ p >> 16 & 0xff, p >> 8 & 0xff, p & 0xff, 255 };
    }
};

/// Between which two pixels something is, and how near the second, in 1/256.
const Between = struct {
    first: usize,
    second: usize,
    part: u32,

    fn at(place: i32, places: i32, count: u32) Between {
        const v = (@as(f32, @floatFromInt(place)) + 0.5) * @as(f32, @floatFromInt(count)) / @as(f32, @floatFromInt(places)) - 0.5;
        const last: f32 = @floatFromInt(count - 1);
        const low = std.math.clamp(@floor(v), 0, last);
        return .{
            .first = @intFromFloat(low),
            .second = @intFromFloat(@min(low + 1, last)),
            .part = @intFromFloat(std.math.clamp(v - low, 0, 1) * 256),
        };
    }
};

/// Mixes the four pixels around each place. `all` is in surface coordinates.
fn sample(c: *Canvas, from: anytype, all: Rectangle) void {
    const v = all.intersect(c.clip);
    if (v.isEmpty()) return;
    const width, const height = from.size();
    var y = v.y;
    while (y < v.bottom()) : (y += 1) {
        const down: Between = .at(y - all.y, all.h, height);
        for (c.surface.row(v.x, y, v.w), 0..) |*out, i| {
            const across: Between = .at(v.x + @as(i32, @intCast(i)) - all.x, all.w, width);
            const corners = [4][4]u32{
                from.get(across.first, down.first),
                from.get(across.second, down.first),
                from.get(across.first, down.second),
                from.get(across.second, down.second),
            };
            const weights = [4]u32{
                (256 - across.part) * (256 - down.part), across.part * (256 - down.part),
                (256 - across.part) * down.part,         across.part * down.part,
            };
            // The color of what is transparent does not count.
            var alpha: u64 = 0;
            var color: [3]u64 = @splat(0);
            for (corners, weights) |p, weight| {
                const a = @as(u64, weight) * p[3];
                alpha += a;
                for (&color, p[0..3]) |*sum, part| sum.* += a * part;
            }
            if (alpha == 0) continue;
            for (&color) |*sum| sum.* = (sum.* + alpha / 2) / alpha;
            Surface.blend(out, @intCast(color[0] << 16 | color[1] << 8 | color[2]), @intCast((alpha + 32768) >> 16));
        }
    }
    c.touch(v);
}
