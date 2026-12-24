// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! An image for Widget.image or for a box, drawn at its own size. It can be a GIF that moves, see
//! initMoving(). SharedImage has them by name.

const std = @import("std");
const Canvas = @import("Canvas.zig");
const MovingImage = @import("MovingImage.zig");
const Symbol = @import("Symbol.zig");
const app = @import("app.zig");
const images = @import("image.zig");
const png = @import("png.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const ImageSymbol = @This();

symbol: Symbol = .{ .vtable = &.{ .draw = draw, .measure = measure } },
image: images.Image,
/// Pixels of the picture per unit. With 2 it is shown half as large, and all of its
/// pixels can be seen on a screen that has twice as many.
density: f32 = 1,
/// From initMoving(). All that show this symbol show the same frame. "image" is always that frame.
moving: ?*MovingImage = null,

/// PNG, GIF or JPEG. A GIF stays at its first frame.
pub fn init(gpa: std.mem.Allocator, bytes: []const u8) images.Error!ImageSymbol {
    return .{ .image = try images.decode(gpa, bytes) };
}

pub fn initPng(gpa: std.mem.Allocator, bytes: []const u8) png.Error!ImageSymbol {
    return .{ .image = try png.decode(gpa, bytes) };
}

/// PNG, GIF or JPEG. A GIF with several frames moves wherever the symbol is used, but only while it can be
/// seen. "moving.?.repeats" says how often if not as the file does. The memory is from app.gpa.
/// After changing "moving" from the program redraw the widgets, as nobody waits for one that is at its end.
pub fn initMoving(bytes: []const u8) images.Error!ImageSymbol {
    const m = try app.gpa.create(MovingImage);
    errdefer app.gpa.destroy(m);
    m.* = try .init(bytes);
    return .{ .image = m.image().?, .moving = m };
}

/// The allocator does not matter after initMoving(). No widget may use it anymore.
pub fn deinit(i: *ImageSymbol, gpa: std.mem.Allocator) void {
    if (i.moving) |m| {
        m.deinit();
        app.gpa.destroy(m);
    } else i.image.deinit(gpa);
    i.* = undefined;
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
    const place: Rectangle = .init(r.x, r.y, size.w, size.h);
    if (!c.isVisible(place)) return;
    if (self.moving) |m| {
        // The first one that is drawn after that time does it for all.
        if (m.isDue()) _ = try m.goOn();
        if (c.later != null and m.untilNext() != null) try c.drawAgain(place, m.due.?);
    }
    c.drawImageIn(i.rgba, i.width, place);
}

fn units(i: *const ImageSymbol, pixels: u32) i32 {
    return @max(1, @as(i32, @intFromFloat(@round(@as(f32, @floatFromInt(pixels)) / i.density))));
}
