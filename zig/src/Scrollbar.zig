// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows which part of something large is visible, and moves it.

const std = @import("std");
const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Slider = @import("Slider.zig");
const Style = @import("Style.zig");
const Valuator = @import("Valuator.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const items = @import("items.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Scrollbar = @This();

pub var default_style: Style = .{ .parent = &Style.default, .color = .gray60, .box = &boxes.flat.symbol };

/// How wide vertical ones are, and how high the others.
pub var thickness: i32 = 15;
/// How many lines one click of the mouse wheel moves.
pub var wheel_lines: f64 = 3;

const Part = enum { nothing, back, forward, before, after, knob };

slider: Slider,
/// How much can be seen, and of how much. Change them with set().
shown: f64 = 1,
total: f64 = 1,
pushed: Part = .nothing,
below_mouse: Part = .nothing,

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .layout = layout, .destroy = destroy };

pub fn create(direction: Slider.Direction, group: *Group, rect: Rectangle) Widget.Error!*Scrollbar {
    const b = try app.gpa.create(Scrollbar);
    b.* = .{ .slider = .init(&vtable, direction, rect, "") };
    b.slider.widget.style = &default_style;
    b.slider.widget.flags.tab_to_focus = false;
    b.slider.number = .{ .step = 1, .line_size = 1, .maximum = 0 };
    errdefer b.slider.widget.destroy();
    try group.add(&b.slider.widget);
    return b;
}

fn from(w: *Widget) *Scrollbar {
    return @alignCast(@fieldParentPtr("slider", Slider.from(w)));
}

fn destroy(w: *Widget) void {
    const b = from(w);
    w.deinit();
    app.gpa.destroy(b);
}

/// The first position that can be seen.
pub fn value(b: *const Scrollbar) f64 {
    return b.slider.number.value;
}

/// Does not call back.
pub fn set(b: *Scrollbar, first: f64, shown: f64, total: f64) void {
    b.shown = shown;
    b.total = @max(total, first + shown, 1);
    const last = b.total - shown;
    // Vertical sliders have the minimum at the bottom.
    const n = &b.slider.number;
    const vertical = b.slider.direction == .vertical;
    const minimum = if (vertical) last else 0;
    const maximum = if (vertical) 0 else last;
    if (n.minimum != minimum or n.maximum != maximum) b.slider.widget.redraw();
    n.minimum = minimum;
    n.maximum = maximum;
    b.slider.setValue(first);
    b.sizeKnob();
}

/// What a click beside the knob moves by.
pub fn page(b: *const Scrollbar) f64 {
    const line = b.slider.number.line();
    return if (2 * line < b.shown) b.shown - line else line;
}

fn measure(w: *const Widget) Widget.Error!Widget.Size {
    const s: *const Slider = @alignCast(@fieldParentPtr("widget", w));
    const length = 5 * thickness;
    return if (s.direction == .vertical) .{ .w = thickness, .h = length } else .{ .w = length, .h = thickness };
}

fn layout(w: *Widget) Widget.Error!void {
    from(w).sizeKnob();
    try Widget.layoutDefault(w);
}

fn sizeKnob(b: *Scrollbar) void {
    const p = b.places();
    const vertical = b.slider.direction == .vertical;
    const length = @max(0, if (vertical) p.trough.h else p.trough.w);
    const shortest = @min(length, if (vertical) p.trough.w else p.trough.h);
    const share: i32 = @intFromFloat(@as(f64, @floatFromInt(length)) * std.math.clamp(b.shown / b.total, 0, 1));
    const knob = @max(1, shortest, share);
    if (knob == b.slider.knob) return;
    b.slider.knob = knob;
    b.slider.widget.redraw();
}

const Places = struct { back: Rectangle = .{}, forward: Rectangle = .{}, trough: Rectangle };

/// There are no arrows if the bar is too short for them.
fn places(b: *const Scrollbar) Places {
    const w = &b.slider.widget;
    const r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    if (b.slider.direction == .vertical) {
        if (r.h < 3 * r.w) return .{ .trough = r };
        return .{
            .back = .init(r.x, r.y, r.w, r.w),
            .forward = .init(r.x, r.bottom() - r.w, r.w, r.w),
            .trough = .init(r.x, r.y + r.w, r.w, r.h - 2 * r.w),
        };
    }
    if (r.w < 3 * r.h) return .{ .trough = r };
    return .{
        .back = .init(r.x, r.y, r.h, r.h),
        .forward = .init(r.right() - r.h, r.y, r.h, r.h),
        .trough = .init(r.x + r.h, r.y, r.w - 2 * r.h, r.h),
    };
}

