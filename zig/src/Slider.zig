// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A knob that slides along a line and stands for a number.

const std = @import("std");
const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Valuator = @import("Valuator.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const Flags = @import("flags.zig").Flags;
const Rectangle = @import("geometry.zig").Rectangle;
const Slider = @This();

pub var default_style: Style = .{ .parent = &Style.default, .color = .gray75, .text_size = 8, .box = &boxes.flat.symbol };

pub const Direction = enum { horizontal, vertical };

/// On which sides to draw a scale. Above is to the left of a vertical slider.
pub const Ticks = packed struct { above: bool = false, below: bool = false };

widget: Widget,
/// Vertical sliders have the maximum at the top.
number: Valuator = .{},
direction: Direction,
ticks: Ticks = .{},
/// Room for the scale beside the knob.
tick_size: i32 = 4,
/// The length of the knob. With 0 a bar goes from the minimum to the value.
knob: i32 = 12,
/// Gives small values more room. A scale that begins at 0 or goes through it
/// uses square roots.
logarithmic: bool = false,
/// Where in the knob the mouse holds it.
held_at: i32 = 0,

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy };

pub fn create(direction: Direction, group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*Slider {
    const s = try app.gpa.create(Slider);
    s.* = .init(&vtable, direction, rect, label);
    errdefer s.widget.destroy();
    try group.add(&s.widget);
    return s;
}

/// For structs that embed a slider. They have their own vtable.
pub fn init(own_vtable: *const Widget.VTable, direction: Direction, rect: Rectangle, label: []const u8) Slider {
    return .{ .direction = direction, .widget = .{
        .vtable = own_vtable,
        .rect = rect,
        .label = label,
        .style = &default_style,
        .when = .{ .changed = true },
        .flags = .{ .align_bottom = true, .tab_to_focus = true },
    } };
}

pub fn from(w: *Widget) *Slider {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const s = from(w);
    w.deinit();
    app.gpa.destroy(s);
}

pub fn value(s: *const Slider) f64 {
    return s.number.value;
}

/// Does not call back, and may be outside of the range.
pub fn setValue(s: *Slider, to: f64) void {
    _ = s.number.set(&s.widget, to);
}

pub fn setRange(s: *Slider, minimum: f64, maximum: f64, step: f64) void {
    s.number.minimum = minimum;
    s.number.maximum = maximum;
    s.number.step = step;
    s.widget.redraw();
}

fn measure(w: *const Widget) Widget.Error!Widget.Size {
    const s: *const Slider = @alignCast(@fieldParentPtr("widget", w));
    const text: i32 = @intFromFloat(w.style.get(.text_size));
    const across = 16 + (text - 2) * (@as(i32, @intFromBool(s.ticks.above)) + @intFromBool(s.ticks.below));
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    const size: Widget.Size = if (s.direction == .vertical) .{ .w = across, .h = 120 } else .{ .w = 120, .h = across };
    return .{ .w = size.w + 1000 - inside.w, .h = size.h + 1000 - inside.h };
}

// The scale

/// How far the value is along the way, from the left or the top.
fn fraction(s: *const Slider, of: f64) f64 {
    var v = of;
    var a = s.number.minimum;
    var b = s.number.maximum;
    if (a == b) return 0;
    var flip = b < a;
    if (flip) std.mem.swap(f64, &a, &b);
    if (s.direction == .vertical) flip = !flip;
    if (b <= 0) {
        flip = !flip;
        const t = a;
        a = -b;
        b = -t;
        v = -v;
    }
    const f = if (!s.logarithmic)
        (v - a) / (b - a)
    else if (a > 0)
        (if (v <= a) 0 else @log(v / a) / @log(b / a))
    else if (a == 0)
        (if (v <= 0) 0 else @sqrt(v / b))
    else if (v < 0) (1 - @sqrt(v / a)) / 2 else (1 + @sqrt(v / b)) / 2;
    return std.math.clamp(if (flip) 1 - f else f, 0, 1);
}

/// Where the knob begins if the slider is that long.
pub fn position(s: *const Slider, of: f64, length: i32) i32 {
    const room = length - s.knob;
    if (room <= 0) return 0;
    return @intFromFloat(@round(s.fraction(of) * @as(f64, @floatFromInt(room))));
}

/// The value for a knob at this place. If a pixel is more than a step, it
/// is one of the round numbers that are about a pixel apart.
fn valueAt(s: *const Slider, at: i32, length: i32) f64 {
    const v = &s.number;
    if (length <= s.knob) return v.minimum;
    const room: f64 = @floatFromInt(length - s.knob);
    var a = v.minimum;
    var b = v.maximum;
    var flip = b < a;
    if (flip) std.mem.swap(f64, &a, &b);
    if (s.direction == .vertical) flip = !flip;
    var f = @as(f64, @floatFromInt(at)) / room;
    if (flip) f = 1 - f;
    if (f <= 0) return a;
    if (f >= 1) return b;
    const negative = b <= 0;
    if (negative) {
        const t = a;
        a = -b;
        b = -t;
        f = 1 - f;
    }
    var out: f64 = undefined;
    var per_pixel: f64 = undefined;
    if (!s.logarithmic) {
        out = f * (b - a) + a;
        per_pixel = (b - a) / room;
    } else if (a > 0) {
        const d = @log(b / a);
        out = a * @exp(f * d);
        per_pixel = out * d / room;
    } else if (a == 0) {
        out = f * f * b;
        per_pixel = 2 * f * b / room;
    } else {
        f = 2 * f - 1;
        const end = if (f < 0) a else b;
        out = f * f * end;
        per_pixel = 4 * @abs(f * end) / room;
    }
    if (v.step > 0 and per_pixel > v.step) {
        const digits = @log10(per_pixel);
        const whole = @ceil(digits);
        const up = std.math.pow(f64, 10, @max(0, whole));
        var down = std.math.pow(f64, 10, @max(0, -whole));
        if (whole - digits > 0.69897) down *= 5 else if (whole - digits > 0.30103) down *= 2;
        out = @round(out * down / up) * up / down;
    }
    return if (negative) -out else out;
}

// Events

fn handle(w: *Widget, e: Event) bool {
    return from(w).handleIn(e, w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h)));
}

