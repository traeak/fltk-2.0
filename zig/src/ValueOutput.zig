// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows a number that only the program changes.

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
const ValueOutput = @This();

pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.thin_down.symbol, .color = .gray85 };

widget: Widget,
/// The step says how many digits there are.
number: Valuator = .{},

const vtable: Widget.VTable = .{ .draw = draw, .handle = Widget.handleDefault, .measure = measure, .destroy = destroy };

/// The label goes to the left of it.
pub fn create(group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*ValueOutput {
    const v = try app.gpa.create(ValueOutput);
    v.* = .{ .widget = .{
        .vtable = &vtable,
        .rect = rect,
        .label = label,
        .style = &default_style,
        .flags = .{ .align_left = true },
    } };
    errdefer v.widget.destroy();
    try group.add(&v.widget);
    return v;
}

fn from(w: *Widget) *ValueOutput {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const v = from(w);
    w.deinit();
    app.gpa.destroy(v);
}

pub fn value(v: *const ValueOutput) f64 {
    return v.number.value;
}

/// Does not call back, and may be outside of the range.
pub fn setValue(v: *ValueOutput, to: f64) void {
    _ = v.number.set(&v.widget, to);
}

pub fn setRange(v: *ValueOutput, minimum: f64, maximum: f64, step: f64) void {
    v.number.minimum = minimum;
    v.number.maximum = maximum;
    v.number.step = step;
    v.widget.redraw();
}

/// Room for both ends of the range, whatever the value is.
fn measure(w: *const Widget) Widget.Error!Widget.Size {
    const v: *const ValueOutput = @alignCast(@fieldParentPtr("widget", w));
    const font = w.style.get(.text_font);
    const size = w.style.get(.text_size);
    var widest = 6 * try app.fonts.advance(font, size, '0');
    for ([_]f64{ v.number.minimum, v.number.maximum }) |end| {
        var n = v.number;
        n.value = end;
        var buffer: Valuator.Buffer = undefined;
        widest = @max(widest, try app.fonts.width(font, size, n.format(&buffer)));
    }
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    return .{
        .w = @as(i32, @intFromFloat(@ceil(widest))) + 6 + 1000 - inside.w,
        .h = @as(i32, @intFromFloat(size + w.style.get(.leading))) + 2 + 1000 - inside.h,
    };
}

fn draw(w: *Widget, c: *Canvas) Widget.Error!void {
    const v = from(w);
    w.flags.highlight = false;
    try w.drawBox(c);
    c.setStyle(w.style, w.flags);
    const r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    if (r.isEmpty()) return;
    try c.pushClip(r);
    defer c.popClip();
    var buffer: Valuator.Buffer = undefined;
    const m = try app.fonts.metrics(c.font, c.size);
    const y = @floor((@as(f32, @floatFromInt(r.h)) + m.ascent - m.descent + 1) / 2);
    try c.drawText(v.number.format(&buffer), @floatFromInt(r.x + 3), @as(f32, @floatFromInt(r.y)) + y);
}
