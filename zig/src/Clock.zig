// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows the time with hands. It follows the clock of the system, or shows what the
//! program sets. With another box than boxes.oval it is square. The sides are
//! always as long.

const std = @import("std");
const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Color = @import("color.zig").Color;
const files = @import("files.zig");
const Clock = @This();

/// The selection color is for the hands, the text color for the rest.
pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.oval.symbol, .color = .gray75, .selection_color = .gray85 };

pub const Time = struct { hour: u32 = 0, minute: u32 = 0, second: u32 = 0 };

widget: Widget,
time: Time = .{},
/// Follows the clock of the system, each second. Change it with run() or setTime().
runs: bool = true,

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy };

pub fn create(group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*Clock {
    const k = try app.gpa.create(Clock);
    k.* = .{ .widget = .{ .vtable = &vtable, .rect = rect, .label = label, .style = &default_style, .flags = .{ .align_bottom = true } } };
    errdefer k.widget.destroy();
    try group.add(&k.widget);
    return k;
}

fn from(w: *Widget) *Clock {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const k = from(w);
    w.deinit();
    app.gpa.destroy(k);
}

/// Shows this time from now on.
pub fn setTime(k: *Clock, time: Time) void {
    k.runs = false;
    k.widget.removeTimeout();
    k.show(time);
}

/// Shows the time of the system again.
pub fn run(k: *Clock) void {
    k.runs = true;
    k.widget.redraw();
}

fn show(k: *Clock, time: Time) void {
    if (std.meta.eql(time, k.time)) return;
    k.time = time;
    k.widget.redraw();
}

/// Takes the time and waits for the next second. Drawing calls this, so that
/// nothing happens while the clock cannot be seen.
fn follow(k: *Clock) Widget.Error!void {
    const w = &k.widget;
    const now = std.Io.Clock.real.now(app.io).nanoseconds;
    const second = std.time.ns_per_s;
    if (files.localTime(@intCast(@divFloor(now, second)))) |t| k.time = .{ .hour = t.hour, .minute = t.minute, .second = t.second };
    w.removeTimeout();
    const left: f64 = @floatFromInt(second - @mod(now, second));
    // A bit later, so that it is not still the same second.
    try w.addTimeout(left / second + 0.002);
}

fn handle(w: *Widget, e: Event) bool {
    if (e == .timeout) {
        if (from(w).runs) w.redraw();
        return true;
    }
    return Widget.handleDefault(w, e);
}

fn measure(w: *const Widget) Widget.Error!Widget.Size {
    const size: i32 = @intFromFloat(8 * w.style.get(.text_size));
    return .{ .w = size, .h = size };
}

/// Draws on a face that goes from -14 to 14.
const Pen = struct {
    c: *Canvas,
    x: f32,
    y: f32,
    scale: f32,

    /// Turns the points clockwise, by a part of the whole circle.
    fn path(p: Pen, turned: f32, points: []const [2]f32) Widget.Error!void {
        const a = turned * std.math.tau;
        const s = @sin(a);
        const k = @cos(a);
        for (points) |v| try p.c.addVertex(p.x + p.scale * (v[0] * k - v[1] * s), p.y + p.scale * (v[0] * s + v[1] * k));
    }

    fn hands(p: Pen, t: Time, fill: Color, line: Color) Widget.Error!void {
        const second = @as(f32, @floatFromInt(t.second % 60)) / 60;
        const minute = (@as(f32, @floatFromInt(t.minute % 60)) + second) / 60;
        const hour = (@as(f32, @floatFromInt(t.hour % 12)) + minute) / 12;
        for ([_]f32{ hour, minute, second }, [_]f32{ 0.5, 0.5, 0.1 }, [_]f32{ 1.5, 1.5, 2 }, [_]f32{ 7, 11.5, 11.5 }) |turned, wide, back, long| {
            try p.path(turned, &.{ .{ -wide, 0 }, .{ 0, back }, .{ wide, 0 }, .{ 0, -long } });
            p.c.color = fill;
            try p.c.fillStrokePath(line);
        }
    }
};

fn draw(w: *Widget, c: *Canvas) Widget.Error!void {
    const k = from(w);
    if (k.runs) try k.follow();
    w.flags.highlight = false;
    const box = w.style.get(.box);
    if (!box.fills_rectangle or w.rect.w != w.rect.h) try w.drawBackground(c);
    const all = Rectangle.sized(w.rect.w, w.rect.h).square();
    c.setStyle(w.style, w.flags);
    try box.draw(c, all);
    c.setStyle(w.style, w.flags);
    if (all.w < 8) return;
    const size: f32 = @floatFromInt(all.w);
    const x = @as(f32, @floatFromInt(all.x)) + size / 2;
    const y = @as(f32, @floatFromInt(all.y)) + size / 2;
    const line = c.color;
    const face = c.background;
    var p: Pen = .{ .c = c, .x = x, .y = y, .scale = (size - 1) / 28 };
    // The shadows first.
    p.x += 0.6 * p.scale;
    p.y += 0.6 * p.scale;
    const shadow = face.lerp(.black, 0.3);
    try p.hands(k.time, shadow, shadow);
    p.x = x;
    p.y = y;
    for (0..12) |i| {
        // Larger at the quarters, most of all at twelve.
        const half: f32 = if (i % 3 == 0) 0.5 else 0.25;
        const long: f32 = if (i == 0) 2 else 1;
        const near: f32 = if (i == 0) 9 else 9.5;
        c.color = line;
        try p.path(@as(f32, @floatFromInt(i)) / 12, &.{ .{ -half, -near }, .{ half, -near }, .{ half, -near - long }, .{ -half, -near - long } });
        try c.fillPath();
    }
    var fill = w.style.get(.selection_color);
    if (w.flags.inactive_r) fill = fill.lerp(face, 0.5);
    try p.hands(k.time, fill, line);
}