/// Works like handle(), for a knob that moves in this area. This may call
/// back, so do nothing after it.
pub fn handleIn(s: *Slider, e: Event, area: Rectangle) bool {
    const w = &s.widget;
    switch (e) {
        .focus, .unfocus => w.redraw(),
        .push, .drag => {
            if (e == .push) {
                w.redrawFor(.{ .highlight = true });
                s.number.begin();
            }
            s.drag(area, e == .push);
        },
        .release => {
            w.redrawFor(.{ .highlight = true });
            s.number.released(w);
        },
        .key => {
            switch (app.current.key) {
                // The others move the focus.
                .up, .down => if (s.direction == .horizontal) return false,
                .left, .right => if (s.direction == .vertical) return false,
                else => {},
            }
            const to = s.number.keyTarget() orelse return false;
            s.number.begin();
            s.change(to);
        },
        .mouse_wheel => {
            const turned: f64 = app.current.dx - app.current.dy;
            if (turned == 0) return false;
            s.change(s.number.wheelTarget(turned * s.number.line()));
        },
        else => return Widget.handleDefault(w, e),
    }
    return true;
}

/// This may call back, so do nothing after it.
pub fn change(s: *Slider, to: f64) void {
    if (s.number.set(&s.widget, s.number.rounded(to))) Valuator.notify(&s.widget);
}

fn drag(s: *Slider, area: Rectangle, push: bool) void {
    const vertical = s.direction == .vertical;
    const length = if (vertical) area.h else area.w;
    const at = if (vertical) app.current.y - area.y else app.current.x - area.x;
    if (length <= s.knob) return;
    if (push) {
        const offset = at - s.position(s.number.value, length);
        s.held_at = offset;
        if (offset >= (if (s.knob > 0) @as(i32, 0) else -8) and offset <= s.knob) return;
        s.held_at = if (app.current.button == .left)
            @divTrunc(s.knob, 2)
        else if (offset < 0) 0 else s.knob;
    }
    var to = s.valueAt(s.follow(at, length), length);
    if (push and s.number.rounded(to) == s.number.value) {
        // The near end was there already.
        s.held_at = @divTrunc(s.knob, 2);
        to = s.valueAt(s.follow(at, length), length);
    }
    s.change(to);
}

/// Where the knob goes. The mouse takes hold of another part of the knob after
/// going past the end.
fn follow(s: *Slider, at: i32, length: i32) i32 {
    const to = at - s.held_at;
    const last = length - s.knob;
    if (to < 0) s.held_at = @max(0, at);
    if (to > last) s.held_at = @min(s.knob, at - last);
    return std.math.clamp(to, 0, last);
}

