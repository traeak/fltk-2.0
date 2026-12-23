// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows how much of something is done.

const std = @import("std");
const app = @import("app.zig");
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Slider = @import("Slider.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const label_text = @import("label.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const ProgressBar = @This();

/// The bar has the selection color, and the number the text color.
pub var default_style: Style = .{ .parent = &Style.default, .selection_color = .blue, .text_color = .red };

widget: Widget,
value: f64 = 0,
minimum: f64 = 0,
maximum: f64 = 100,
direction: Slider.Direction,
shows_percent: bool = true,

const vtable: Widget.VTable = .{ .draw = draw, .measure = measure, .destroy = destroy };

pub fn create(direction: Slider.Direction, group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*ProgressBar {
    const p = try app.gpa.create(ProgressBar);
    p.* = .{ .direction = direction, .widget = .{
        .vtable = &vtable,
        .rect = rect,
        .label = label,
        .style = &default_style,
        .flags = .{ .align_left = true },
    } };
    errdefer p.widget.destroy();
    try group.add(&p.widget);
    return p;
}

fn destroy(w: *Widget) void {
    const p: *ProgressBar = @alignCast(@fieldParentPtr("widget", w));
    w.deinit();
    app.gpa.destroy(p);
}

/// Shown when the event loop runs, or with app.check().
pub fn setValue(p: *ProgressBar, to: f64) void {
    if (p.value == to) return;
    p.value = to;
    p.widget.redrawFor(.{ .value = true });
}

pub fn setRange(p: *ProgressBar, minimum: f64, maximum: f64) void {
    p.minimum = minimum;
    p.maximum = maximum;
    p.widget.redraw();
}

/// From 0 to 1.
pub fn done(p: *const ProgressBar) f64 {
    if (p.maximum == p.minimum) return 0;
    return std.math.clamp((p.value - p.minimum) / (p.maximum - p.minimum), 0, 1);
}

fn measure(w: *const Widget) Widget.Error!Widget.Size {
    const p: *const ProgressBar = @alignCast(@fieldParentPtr("widget", w));
    const s = w.style;
    const text = try label_text.measureWith(s.get(.label_font), s.get(.label_size), "100%", 0, .{});
    var size = w.withPadding(text, s.get(.box));
    if (p.direction == .vertical) size.h = @max(size.h, 120) else size.w = @max(size.w, 120);
    return size;
}

fn draw(w: *Widget, c: *Canvas) Widget.Error!void {
    const p: *const ProgressBar = @alignCast(@fieldParentPtr("widget", w));
    w.flags.highlight = false;
    try w.drawBox(c);
    const s = w.style;
    const inside = s.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    var bar = inside;
    if (p.direction == .vertical) {
        const h: i32 = @intFromFloat(@round(@as(f64, @floatFromInt(inside.h)) * p.done()));
        bar.setTop(inside.bottom() - h);
    } else {
        bar.w = @intFromFloat(@round(@as(f64, @floatFromInt(inside.w)) * p.done()));
    }
    const active = w.reallyActive();
    const color = s.get(.selection_color);
    c.color = if (active) color else color.lerp(s.get(.color), 0.5);
    c.fillRect(bar);
    if (!p.shows_percent) return;
    var buffer: [8]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, "{d:.0}%", .{p.done() * 100}) catch unreachable;
    c.color = s.get(.text_color);
    c.font = s.get(.label_font);
    c.size = s.get(.label_size);
    try label_text.drawText(c, text, inside, .{ .raw_label = true });
}
