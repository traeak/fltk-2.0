// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! An image for Widget.image or for a box, drawn at its own size.

const std = @import("std");
const Canvas = @import("Canvas.zig");
const Symbol = @import("Symbol.zig");
const images = @import("image.zig");
const png = @import("png.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const ImageSymbol = @This();

symbol: Symbol = .{ .vtable = &.{ .draw = draw, .measure = measure } },
image: images.Image,
/// Pixels of the picture per unit. With 2 it is shown half as large, and all of its
/// pixels can be seen on a screen that has twice as many.
density: f32 = 1,

/// PNG, GIF or JPEG.
pub fn init(gpa: std.mem.Allocator, bytes: []const u8) images.Error!ImageSymbol {
    return .{ .image = try images.decode(gpa, bytes) };
}

pub fn initPng(gpa: std.mem.Allocator, bytes: []const u8) png.Error!ImageSymbol {
    return .{ .image = try png.decode(gpa, bytes) };
}

pub fn deinit(i: *ImageSymbol, gpa: std.mem.Allocator) void {
    i.image.deinit(gpa);
}

fn from(s: *const Symbol) *const ImageSymbol {
    return @alignCast(@fieldParentPtr("symbol", s));
}

fn measure(s: *const Symbol, _: Symbol.Size) Symbol.Size {
    const self = from(s);
    if (self.density == 1) return .{ .w = @intCast(self.image.width), .h = @intCast(self.image.height) };
    return .{ .w = self.units(self.image.width), .h = self.units(self.image.height) };
}

fn draw(s: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    const self = from(s);
    const i = self.image;
    try c.pushClip(r);
    defer c.popClip();
    const size = measure(s, .{ .w = r.w, .h = r.h });
    c.drawImageIn(i.rgba, i.width, .init(r.x, r.y, size.w, size.h));
}

fn units(i: *const ImageSymbol, pixels: u32) i32 {
    return @max(1, @as(i32, @intFromFloat(@round(@as(f32, @floatFromInt(pixels)) / i.density))));
}