fn partAtMouse(b: *const Scrollbar) Part {
    const p = b.places();
    if (Widget.eventInside(p.back)) return .back;
    if (Widget.eventInside(p.forward)) return .forward;
    if (!Widget.eventInside(p.trough)) return .nothing;
    const vertical = b.slider.direction == .vertical;
    const at = if (vertical) app.current.y - p.trough.y else app.current.x - p.trough.x;
    const knob = b.slider.position(b.value(), if (vertical) p.trough.h else p.trough.w);
    if (at < knob) return .before;
    return if (at < knob + b.slider.knob) .knob else .after;
}

fn handle(w: *Widget, e: Event) bool {
    const b = from(w);
    const n = &b.slider.number;
    const part = b.partAtMouse();
    switch (e) {
        .focus => return false,
        .enter, .move => {
            if (e == .enter or part != b.below_mouse) w.redrawHighlight();
            b.below_mouse = part;
        },
        .push => {
            const other_button = app.current.button != .left;
            n.begin();
            if (part == .knob or (other_button and (part == .before or part == .after))) {
                b.pushed = .knob;
                return b.slider.handleIn(e, b.places().trough);
            }
            // The other buttons go all the way.
            if (other_button) {
                b.pushed = .nothing;
                const vertical = b.slider.direction == .vertical;
                if (part == .back) b.slider.change(if (vertical) n.maximum else n.minimum);
                if (part == .forward) b.slider.change(if (vertical) n.minimum else n.maximum);
                return true;
            }
            b.press(part);
        },
        .drag => {
            if (b.pushed == .knob) return b.slider.handleIn(e, b.places().trough);
            // From an arrow to beside it and back, but not to other parts.
            const arrow = b.pushed == .nothing or b.pushed == .back or b.pushed == .forward;
            if (arrow) b.press(if (part == .back or part == .forward) part else .nothing);
        },
        .timeout => {
            if (!w.isPushed() or b.pushed == .nothing) {
                b.pushed = .nothing;
                return true;
            }
            w.repeatTimeout(0.05) catch |err| app.fail(err);
            b.advance();
        },
        .release => {
            if (w.isPushed()) return true;
            const was = b.pushed;
            b.pushed = .nothing;
            w.removeTimeout();
            if (was == .knob) return b.slider.handleIn(e, b.places().trough);
            w.redrawFor(.{ .highlight = true });
            n.released(w);
        },
        .hide => {
            b.pushed = .nothing;
            w.removeTimeout();
        },
        .mouse_wheel => {
            const turned: f64 = if (b.slider.direction == .vertical) app.current.dy else app.current.dx;
            if (turned == 0) return false;
            const most = b.page();
            b.slider.change(n.wheelTarget(std.math.clamp(turned * wheel_lines * n.line(), -most, most)));
        },
        .key => {
            const to = switch (app.current.key) {
                .home => 0,
                .end => b.total - b.shown,
                .page_up => b.value() - b.page(),
                .page_down => b.value() + b.page(),
                else => return b.slider.handleIn(e, .{}),
            };
            n.begin();
            b.slider.change(to);
        },
        else => return Widget.handleDefault(w, e),
    }
    return true;
}

/// Begins to move, and goes on for as long as the button is held.
fn press(b: *Scrollbar, part: Part) void {
    if (part == b.pushed) return;
    const w = &b.slider.widget;
    w.removeTimeout();
    b.pushed = part;
    b.below_mouse = part;
    w.redrawFor(.{ .highlight = true });
    if (part == .nothing) return;
    w.addTimeout(0.5) catch |err| app.fail(err);
    b.advance();
}

/// This may call back, so do nothing after it.
fn advance(b: *Scrollbar) void {
    const by = switch (b.pushed) {
        .back => -b.slider.number.line(),
        .forward => b.slider.number.line(),
        // Until the knob is below the mouse.
        .before => if (b.partAtMouse() == .before) -b.page() else 0,
        .after => if (b.partAtMouse() == .after) b.page() else 0,
        .nothing, .knob => 0,
    };
    b.slider.change(b.value() + by);
}

fn draw(w: *Widget, c: *Canvas) Widget.Error!void {
    const b = from(w);
    const p = b.places();
    try w.drawBox(c);
    const vertical = b.slider.direction == .vertical;
    const lit = if (w.isPushed()) b.pushed else b.below_mouse;
    const plain = w.flags.without(.{ .highlight = true, .pushed = true, .focused = true }).with(.{ .output = true });
    for ([_]Part{ .back, .forward }, [_]Rectangle{ p.back, p.forward }) |part, r| {
        if (r.isEmpty()) continue;
        var flags = plain;
        flags.pushed = w.isPushed() and b.pushed == part;
        flags.highlight = w.flags.highlight and lit == part;
        c.setStyle(w.style, flags);
        const box = w.style.get(.button_box);
        try box.draw(c, r);
        try items.drawArrow(c, box.inset(flags, r), if (vertical)
            (if (part == .back) .up else .down)
        else if (part == .back) .left else .right);
    }
    var flags = plain;
    flags.highlight = w.flags.highlight and lit == .knob;
    try b.slider.drawIn(c, p.trough, flags, .{ .slot = false, .line = false });
}
