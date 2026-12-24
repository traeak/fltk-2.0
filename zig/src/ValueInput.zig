// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A field for a number, with two buttons to change it.

const std = @import("std");
const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Input = @import("Input.zig");
const Style = @import("Style.zig");
const Valuator = @import("Valuator.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const items = @import("items.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const ValueInput = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default, .color = .gray75, .box = &boxes.flat.symbol };

const Part = enum { nothing, up, down };

group: Group,
number: Valuator = .{},
input: *Input,
pushed: Part = .nothing,
below_mouse: Part = .nothing,

const vtable: Widget.VTable = .{
    .draw = draw,
    .handle = handle,
    .measure = measure,
    .layout = layout,
    .destroy = destroy,
    .prefers_focus = true,
};

/// The label goes to the left of it. This calls back for every change of the
/// text; with when.release only when the user is done with it.
pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*ValueInput {
    const v = try app.gpa.create(ValueInput);
    v.* = .{ .group = .init(&vtable, rect, label), .input = undefined };
    const w = &v.group.widget;
    w.style = &default_style;
    w.flags = .{ .align_left = true, .tab_to_focus = true };
    w.when = .{ .changed = true };
    errdefer w.destroy();
    v.input = try .create(&v.group, .{}, "");
    v.input.columns = 8;
    v.input.accepts = .number;
    v.input.widget.when = .{ .changed = true };
    v.input.widget.setCallback(typed, v);
    try v.input.setText("0");
    try parent.add(w);
    return v;
}

fn from(w: *Widget) *ValueInput {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const v = from(w);
    v.group.deinit();
    app.gpa.destroy(v);
}

pub fn value(v: *const ValueInput) f64 {
    return v.number.value;
}

/// Does not call back. May be outside of the range, like what the user types.
pub fn setValue(v: *ValueInput, to: f64) Error!void {
    _ = v.number.set(&v.group.widget, to);
    _ = app.cancelPendingCallback(&v.group.widget);
    try v.showValue();
}

pub fn setRange(v: *ValueInput, minimum: f64, maximum: f64, step: f64) Error!void {
    v.number.minimum = minimum;
    v.number.maximum = maximum;
    v.number.step = step;
    v.input.accepts = if (1 <= step and step == @floor(step)) .integer else .number;
    try v.showValue();
}

/// Leaves the text alone if it says the same in another way.
fn showValue(v: *ValueInput) Error!void {
    try showIn(&v.number, v.input);
}

/// Also for other widgets with a field for a number.
pub fn showIn(number: *const Valuator, input: *Input) Error!void {
    var buffer: Valuator.Buffer = undefined;
    const text = number.format(&buffer);
    if (parse(input.text())) |shown| {
        if (number.step == 0 and @as(f32, @floatCast(shown)) == @as(f32, @floatCast(number.value))) return;
    }
    if (!std.mem.eql(u8, text, input.text())) try input.setText(text);
}

/// The number that the text begins with.
pub fn parse(text: []const u8) ?f64 {
    const t = std.mem.trimStart(u8, text, " ");
    var end: usize = 0;
    while (end < t.len and std.mem.indexOfScalar(u8, "+-.0123456789eE", t[end]) != null) end += 1;
    while (0 < end) : (end -= 1) {
        const n = std.fmt.parseFloat(f64, t[0..end]) catch continue;
        if (std.math.isFinite(n)) return n;
    }
    return null;
}

/// Takes over what was typed. True if this is another value.
fn takeText(v: *ValueInput) bool {
    const n = parse(v.input.text()) orelse return false;
    return v.number.set(&v.group.widget, n);
}

fn typed(_: *Widget, data: ?*anyopaque) void {
    const v: *ValueInput = @ptrCast(@alignCast(data.?));
    const w = &v.group.widget;
    if (!v.takeText() and !w.when.not_changed) return;
    if (w.when.changed) return w.doCallback();
    w.flags.changed = true;
    if (w.when.release or w.when.enter_key) app.setPendingCallback(w);
}

/// What the buttons and keys do. This may call back, so do nothing after it.
fn change(v: *ValueInput, to: f64) void {
    const w = &v.group.widget;
    const different = v.number.set(w, v.number.rounded(to));
    v.showValue() catch |err| app.fail(err);
    if (!different) return;
    if (!Valuator.isHeld(w)) _ = app.cancelPendingCallback(w);
    Valuator.notify(w);
}

const Places = struct { input: Rectangle, up: Rectangle, down: Rectangle };

fn places(v: *const ValueInput) Places {
    const w = &v.group.widget;
    const r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    const width = @min(buttonWidth(r.h), @divTrunc(r.w + 3, 4));
    const half = @divTrunc(r.h, 2);
    return .{
        .input = Widget.placedIn(.init(r.x, r.y, r.w - width, r.h), r),
        .up = Widget.placedIn(.init(r.right() - width, r.y, width, half), r),
        .down = Widget.placedIn(.init(r.right() - width, r.y + half, width, r.h - half), r),
    };
}

fn buttonWidth(height: i32) i32 {
    return @divTrunc(height * 2, 3);
}

