// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A slider with a field to type the number into. The number, the scale and so on
//! are those of the slider inside.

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
const Input = @import("Input.zig");
const Slider = @import("Slider.zig");
const ValueInput = @import("ValueInput.zig");
const ValueSlider = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default, .color = .gray75, .box = &boxes.flat.symbol };

group: Group,
input: *Input,
slider: *Slider,
/// What the program was told, to know if the slider has called back for a new
/// value or because it was let go.
seen: f64 = 0,

const vtable: Widget.VTable = .{
    .draw = Group.drawWidget,
    .handle = handle,
    .measure = measure,
    .layout = layout,
    .destroy = destroy,
    .prefers_focus = true,
};

const spacing = 3;

/// The field is left of the slider, or below an upright one. This calls back for
/// every change; with when.release only when the user is done.
pub fn create(direction: Slider.Direction, parent: *Group, rect: Rectangle, label: []const u8) Error!*ValueSlider {
    const v = try app.gpa.create(ValueSlider);
    v.* = .{ .group = .init(&vtable, rect, label), .input = undefined, .slider = undefined };
    const w = &v.group.widget;
    v.group.resizable = .none;
    w.style = &default_style;
    w.flags = if (direction == .vertical) .{ .align_bottom = true, .tab_to_focus = true } else .{ .align_left = true, .tab_to_focus = true };
    w.when = .{ .changed = true };
    errdefer w.destroy();
    v.input = try .create(&v.group, .{}, "");
    v.input.columns = 6;
    v.input.accepts = .number;
    v.input.widget.when = .{ .changed = true };
    v.input.widget.setCallback(typed, v);
    try v.input.setText("0");
    v.slider = try .create(direction, &v.group, .{}, "");
    // The keys work in the field.
    v.slider.widget.flags.tab_to_focus = false;
    v.slider.widget.when = .{ .changed = true, .release = true };
    v.slider.widget.setCallback(slid, v);
    try parent.add(w);
    return v;
}

fn from(w: *Widget) *ValueSlider {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const v = from(w);
    v.group.deinit();
    app.gpa.destroy(v);
}

pub fn value(v: *const ValueSlider) f64 {
    return v.slider.number.value;
}

/// Does not call back. May be outside of the range, like what the user types.
pub fn setValue(v: *ValueSlider, to: f64) Error!void {
    v.slider.setValue(to);
    v.seen = to;
    _ = app.cancelPendingCallback(&v.group.widget);
    try ValueInput.showIn(&v.slider.number, v.input);
}

pub fn setRange(v: *ValueSlider, minimum: f64, maximum: f64, step: f64) Error!void {
    v.slider.setRange(minimum, maximum, step);
    v.input.accepts = if (1 <= step and step == @floor(step)) .integer else .number;
    try ValueInput.showIn(&v.slider.number, v.input);
}

fn typed(_: *Widget, data: ?*anyopaque) void {
    const v: *ValueSlider = @ptrCast(@alignCast(data.?));
    const w = &v.group.widget;
    if (!v.takeText() and !w.when.not_changed) return;
    if (w.when.changed) return w.doCallback();
    w.flags.changed = true;
    if (w.when.release or w.when.enter_key) app.setPendingCallback(w);
}

/// True if this is another value.
fn takeText(v: *ValueSlider) bool {
    const n = ValueInput.parse(v.input.text()) orelse return false;
    const changed = v.slider.number.set(&v.slider.widget, n);
    v.seen = v.value();
    return changed;
}

/// This may call back, so do nothing after it.
fn slid(_: *Widget, data: ?*anyopaque) void {
    const v: *ValueSlider = @ptrCast(@alignCast(data.?));
    const w = &v.group.widget;
    const held = Valuator.isHeld(&v.slider.widget);
    if (v.value() != v.seen) {
        v.seen = v.value();
        ValueInput.showIn(&v.slider.number, v.input) catch |err| app.fail(err);
        if (w.when.changed or (w.when.release and !held)) {
            _ = app.cancelPendingCallback(w);
            return w.doCallback();
        }
        w.flags.changed = true;
    } else if (w.when.release) {
        _ = app.cancelPendingCallback(w);
        w.flags.changed = false;
        w.doCallback();
    }
}

fn handle(w: *Widget, e: Event) bool {
    const v = from(w);
    switch (e) {
        .shortcut => if (w.reallyVisible() and w.testShortcut() and v.input.widget.takeFocus()) {
            v.input.select(v.input.text().len, 0);
            return true;
        },
        .key => switch (app.current.key) {
            .up, .down => {
                // The text may be newer than the value.
                _ = v.takeText();
                return v.slider.number.handle(&v.slider.widget, e);
            },
            .enter, .keypad_enter => if (w.when.enter_key) {
                v.input.select(v.input.text().len, 0);
                if (app.cancelPendingCallback(w) or w.when.not_changed) w.doCallback();
                return true;
            },
            else => {},
        },
        else => {},
    }
    return Group.handleWidget(w, e);
}

fn measure(w: *const Widget) Error!Widget.Size {
    const v = from(@constCast(w));
    const field = try v.input.widget.measure();
    const bar = try v.slider.widget.measure();
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    const size: Widget.Size = if (v.slider.direction == .vertical)
        .{ .w = @max(field.w, bar.w), .h = field.h + spacing + bar.h }
    else
        .{ .w = field.w + spacing + bar.w, .h = @max(field.h, bar.h) };
    return .{ .w = size.w + 1000 - inside.w, .h = size.h + 1000 - inside.h };
}

fn layout(w: *Widget) Error!void {
    const v = from(w);
    try Widget.layoutDefault(w);
    var r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    const size = try v.input.widget.measure();
    if (v.slider.direction == .vertical) {
        const h = @min(size.h, r.h);
        v.input.widget.resize(.init(r.x, r.bottom() - h, r.w, h));
        r.h = @max(0, r.h - h - spacing);
    } else {
        // A narrow one still has something to slide.
        const wide = @min(size.w, @divTrunc(r.w, 2));
        const h = @min(size.h, r.h);
        const all = r;
        v.input.widget.resize(Widget.placedIn(.init(r.x, r.y + ((r.h - h) >> 1), wide, h), all));
        r = Widget.placedIn(.init(r.x + wide + spacing, r.y, @max(0, r.w - wide - spacing), r.h), all);
    }
    v.slider.widget.resize(r);
    try v.group.layoutChildren();
}
