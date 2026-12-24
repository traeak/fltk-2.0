// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Calls back when clicked. As a .toggle or .radio it also stays on. Check,
//! radio, light and return buttons are buttons with a mark next to the label.

const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const items = @import("items.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Button = @This();

pub var default_style: Style = .{ .parent = &Style.default };
/// `box`, `color` and `text_color` are for the mark.
pub var check_style: Style = .{ .parent = &Style.default, .button_box = &boxes.none.symbol };
pub var radio_style: Style = .{ .parent = &Style.default, .button_box = &boxes.none.symbol, .box = &boxes.round_down.symbol };

/// The light has the selection color while it is on, and `color` if that is set
/// while it is off.
pub var light_style: Style = .{ .parent = &Style.default, .selection_color = .yellow };
/// Flat until the mouse points at it, as in toolbars.
pub var highlight_style: Style = .{ .parent = &Style.default, .box = &boxes.highlight_up.symbol, .highlight_color = .gray85 };

pub const Mark = enum { none, check, radio, light, enter };

/// In seconds.
pub const Repeat = struct { first: f64 = 0.5, next: f64 = 0.1 };

widget: Widget,
mark: Mark = .none,
state_before_push: bool = false,
/// Calls back when it is pushed, and again and again until it goes up. The
/// callback must not destroy the button at the push itself, as for when.changed.
repeats: ?Repeat = null,

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy };

pub fn create(group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*Button {
    const b = try app.gpa.create(Button);
    b.* = .{ .widget = .{ .vtable = &vtable, .rect = rect, .label = label, .style = &default_style } };
    errdefer b.widget.destroy();
    try group.add(&b.widget);
    return b;
}

/// Has a box that is checked while it is on.
pub fn createCheck(group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*Button {
    return createMarked(group, rect, label, .check);
}

/// Turns off the other radio buttons that are next to it in the group.
pub fn createRadio(group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*Button {
    return createMarked(group, rect, label, .radio);
}

/// Also reacts to the enter key, and shows that.
pub fn createReturn(group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*Button {
    const b = try createMarked(group, rect, label, .enter);
    errdefer b.widget.destroy();
    try b.widget.addShortcut(.{ .key = .enter });
    try b.widget.addShortcut(.{ .key = .keypad_enter });
    return b;
}

/// Stays on or off, and has a light that shows it.
pub fn createLight(group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*Button {
    return createMarked(group, rect, label, .light);
}

pub fn createHighlight(group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*Button {
    const b = try create(group, rect, label);
    b.widget.style = &highlight_style;
    return b;
}

/// See `repeats`.
pub fn createRepeat(group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*Button {
    const b = try create(group, rect, label);
    b.repeats = .{};
    return b;
}

fn createMarked(group: *Group, rect: Rectangle, label: []const u8, mark: Mark) Widget.Error!*Button {
    const b = try create(group, rect, label);
    b.mark = mark;
    const w = &b.widget;
    switch (mark) {
        .none, .enter => return b,
        .check => {
            w.type = .toggle;
            w.style = &check_style;
        },
        .light => {
            w.type = .toggle;
            w.style = &light_style;
        },
        .radio => {
            w.type = .radio;
            w.style = &radio_style;
        },
    }
    w.flags.align_left = true;
    w.flags.align_inside = true;
    return b;
}

fn from(w: *Widget) *Button {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const b = from(w);
    w.deinit();
    app.gpa.destroy(b);
}

fn measure(w: *const Widget) Widget.Error!Widget.Size {
    const b: *const Button = @alignCast(@fieldParentPtr("widget", w));
    var size = try w.measureLabel();
    const mark = b.markSize();
    size.w += if (b.mark == .none) 0 else mark + 3;
    if (b.mark != .none and b.mark != .enter) size.h = @max(size.h, mark);
    const box = if (b.mark != .none) w.style.get(.button_box) else w.style.box orelse w.style.get(.button_box);
    if (box != &boxes.none.symbol) return w.withPadding(size, box);
    return .{ .w = size.w + 3, .h = size.h + 4 };
}

fn markSize(b: *const Button) i32 {
    const text: i32 = @intFromFloat(b.widget.style.get(.text_size));
    return switch (b.mark) {
        .none => 0,
        .check, .radio, .light => text + 2,
        .enter => 2 * text,
    };
}

pub fn value(b: *const Button) bool {
    return b.widget.flags.state;
}

// A callback on release or for a key may destroy the button, so nothing here
// touches it after one. With when.changed it must not: that calls back while
// the button is still pushed.
fn handle(w: *Widget, e: Event) bool {
    const b = from(w);
    if (b.repeats) |r| if (b.handleRepeat(r, e)) return true;
    switch (e) {
        .enter, .leave => {
            w.redrawHighlight();
            if (e == .enter) app.setBelowMouse(w);
            return true;
        },
        .move => {
            app.setBelowMouse(w);
            return true;
        },
        .push, .drag => {
            if (e == .push) {
                if (w.isPushed()) return true;
                b.state_before_push = w.flags.state;
                w.flags.pushed = false;
            }
            const inside = Widget.eventInside(.sized(w.rect.w, w.rect.h));
            if (inside != w.flags.pushed) {
                w.flags.pushed = inside;
                w.redrawFor(.{ .value = true });
            }
            if (w.when.changed and w.setState(b.state_before_push != inside)) w.doCallback();
            return true;
        },
        .release => {
            if (!w.flags.pushed) return true;
            w.flags.pushed = false;
            w.redrawFor(.{ .value = true });
            switch (w.type) {
                .radio => w.setOnly(),
                .toggle => _ = w.setState(!b.state_before_push),
                .normal, .hidden => {
                    _ = w.setState(b.state_before_push);
                    if (w.when.changed) {
                        w.doCallback();
                        return true;
                    }
                },
            }
            if (w.when.release) w.doCallback() else w.flags.changed = true;
            return true;
        },
        .focus => {
            w.redrawFor(.{ .value = true });
            return true;
        },
        .unfocus => {
            w.redrawFor(.{ .highlight = true });
            return true;
        },
        .key => switch (app.current.key) {
            .space, .enter, .keypad_enter => {
                execute(w);
                return true;
            },
            else => return false,
        },
        .shortcut => {
            // The enter key of a return button does not replace its letter.
            if (!w.testShortcut() and !(b.mark == .enter and w.testLabelShortcut())) return false;
            execute(w);
            return true;
        },
        else => return false,
    }
}

fn handleRepeat(b: *Button, times: Repeat, e: Event) bool {
    const w = &b.widget;
    const down = switch (e) {
        .push, .drag => Widget.eventInside(.sized(w.rect.w, w.rect.h)),
        .release => w.isPushed() and w.flags.pushed,
        .hide, .deactivate => false,
        .timeout => {
            // Something else may have taken the mouse.
            if (!w.flags.pushed or !w.isPushed()) {
                b.setDown(false);
                return true;
            }
            w.repeatTimeout(times.next) catch |err| app.fail(err);
            w.doCallback();
            return true;
        },
        else => return false,
    };
    if (e == .push and w.isPushed()) return true;
    const starts = down and !w.flags.pushed;
    b.setDown(down);
    if (starts) {
        w.addTimeout(times.first) catch |err| app.fail(err);
        w.doCallback();
    }
    return true;
}

fn setDown(b: *Button, down: bool) void {
    const w = &b.widget;
    if (w.flags.pushed == down) return;
    w.flags.pushed = down;
    if (!down) w.removeTimeout();
    w.redrawFor(.{ .value = true });
}

/// If the widget is a button.
pub fn of(w: *Widget) ?*Button {
    return if (w.vtable == &vtable) from(w) else null;
}

/// As if the user had clicked on it. It may call back, so do nothing after.
pub fn click(b: *Button) void {
    execute(&b.widget);
}

fn execute(w: *Widget) void {
    const changed = switch (w.type) {
        .radio => !w.flags.state,
        .toggle => true,
        .normal, .hidden => false,
    };
    if (w.type == .radio) w.setOnly();
    if (w.type == .toggle) _ = w.setState(!w.flags.state);
    if (w.when.release or (changed and w.when.changed)) return w.doCallback();
    if (changed) w.flags.changed = true;
}

fn draw(w: *Widget, c: *Canvas) Widget.Error!void {
    if (w.type == .hidden) return;
    const b = from(w);
    var style = w.style.*;
    if (b.mark == .none) {
        // The ordinary settings of a widget act on the button parts here.
        if (style.color) |v| style.button_color = v;
        if (style.box) |v| style.button_box = v;
        if (style.label_color) |v| style.text_color = v;
    }

    const box = style.get(.button_box);
    var flags = w.flags;
    flags.output = true;
    if (b.mark != .none) flags.state = false;
    const r: Rectangle = .sized(w.rect.w, w.rect.h);
    c.setStyle(&style, flags);
    if (box == &boxes.none.symbol) {
        if (flags.highlight and style.get(.highlight_color) != .none) {
            const fg = c.color;
            c.color = c.background;
            c.fillRect(r);
            c.color = fg;
        } else {
            try w.drawBackground(c);
        }
    } else if (!box.fills_rectangle) {
        try w.drawBackground(c);
    }
    // Drawing the background changes these.
    c.setStyle(&style, flags);
    if (flags.state) if (style.selection_color) |selection| {
        c.background = selection;
        c.color = style.get(.selection_text_color).contrast(selection);
    };
    try box.draw(c, r);
    const inside = box.inset(flags, r);
    var text = inside;
    if (b.mark != .none) {
        const size = b.markSize();
        const y = text.y + ((text.h - size) >> 1);
        if (b.mark == .enter) {
            text.w -= size + 3;
            drawEnter(c, Widget.placedIn(.init(text.right(), y, size, size), inside));
        } else {
            try b.drawMark(c, Widget.placedIn(.init(text.x + 3, y, size, size), inside));
            text.setLeft(text.x + size + 3);
        }
        text = Widget.placedIn(text, inside);
        c.setStyle(&style, flags);
    }
    try w.drawLabelIn(c, text, flags);
    try box.overlay(c, r);
}

fn drawMark(b: *const Button, c: *Canvas, r: Rectangle) Widget.Error!void {
    const w = &b.widget;
    c.setStyle(w.style, w.flags.without(.{ .highlight = true, .output = true }));
    if (w.flags.state) if (w.style.selection_color) |selection| {
        c.background = selection;
        c.color = w.style.get(.selection_text_color).contrast(selection);
    };
    if (b.mark == .light) {
        // Only the border if there is no color for it.
        c.flags = .{ .invisible = !w.flags.state and w.style.color == null, .inactive_r = w.flags.inactive_r };
        const wide = @divTrunc(r.w, 2) + 1;
        return boxes.thin_down.symbol.draw(c, .init(r.x + ((r.w - wide) >> 1), r.y, wide, r.h));
    }
    if (w.flags.pushed) c.background = .gray50;
    const box = w.style.get(.box);
    if (b.mark == .radio) return items.drawRadioIn(c, r, w.flags.state, box);
    try items.drawCheckIn(c, r, w.flags.state, box);
}

/// The bent arrow that is on the key.
fn drawEnter(c: *Canvas, r: Rectangle) void {
    const size = @min(r.w, r.h);
    const d = @max(3, @divTrunc(size + 2, 4));
    const t = @max(1, @divTrunc(size + 9, 12));
    const x0 = r.x + ((r.w - 2 * d - 2 * t - 1) >> 1);
    const x1 = x0 + d;
    const x2 = x1 + d + 2 * t;
    const y = r.centerY();
    c.color = .gray99;
    c.drawLine(x0, y, x1, y + d);
    c.drawLine(x1, y + d, x1, y + t);
    c.drawLine(x1, y + t, x2, y + t);
    c.drawLine(x2, y + t, x2, y - d);
    c.drawLine(x1, y - t, x1, y - d);
    c.color = .gray00;
    c.drawLine(x0, y, x1, y - d);
    c.color = .gray33;
    c.drawLine(x1 + 1, y - t, x1 + d, y - t);
    c.drawLine(x1 + d, y - t, x1 + d, y - d);
    c.drawLine(x1 + d, y - d, x2, y - d);
}