// Appearance

fn draw(w: *Widget, c: *Canvas) Widget.Error!void {
    const s = from(w);
    const box = w.style.get(.box);
    const all: Rectangle = .sized(w.rect.w, w.rect.h);
    const flags = w.flags.without(.{ .highlight = true, .pushed = true });
    if (!box.fills_rectangle) try w.drawBackground(c);
    c.setStyle(w.style, flags);
    try box.draw(c, all);
    const inside = box.inset(flags, all);
    try s.drawIn(c, inside, w.flags.without(.{ .focused = true }), .{ .slot = inside.eql(all), .line = true });
    c.setStyle(w.style, flags);
    try box.overlay(c, all);
}

/// Draws all but the background.
pub fn drawIn(s: *const Slider, c: *Canvas, area: Rectangle, flags: Flags, parts: struct { slot: bool, line: bool }) Widget.Error!void {
    const slot_size = 3;
    const vertical = s.direction == .vertical;
    var r = area;
    if (s.ticks.above or s.ticks.below) {
        // They go behind the knob, and to the middle if on one side only.
        const middle = @divTrunc(if (vertical) area.w else area.h, 2);
        const before: i32 = if (!s.ticks.above) 0 else if (s.ticks.below) @divTrunc(s.tick_size, 2) else s.tick_size;
        var scale = area;
        if (vertical) {
            r = .init(area.x + before, area.y, area.w - s.tick_size, area.h);
            if (!s.ticks.below) scale.setRight(area.x + middle);
            if (!s.ticks.above) scale.setLeft(area.x + middle + 1);
        } else {
            r = .init(area.x, area.y + before, area.w, area.h - s.tick_size);
            if (!s.ticks.below) scale.setBottom(area.y + middle);
            if (!s.ticks.above) scale.setTop(area.y + middle + 1);
        }
        try s.drawTicks(c, scale);
    }
    if (parts.slot) {
        const d = @max(0, @divTrunc(s.knob - slot_size, 2));
        c.background = .black;
        c.flags = c.flags.without(.{ .invisible = true });
        try boxes.thin_down.symbol.draw(c, if (vertical)
            .init(r.x + ((r.w - slot_size + 1) >> 1), r.y + d, slot_size, r.h - 2 * d)
        else
            .init(r.x + d, r.y + ((r.h - slot_size + 1) >> 1), r.w - 2 * d, slot_size));
    }

    // Knobs do not look pushed in.
    c.setStyle(s.widget.style, flags.without(.{ .pushed = true, .state = true }).with(.{ .output = true }));
    if (s.widget.style.selection_color) |color| {
        c.background = color;
        c.color = s.widget.style.get(.selection_text_color).contrast(color);
    }
    var k = r;
    if (vertical) {
        const at = r.y + s.position(s.number.value, r.h);
        if (s.knob > 0) k = .init(r.x, at, r.w, s.knob) else k.setTop(at);
    } else {
        const at = r.x + s.position(s.number.value, r.w);
        if (s.knob > 0) k = .init(at, r.y, s.knob, r.h) else k.setRight(at);
    }
    if (k.isEmpty()) return;
    const box = s.widget.style.get(.button_box);
    try box.draw(c, k);
    const i = box.inset(c.flags, k);
    if (!parts.line or s.knob == 0 or i.w < 4 or i.h < 4) return;
    c.color = .gray33;
    c.fillRect(if (vertical) .init(i.x, i.centerY(), i.w, 1) else .init(i.x + @divTrunc(i.w - 1, 2), i.y, 1, i.h));
    c.color = .gray99;
    c.fillRect(if (vertical) .init(i.x, i.centerY() + 1, i.w, 1) else .init(i.x + @divTrunc(i.w - 1, 2) + 1, i.y, 1, i.h));
}

const Mark = enum { small, large, number, end };