fn measure(w: *const Widget) Error!Widget.Size {
    const v = from(@constCast(w));
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    const size = try v.input.widget.measure();
    return .{ .w = size.w + buttonWidth(size.h) + 1000 - inside.w, .h = size.h + 1000 - inside.h };
}

fn layout(w: *Widget) Error!void {
    const v = from(w);
    try Widget.layoutDefault(w);
    const field = &v.input.widget;
    field.resize(v.places().input);
    try field.layout();
    field.layout_damage = .{};
}

fn partAtMouse(v: *const ValueInput) Part {
    const p = v.places();
    if (Widget.eventInside(p.up)) return .up;
    return if (Widget.eventInside(p.down)) .down else .nothing;
}

fn handle(w: *Widget, e: Event) bool {
    const v = from(w);
    const part = v.partAtMouse();
    switch (e) {
        .enter, .move => {
            if (e == .enter or part != v.below_mouse) w.redrawHighlight();
            v.below_mouse = part;
            if (part != .nothing) return Widget.handleDefault(w, e);
        },
        .shortcut => if (w.reallyVisible() and w.testShortcut() and v.input.widget.takeFocus()) {
            v.input.select(v.input.text().len, 0);
            return true;
        },
        .push => if (part != .nothing) {
            v.press(part);
            return true;
        },
        .drag => {
            v.press(part);
            return true;
        },
        .timeout => {
            if (!w.isPushed() or v.pushed == .nothing) {
                v.pushed = .nothing;
                return true;
            }
            w.repeatTimeout(0.1) catch |err| app.fail(err);
            v.advance(if (v.pushed == .up) 1 else -1);
            return true;
        },
        .release => {
            if (w.isPushed()) return true;
            v.pushed = .nothing;
            w.removeTimeout();
            w.redrawFor(.{ .highlight = true });
            if (w.when.release and (v.number.value != v.number.previous or w.when.not_changed)) {
                // This also tells about what was typed before.
                _ = app.cancelPendingCallback(w);
            }
            v.number.released(w);
            return true;
        },
        .hide => {
            v.pushed = .nothing;
            w.removeTimeout();
        },
        .key => switch (app.current.key) {
            .up, .down => |key| {
                v.begin();
                v.advance(if (key == .up) 1 else -1);
                return true;
            },
            .enter, .keypad_enter => if (w.when.enter_key) {
                v.input.select(v.input.text().len, 0);
                if (app.cancelPendingCallback(w) or w.when.not_changed) w.doCallback();
                return true;
            },
            else => {},
        },
        // Scrolling past it should not change it.
        .mouse_wheel => if (v.input.widget.isFocused() and app.current.dy != 0) {
            _ = v.takeText();
            v.change(v.number.wheelTarget(-app.current.dy * v.lineNow()));
            return true;
        },
        else => {},
    }
    return Group.handleWidget(w, e);
}

/// The text may be newer than the value.
fn begin(v: *ValueInput) void {
    _ = v.takeText();
    v.number.begin();
}

fn press(v: *ValueInput, part: Part) void {
    if (part == v.pushed) return;
    const w = &v.group.widget;
    if (!w.isPushed()) v.begin();
    w.removeTimeout();
    v.pushed = part;
    v.below_mouse = part;
    w.redrawFor(.{ .highlight = true });
    if (part == .nothing) return;
    w.addTimeout(0.5) catch |err| app.fail(err);
    v.advance(if (part == .up) 1 else -1);
}

/// This may call back, so do nothing after it.
fn advance(v: *ValueInput, lines: f64) void {
    v.change(v.number.value + lines * v.lineNow());
}

fn lineNow(v: *const ValueInput) f64 {
    const m = app.current.modifiers;
    const line = v.number.line();
    return if (m.shift or m.alt or m.meta) line * 10 else if (m.ctrl) line / 10 else line;
}

fn draw(w: *Widget, c: *Canvas) Error!void {
    const v = from(w);
    const p = v.places();
    const all = w.damage.all or w.damage.expose;
    if (w.damage.own()) {
        const saved = w.flags;
        w.flags.highlight = false;
        defer w.flags = saved;
        if (all) try w.drawBox(c);
        const lit = if (w.isPushed()) v.pushed else v.below_mouse;
        for ([_]Part{ .up, .down }, [_]Rectangle{ p.up, p.down }) |part, r| {
            var flags = saved.without(.{ .highlight = true, .focused = true }).with(.{ .output = true });
            flags.pushed = w.isPushed() and v.pushed == part;
            flags.highlight = saved.highlight and lit == part;
            c.setStyle(w.style, flags);
            const box = w.style.get(.button_box);
            try box.draw(c, r);
            try items.drawArrow(c, box.inset(flags, r), if (part == .up) .up else .down);
        }
    }
    const field = &v.input.widget;
    if (all) field.damage = .{ .all = true, .expose = true };
    if (field.damage.any()) try Group.drawChild(field, c);
}

test parse {
    const expectEqual = std.testing.expectEqual;
    try expectEqual(12.5, parse(" 12.5 m"));
    try expectEqual(1, parse("1e"));
    try expectEqual(-0.5, parse("-.5"));
    try expectEqual(null, parse("-"));
    try expectEqual(null, parse(""));
}
