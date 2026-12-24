// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Something that can be drawn into a rectangle: a box around a widget, a
//! glyph on it, or an image. Embed one, and get back to the outer struct with
//! @fieldParentPtr.

const std = @import("std");
const Canvas = @import("Canvas.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Insets = @import("geometry.zig").Insets;
const Flags = @import("flags.zig").Flags;
const Symbol = @This();

vtable: *const VTable,
insets: Insets = .{},
/// If this draws every pixel of the rectangle. Otherwise the parent of the
/// widget is drawn first.
fills_rectangle: bool = false,

pub const Size = struct { w: i32, h: i32 };

pub const VTable = struct {
    draw: *const fn (*const Symbol, *Canvas, Rectangle) Canvas.Error!void,
    /// The area inside the border, which may depend on the state.
    inset: *const fn (*const Symbol, Flags, Rectangle) Rectangle = defaultInset,
    /// Gets the space there is, returns the space wanted.
    measure: *const fn (*const Symbol, Size) Size = defaultMeasure,
    /// Drawn after the label of a button.
    overlay: *const fn (*const Symbol, *Canvas, Rectangle) Canvas.Error!void = drawFocus,
};

pub fn draw(s: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    return s.vtable.draw(s, c, r);
}
pub fn inset(s: *const Symbol, flags: Flags, r: Rectangle) Rectangle {
    return s.vtable.inset(s, flags, r);
}
pub fn measure(s: *const Symbol, space: Size) Size {
    return s.vtable.measure(s, space);
}
pub fn overlay(s: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    return s.vtable.overlay(s, c, r);
}

pub fn defaultInset(s: *const Symbol, _: Flags, r: Rectangle) Rectangle {
    return s.insets.apply(r);
}

fn defaultMeasure(_: *const Symbol, space: Size) Size {
    return space;
}

pub fn drawFocus(s: *const Symbol, c: *Canvas, area: Rectangle) Canvas.Error!void {
    if (!c.flags.focused) return;
    var r = s.inset(c.flags, area);
    if (r.w <= 3 or r.h <= 3) return;
    if (12 < r.w) r = .init(r.x + 1, r.y, r.w - 2, r.h);
    if (15 < r.h) r = .init(r.x, r.y + 1, r.w, r.h - 2);
    c.focusRect(r);
}

/// A shape given by a function that draws between -1,-1 and 1,1.
pub const Shape = struct {
    symbol: Symbol = .{ .vtable = &.{ .draw = drawShape } },
    draw: *const fn (*Canvas) Canvas.Error!void,

    fn drawShape(s: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
        const self: *const Shape = @alignCast(@fieldParentPtr("symbol", s));
        try self.drawTurned(c, r, 0);
    }

    pub fn drawTurned(self: *const Shape, c: *Canvas, r: Rectangle, degrees: f32) Canvas.Error!void {
        const w = @divTrunc(r.w + 1, 2);
        const h = @divTrunc(r.h + 1, 2);
        if (w < 2 or h < 2) return c.fillRect(.init(r.centerX(), r.centerY(), 1, 1));
        try c.pushMatrix();
        defer c.popMatrix();
        c.translate(r.centerX(), r.centerY());
        c.scale(@floatFromInt(w), @floatFromInt(h));
        c.rotate(degrees);
        try self.draw(c);
    }
};

/// The shapes that labels can use, as in "@->".
pub const shapes: std.StaticStringMap(*const Shape) = .initComptime(.{
    .{ "->", &Shape{ .draw = arrow } },
    .{ ">", &Shape{ .draw = triangle } },
    .{ ">>", &Shape{ .draw = doubleTriangle } },
    .{ "<-", &Shape{ .draw = turned(arrow) } },
    .{ "<", &Shape{ .draw = turned(triangle) } },
    .{ "<<", &Shape{ .draw = turned(doubleTriangle) } },
    .{ ">|", &Shape{ .draw = triangleBar } },
    .{ "|<", &Shape{ .draw = turned(triangleBar) } },
    .{ "||", &Shape{ .draw = doubleBar } },
    .{ "+", &Shape{ .draw = plus } },
    .{ "plus", &Shape{ .draw = plus } },
    .{ "square", &Shape{ .draw = square } },
    .{ "circle", &Shape{ .draw = circle } },
    .{ "line", &Shape{ .draw = horizontal } },
});

fn turned(comptime f: fn (*Canvas) Canvas.Error!void) fn (*Canvas) Canvas.Error!void {
    return struct {
        fn draw(c: *Canvas) Canvas.Error!void {
            c.rotate(180);
            try f(c);
        }
    }.draw;
}

fn polygon(c: *Canvas, points: []const [2]f32) Canvas.Error!void {
    for (points) |p| try c.addVertex(p[0], p[1]);
    try c.fillPath();
}
fn bar(c: *Canvas, x0: f32, y0: f32, x1: f32, y1: f32) Canvas.Error!void {
    try polygon(c, &.{ .{ x0, y0 }, .{ x1, y0 }, .{ x1, y1 }, .{ x0, y1 } });
}
fn arrow(c: *Canvas) Canvas.Error!void {
    try polygon(c, &.{ .{ 0, 1 }, .{ 1, 0 }, .{ 0, -1 } });
    try bar(c, -1, -0.4, 0.1, 0.4);
}
fn triangle(c: *Canvas) Canvas.Error!void {
    try polygon(c, &.{ .{ -0.4, 1 }, .{ 0.6, 0 }, .{ -0.4, -1 } });
}
fn doubleTriangle(c: *Canvas) Canvas.Error!void {
    try polygon(c, &.{ .{ 0, 1 }, .{ 1, 0 }, .{ 0, -1 } });
    try polygon(c, &.{ .{ -1, 1 }, .{ 0, 0 }, .{ -1, -1 } });
}
fn triangleBar(c: *Canvas) Canvas.Error!void {
    try bar(c, 0.2, -1, 0.7, 1);
    try polygon(c, &.{ .{ -0.8, 1 }, .{ 0.2, 0 }, .{ -0.8, -1 } });
}
fn doubleBar(c: *Canvas) Canvas.Error!void {
    try bar(c, -0.6, -1, -0.1, 1);
    try bar(c, 0.1, -1, 0.6, 1);
}
fn plus(c: *Canvas) Canvas.Error!void {
    try polygon(c, &.{
        .{ -1, -0.2 }, .{ -0.2, -0.2 }, .{ -0.2, -1 }, .{ 0.2, -1 }, .{ 0.2, -0.2 }, .{ 1, -0.2 },
        .{ 1, 0.2 },   .{ 0.2, 0.2 },   .{ 0.2, 1 },   .{ -0.2, 1 }, .{ -0.2, 0.2 }, .{ -1, 0.2 },
    });
}
fn square(c: *Canvas) Canvas.Error!void {
    try bar(c, -1, -1, 1, 1);
}
fn circle(c: *Canvas) Canvas.Error!void {
    try c.addArc(-1, -1, 2, 2, 0, 360);
    try c.fillPath();
}
fn horizontal(c: *Canvas) Canvas.Error!void {
    try c.addVertex(-1, 0);
    try c.addVertex(1, 0);
    try c.strokePath();
}
