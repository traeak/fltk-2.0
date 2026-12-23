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
    const i = from(s).image;
    return .{ .w = @intCast(i.width), .h = @intCast(i.height) };
}

fn draw(s: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    const i = from(s).image;
    try c.pushClip(r);
    defer c.popClip();
    c.drawImage(i.rgba, i.width, r.x, r.y);
}
