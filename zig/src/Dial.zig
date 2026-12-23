// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A round knob that turns and stands for a number. It stays round if there is
//! more room to one side.

const std = @import("std");
const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Valuator = @import("Valuator.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Dial = @This();

/// The knob, line or pie has the selection color.
pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.oval.symbol, .color = .gray75, .selection_color = .gray60 };

pub const Look = enum { knob, line, fill };

widget: Widget,
number: Valuator = .{},
look: Look,
/// Where the minimum and the maximum are, in degrees clockwise from straight
/// down. If the first is more than the last it turns the other way.
first_angle: f64 = 45,
last_angle: f64 = 315,

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy };

pub fn create(look: Look, group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*Dial {
    const d = try app.gpa.create(Dial);
    d.* = .{ .look = look, .widget = .{
        .vtable = &vtable,
        .rect = rect,
        .label = label,
        .style = &default_style,
        .when = .{ .changed = true },
        .flags = .{ .align_bottom = true, .tab_to_focus = true },
    } };
    errdefer d.widget.destroy();
    try group.add(&d.widget);
    return d;
}

fn from(w: *Widget) *Dial {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const d = from(w);
    w.deinit();
    app.gpa.destroy(d);
}

pub fn value(d: *const Dial) f64 {
    return d.number.value;
}

/// Does not call back, and may be outside of the range.
pub fn setValue(d: *Dial, to: f64) void {
    _ = d.number.set(&d.widget, to);
}

pub fn setRange(d: *Dial, minimum: f64, maximum: f64, step: f64) void {
    d.number.minimum = minimum;
    d.number.maximum = maximum;
    d.number.step = step;
    d.widget.redraw();
}

fn measure(w: *const Widget) Widget.Error!Widget.Size {
    const size: i32 = @intFromFloat(4 * w.style.get(.text_size));
    return .{ .w = size, .h = size };
}

fn angle(d: *const Dial) f64 {
    return d.first_angle + (d.last_angle - d.first_angle) * d.number.fraction();
}

fn handle(w: *Widget, e: Event) bool {
    const d = from(w);
    switch (e) {
        .push => {
            if (w.isPushed()) return true;
            w.redrawFor(.{ .highlight = true });
            d.number.begin();
            // What is between the ends goes to the nearer one.
            d.turn((d.first_angle + d.last_angle) / 2);
            return true;
        },
        .drag => {
            // Going on past an end does not get to the other one.
            d.turn(d.angle());
            return true;
        },
        else => return d.number.handle(w, e),
    }
}

/// To the mouse, by less than half a turn from the angle. This may call back,
/// so do nothing after it.
fn turn(d: *Dial, near: f64) void {
    const w = &d.widget;
    // Twice the distance from the center.
    const x: f64 = @floatFromInt(2 * app.current.x + 1 - w.rect.w);
    const y: f64 = @floatFromInt(2 * app.current.y + 1 - w.rect.h);
    if (@abs(x) < 2 and @abs(y) < 2) return;
    var a = std.math.radiansToDegrees(std.math.atan2(-x, y));
    a += 360 * @round((near - a) / 360);
    const range = d.last_angle - d.first_angle;
    if (range == 0) return;
    const f = std.math.clamp((a - d.first_angle) / range, 0, 1);
    d.number.change(w, d.number.minimum + (d.number.maximum - d.number.minimum) * f);
}

/// Draws around the center, with 1 as the radius.
const Pen = struct {
    c: *Canvas,
    x: f32,
    y: f32,
    rx: f32,
    ry: f32,
    sin: f32,
    cos: f32,

    /// So far out, and so far to the side.
    fn at(p: Pen, out: f32, aside: f32) [2]f32 {
        return .{ p.x + p.rx * (-p.sin * out - p.cos * aside), p.y + p.ry * (p.cos * out - p.sin * aside) };
    }
    fn vertex(p: Pen, out: f32, aside: f32) Widget.Error!void {
        const v = p.at(out, aside);
        try p.c.addVertex(v[0], v[1]);
    }
};

fn draw(w: *Widget, c: *Canvas) Widget.Error!void {
    const d = from(w);
    const flags = w.flags.without(.{ .highlight = true, .pushed = true });
    const box = w.style.get(.box);
    const all = Rectangle.sized(w.rect.w, w.rect.h).square();
    if (!box.fills_rectangle or w.rect.w != w.rect.h) try w.drawBackground(c);
    c.setStyle(w.style, flags);
    try box.draw(c, all);
    const r = box.inset(flags, all);
    if (r.w < 4 or r.h < 4) return;
    const line = c.color;
    var fill = w.style.get(.selection_color);
    if (flags.inactive_r) fill = fill.lerp(c.background, 0.5);
    const now = d.angle();
    const radians: f32 = @floatCast(std.math.degreesToRadians(now));
    const pen: Pen = .{
        .c = c,
        .x = @as(f32, @floatFromInt(r.x)) + @as(f32, @floatFromInt(r.w)) / 2,
        .y = @as(f32, @floatFromInt(r.y)) + @as(f32, @floatFromInt(r.h)) / 2,
        .rx = @as(f32, @floatFromInt(r.w)) / 2,
        .ry = @as(f32, @floatFromInt(r.h)) / 2,
        .sin = @sin(radians),
        .cos = @cos(radians),
    };
    c.color = fill;
    switch (d.look) {
        .knob => {
            const middle = pen.at(0.57, 0);
            try c.addArc(middle[0] - 0.15 * pen.rx, middle[1] - 0.15 * pen.ry, 0.3 * pen.rx, 0.3 * pen.ry, 0, 360);
            try c.fillStrokePath(line);
        },
        .line => {
            try pen.vertex(0, 0);
            try pen.vertex(0.06, 0.06);
            try pen.vertex(0.75, 0);
            try pen.vertex(0.06, -0.06);
            try c.fillStrokePath(line);
        },
        .fill => if (now != d.first_angle) {
            try pen.vertex(0, 0);
            // The canvas counts from the right, the other way around.
            try c.addArc(@floatFromInt(r.x), @floatFromInt(r.y), @floatFromInt(r.w), @floatFromInt(r.h), @floatCast(270 - d.first_angle), @floatCast(270 - now));
            try c.fillPath();
        },
    }
    c.setStyle(w.style, flags);
    try box.overlay(c, all);
}