fn drawTicks(s: *const Slider, c: *Canvas, r: Rectangle) Widget.Error!void {
    const length = if (s.direction == .vertical) r.h else r.w;
    const a = @min(s.number.minimum, s.number.maximum);
    const b = @max(s.number.minimum, s.number.maximum);
    if (length <= 0 or a == b or !std.math.isFinite(b - a)) return;
    // Bars have no knob to go by.
    const apart: f64 = @floatFromInt(if (s.knob > 0) @divTrunc(s.knob + 1, 2) else 10);
    const long: f64 = @floatFromInt(length);

    // The marks are at n * times / parts.
    var times: f64 = 1;
    var parts: f64 = 1;
    var every_large: u32 = 5;
    var every_number: u32 = 10;
    // After so many the distance becomes ten times as large.
    var grows_after: u32 = 10000;
    if (!s.logarithmic) {
        const d = @max((b - a) * apart / long, s.number.step);
        while (times * 5 <= d) times *= 10;
        while (times > d * 2 * parts) parts *= 10;
        if (d * parts > times * 2) {
            times *= 5;
            every_large = 2;
        } else if (d * parts > times) {
            times *= 2;
            every_number = 5;
        }
    } else if (a > 0) {
        while (times * 5 <= a) times *= 10;
        while (times > a * 2 * parts) parts *= 10;
        grows_after = 10;
        const d = @exp(apart * @log(b / a) / long * 3);
        if (d >= 5) {
            times *= 10;
            every_large = 1;
            every_number = 1;
            grows_after = 1;
        } else if (d >= 2) {
            times *= 5;
            every_large = 2;
            every_number = 2;
            grows_after = 2;
        }
    } else {
        var d = @max(@abs(a), @abs(b)) * apart * apart / (long * long);
        if (a < 0) d *= 4;
        d = @max(d, s.number.step);
        while (times < d) times *= 10;
        while (times >= 10 * d * parts) parts *= 10;
        grows_after = 10;
    }

    const style = s.widget.style;
    c.font = style.get(.text_font);
    c.size = style.get(.text_size);
    var text = style.get(.text_color);
    if (!s.widget.reallyActive()) text = text.lerp(style.get(.color), 0.5);
    var n: u32 = 0;
    while (true) : (n += 1) {
        if (n > grows_after) {
            times *= 10;
            n = (n - 1) / 10 + 1;
        }
        const v = times * @as(f64, @floatFromInt(n)) / parts;
        if (v >= @abs(a) and v >= @abs(b)) break;
        const mark: Mark = if (n % every_large != 0) .small else if (n % every_number != 0) .large else .number;
        if (v > a and v < b) try s.drawTick(c, r, v, mark, text);
        if (v != 0 and -v > a and -v < b) try s.drawTick(c, r, -v, mark, text);
    }
    try s.drawTick(c, r, a, .end, text);
    try s.drawTick(c, r, b, .end, text);
}

fn drawTick(s: *const Slider, c: *Canvas, r: Rectangle, v: f64, mark: Mark, text: @TypeOf(c.color)) Widget.Error!void {
    const vertical = s.direction == .vertical;
    const at = s.position(v, if (vertical) r.h else r.w) + @divTrunc(@max(0, s.knob - 1), 2);
    const shorter = if (mark == .small) 1 + @divTrunc(if (vertical) r.w else r.h, 4) else 0;
    c.color = s.widget.style.get(.color).lerp(text, 0.66666);
    c.fillRect(if (vertical) .init(r.x + shorter, r.y + at, r.w - shorter, 1) else .init(r.x + at, r.y + shorter, 1, r.h - shorter));
    if (mark == .small or mark == .large) return;

    var buffer: Valuator.Buffer = undefined;
    var shown = Valuator.formatShort(v, &buffer);
    // Without the zero before the point.
    if (std.mem.startsWith(u8, shown, "0.")) shown = shown[1..];
    if (std.mem.startsWith(u8, shown, "-0.")) {
        buffer[1] = '-';
        shown = shown[1..];
    }
    const width: i32 = @intFromFloat(@ceil(try c.textWidth(shown)));
    const m = try c.fonts.metrics(c.font, c.size);
    const up: i32 = @intFromFloat(@ceil(m.ascent));
    // Numbers in between must not touch those at the ends.
    const room = 3 * width;
    var x = r.x + 1;
    var y = r.y + up - 1;
    if (vertical) {
        if (mark == .number and (at < 3 * up or at > r.h - 3 * up)) return;
        y = r.y + at - 1;
        if (y - up < r.y) y = r.y + at + up;
    } else {
        if (mark == .number and (at < room or at > r.w - room)) return;
        x = r.x + at + 2;
        if (x + width > r.right()) x -= width + 3;
    }
    c.color = text;
    try c.drawText(shown, @floatFromInt(x), @floatFromInt(y));
}
