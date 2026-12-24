// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Looks like the edge of a wheel, for numbers without an end such as a turn or a
//! zoom. Each pixel that the mouse drags it is one step.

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
const Color = @import("color.zig").Color;
const Direction = @import("Slider.zig").Direction;
const ThumbWheel = @This();

pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.down.symbol };

widget: Widget,
/// For no limits set the range to infinity.
number: Valuator = .{ .step = 0.001 },
direction: Direction,
/// Where the mouse went down.
start: i32 = 0,

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy };

pub fn create(direction: Direction, group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*ThumbWheel {
    const t = try app.gpa.create(ThumbWheel);
    t.* = .{ .direction = direction, .widget = .{
        .vtable = &vtable,
        .rect = rect,
        .label = label,
        .style = &default_style,
        .when = .{ .changed = true },
        .flags = .{ .align_bottom = true, .tab_to_focus = true },
    } };
    errdefer t.widget.destroy();
    try group.add(&t.widget);
    return t;
}

fn from(w: *Widget) *ThumbWheel {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const t = from(w);
    w.deinit();
    app.gpa.destroy(t);
}

pub fn value(t: *const ThumbWheel) f64 {
    return t.number.value;
}

/// Does not call back, and may be outside of the range.
pub fn setValue(t: *ThumbWheel, to: f64) void {
    _ = t.number.set(&t.widget, to);
}

pub fn setRange(t: *ThumbWheel, minimum: f64, maximum: f64, step: f64) void {
    t.number.minimum = minimum;
    t.number.maximum = maximum;
    t.number.step = step;
    t.widget.redraw();
}

fn measure(w: *const Widget) Widget.Error!Widget.Size {
    const t: *const ThumbWheel = @alignCast(@fieldParentPtr("widget", w));
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    const across = @as(i32, @intFromFloat(w.style.get(.text_size))) + 1000 - inside.h;
    return if (t.direction == .vertical) .{ .w = across, .h = 100 } else .{ .w = 100, .h = across };
}

/// How much a pixel is.
fn pixel(t: *const ThumbWheel) f64 {
    if (0 < t.number.step) return t.number.step;
    const part = @abs(t.number.maximum - t.number.minimum) / 100;
    return if (0 < part and std.math.isFinite(part)) part else 0.01;
}

fn handle(w: *Widget, e: Event) bool {
    const t = from(w);
    const vertical = t.direction == .vertical;
    const at = if (vertical) -app.current.y else app.current.x;
    switch (e) {
        .push => {
            if (w.isPushed()) return true;
            w.redrawFor(.{ .highlight = true });
            t.number.begin();
            t.start = at;
            return true;
        },
        .drag => {
            t.number.change(w, t.number.previous + @as(f64, @floatFromInt(at - t.start)) * t.pixel());
            return true;
        },
        .key => switch (app.current.key) {
            // The others move the focus.
            .up, .down => if (!vertical) return false,
            .left, .right => if (vertical) return false,
            else => {},
        },
        else => {},
    }
    return t.number.handle(w, e);
}

/// Draws a wheel that turns to the side, or one that is turned by 90 degrees.
const Pen = struct {
    c: *Canvas,
    r: Rectangle,
    vertical: bool,

    fn length(p: Pen) i32 {
        return if (p.vertical) p.r.h else p.r.w;
    }
    fn width(p: Pen) i32 {
        return if (p.vertical) p.r.w else p.r.h;
    }
    fn fill(p: Pen, color: Color, from_: i32, to: i32, side: i32, thick: i32) void {
        p.c.color = color;
        p.c.fillRect(if (p.vertical)
            .init(p.r.x + side, p.r.y + from_, thick, to - from_)
        else
            .init(p.r.x + from_, p.r.y + side, to - from_, thick));
    }
};

fn draw(w: *Widget, c: *Canvas) Widget.Error!void {
    const t = from(w);
    const flags = w.flags.with(.{ .output = true }).without(.{ .pushed = true });
    const box = w.style.get(.box);
    const all: Rectangle = .sized(w.rect.w, w.rect.h);
    if (!box.fills_rectangle) try w.drawBackground(c);
    c.setStyle(w.style, flags);
    try box.draw(c, all);
    const p: Pen = .{ .c = c, .r = box.inset(flags, all), .vertical = t.direction == .vertical };
    const long = p.length();
    const wide = p.width();
    if (long < 4 or wide < 1) return;
    // It gets darker towards the ends.
    var h = @divTrunc(long, 4) + 1;
    p.fill(c.background, h, long - h, 0, wide);
    var gray: u32 = @backingInt(Color.gray75);
    while (0 < h) {
        gray -= 1;
        const next = if (@backingInt(Color.gray33) < gray) @divTrunc(2 * h, 3) + 1 else 0;
        const color: Color = @fromBackingInt(@intCast(gray));
        p.fill(color, next, h, 0, wide);
        p.fill(color, long - h, long - next, 0, wide);
        h = next;
    }
    if (!flags.inactive_r and 2 < wide) {
        // As much of the wheel can be seen, to both sides, and there is a ridge
        // every so many radians.
        const seen = 1.5;
        const apart = 0.2;
        const half = @as(f64, @floatFromInt(long)) / 2;
        const steps = t.number.value / t.pixel() * @as(f64, if (p.vertical) -1 else 1);
        const turned = if (std.math.isFinite(steps)) @mod(@round(steps) * @sin(@as(f64, seen)) / half, apart) else 0;
        var a: f64 = -seen + turned;
        while (a < seen) : (a += apart) {
            const at: i32 = @intFromFloat((@sin(a) / @sin(@as(f64, seen)) + 1) * half);
            if (at <= 0) continue;
            if (long - 1 <= at) break;
            p.fill(.gray33, at, at + 1, 1, wide - 2);
            const light = if (a < 0) at - 1 else at + 1;
            p.fill(.gray85, light, light + 1, 1, wide - 2);
        }
        // The light on the edges is the other way around near the ends.
        const end = @divTrunc(long, 8) + 1;
        p.fill(.gray90, end, long - end, 0, 1);
        p.fill(.gray60, end, long - end, wide - 1, 1);
        for ([_]i32{ 0, long - end }) |x| {
            p.fill(.gray33, x, x + end, 0, 1);
            p.fill(.gray90, x, x + end, wide - 1, 1);
        }
    }
    c.setStyle(w.style, flags);
    try box.overlay(c, all);
}
