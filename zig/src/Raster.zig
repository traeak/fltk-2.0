// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Antialiased polygon coverage by accumulating signed areas.

const std = @import("std");
const Raster = @This();

pub const Point = struct { x: f32, y: f32 };

width: usize = 0,
height: usize = 0,
/// Two spare cells per row take the area that falls past the right edge.
cells: std.ArrayList(f32) = .empty,

pub fn deinit(r: *Raster, gpa: std.mem.Allocator) void {
    r.cells.deinit(gpa);
}

pub fn reset(r: *Raster, gpa: std.mem.Allocator, width: usize, height: usize) !void {
    r.width = width;
    r.height = height;
    try r.cells.resize(gpa, (width + 2) * height);
    @memset(r.cells.items, 0);
}

/// Adds one edge. Anything outside is clipped such that the coverage inside
/// stays right.
pub fn line(r: *Raster, a: Point, b: Point) void {
    const w: f32 = @floatFromInt(r.width);
    // Cut at the left and right edges, then push the outer parts onto them.
    var cuts: [4]f32 = .{ 0, 1, 1, 1 };
    var n: usize = 1;
    const dx = b.x - a.x;
    if (dx != 0) {
        var t0 = (0 - a.x) / dx;
        var t1 = (w - a.x) / dx;
        if (t0 > t1) std.mem.swap(f32, &t0, &t1);
        if (t0 > 0 and t0 < 1) {
            cuts[n] = t0;
            n += 1;
        }
        if (t1 > 0 and t1 < 1) {
            cuts[n] = t1;
            n += 1;
        }
    }
    cuts[n] = 1;
    for (cuts[0..n], cuts[1 .. n + 1]) |t0, t1| {
        const p: Point = .{ .x = std.math.clamp(a.x + dx * t0, 0, w), .y = a.y + (b.y - a.y) * t0 };
        const q: Point = .{ .x = std.math.clamp(a.x + dx * t1, 0, w), .y = a.y + (b.y - a.y) * t1 };
        r.edge(p, q);
    }
}

fn edge(r: *Raster, a: Point, b: Point) void {
    if (a.y == b.y) return;
    const dir: f32 = if (a.y < b.y) 1 else -1;
    const p = if (a.y < b.y) a else b;
    const q = if (a.y < b.y) b else a;
    if (q.y <= 0 or p.y >= @as(f32, @floatFromInt(r.height))) return;
    const dxdy = (q.x - p.x) / (q.y - p.y);
    const limit: f32 = @floatFromInt(r.width);
    var x = p.x;
    if (p.y < 0) x -= p.y * dxdy;
    const first: usize = @intFromFloat(@max(0, p.y));
    const last: usize = @min(r.height, @as(usize, @intFromFloat(@ceil(q.y))));
    for (first..last) |y| {
        const row = r.cells.items[y * (r.width + 2) ..][0 .. r.width + 2];
        const top: f32 = @floatFromInt(y);
        const dy = @min(top + 1, q.y) - @max(top, p.y);
        const next = std.math.clamp(x + dxdy * dy, 0, limit);
        const d = dy * dir;
        const x0 = @min(x, next);
        const x1 = @max(x, next);
        const x0floor = @floor(x0);
        const x1ceil = @ceil(x1);
        const col0: usize = @intFromFloat(x0floor);
        const col1: usize = @intFromFloat(x1ceil);
        if (col1 <= col0 + 1) {
            const mid = 0.5 * (x + next) - x0floor;
            row[col0] += d - d * mid;
            row[col0 + 1] += d * mid;
        } else {
            const s = 1 / (x1 - x0);
            const x0f = x0 - x0floor;
            const a0 = 0.5 * s * (1 - x0f) * (1 - x0f);
            const x1f = x1 - x1ceil + 1;
            const am = 0.5 * s * x1f * x1f;
            row[col0] += d * a0;
            if (col1 == col0 + 2) {
                row[col0 + 1] += d * (1 - a0 - am);
            } else {
                const a1 = s * (1.5 - x0f);
                row[col0 + 1] += d * (a1 - a0);
                for (row[col0 + 2 .. col1 - 1]) |*cell| cell.* += d * s;
                const a2 = a1 + @as(f32, @floatFromInt(col1 - col0 - 3)) * s;
                row[col1 - 1] += d * (1 - a2 - am);
            }
            row[col1] += d * am;
        }
        x = next;
    }
}

/// Turns one row of areas into 0..255 coverage. `out` is `width` long.
pub fn coverage(r: *const Raster, y: usize, out: []u8) void {
    var sum: f32 = 0;
    for (r.cells.items[y * (r.width + 2) ..][0..r.width], out) |cell, *c| {
        sum += cell;
        c.* = @intFromFloat(@min(@abs(sum), 1) * 255 + 0.5);
    }
}

test "coverage of a square, clipped on every side" {
    const gpa = std.testing.allocator;
    var r: Raster = .{};
    defer r.deinit(gpa);
    try r.reset(gpa, 4, 4);
    const square = struct {
        fn add(raster: *Raster, x0: f32, y0: f32, x1: f32, y1: f32) void {
            raster.line(.{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 });
            raster.line(.{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 });
            raster.line(.{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 });
            raster.line(.{ .x = x0, .y = y1 }, .{ .x = x0, .y = y0 });
        }
    }.add;
    var out: [4]u8 = undefined;
    square(&r, 1, 1, 2.5, 3);
    r.coverage(0, &out);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0, 0 }, &out);
    r.coverage(1, &out);
    try std.testing.expectEqualSlices(u8, &.{ 0, 255, 128, 0 }, &out);
    try r.reset(gpa, 4, 4);
    square(&r, -10, -10, 20, 20);
    for (0..4) |y| {
        r.coverage(y, &out);
        try std.testing.expectEqualSlices(u8, &.{ 255, 255, 255, 255 }, &out);
    }
    // A diamond around the raster, so that every edge gets cut.
    try r.reset(gpa, 4, 4);
    const c = [_]Point{ .{ .x = 2, .y = -9 }, .{ .x = 13, .y = 2 }, .{ .x = 2, .y = 13 }, .{ .x = -9, .y = 2 } };
    for (0..4) |i| r.line(c[i], c[(i + 1) % 4]);
    r.coverage(3, &out);
    try std.testing.expectEqualSlices(u8, &.{ 255, 255, 255, 255 }, &out);
}
