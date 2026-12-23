// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A software framebuffer. Pixels are 0x00RRGGBB. Everything here is in pixels, but a
//! Canvas draws on it in units.

const std = @import("std");
const Rectangle = @import("geometry.zig").Rectangle;
const Surface = @This();

width: u32 = 0,
height: u32 = 0,
pixels: []u32 = &.{},
/// Pixels per unit.
scale: f32 = 1,
/// What has changed since the backend last showed it.
dirty: Rectangle = .{},

pub fn deinit(s: *Surface, gpa: std.mem.Allocator) void {
    gpa.free(s.pixels);
    s.* = .{};
}

/// How many pixels something of this size covers. Matches where a Canvas ends it.
pub fn count(units: i32, scale: f32) u32 {
    const nudge: f32 = if (scale == 1) 0 else 1.0 / 256.0;
    return @intFromFloat(@max(1, @floor(@as(f32, @floatFromInt(units)) * scale + 0.5 + nudge)));
}

/// The contents are undefined afterwards.
pub fn resize(s: *Surface, gpa: std.mem.Allocator, width: u32, height: u32) !void {
    if (s.width == width and s.height == height) return;
    const pixels = try gpa.alloc(u32, @as(usize, width) * height);
    gpa.free(s.pixels);
    @memset(pixels, 0);
    s.* = .{ .width = width, .height = height, .pixels = pixels, .scale = s.scale };
    s.dirty = s.bounds();
}

pub fn bounds(s: *const Surface) Rectangle {
    return .sized(@intCast(s.width), @intCast(s.height));
}

/// Part of one row. The rectangle it comes from must be inside bounds().
pub fn row(s: *Surface, x: i32, y: i32, w: i32) []u32 {
    const start = @as(usize, @intCast(y)) * s.width + @as(usize, @intCast(x));
    return s.pixels[start..][0..@intCast(w)];
}

pub fn at(s: *const Surface, x: u32, y: u32) u32 {
    return s.pixels[@as(usize, y) * s.width + x];
}

pub fn blend(dst: *u32, src: u32, alpha: u32) void {
    if (alpha >= 255) {
        dst.* = src;
        return;
    }
    const d = dst.*;
    var out: u32 = 0;
    inline for (.{ 0, 8, 16 }) |shift| {
        const a = (src >> shift) & 0xff;
        const b = (d >> shift) & 0xff;
        out |= ((a * alpha + b * (255 - alpha) + 127) / 255) << shift;
    }
    dst.* = out;
}
