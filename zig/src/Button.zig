// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Calls back when clicked. As a .toggle or .radio it also stays on.

const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Button = @This();

pub var default_style: Style = .{ .parent = &Style.default };

widget: Widget,
state_before_push: bool = false,

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy };

pub fn create(group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*Button {
    const b = try app.gpa.create(Button);
    b.* = .{ .widget = .{ .vtable = &vtable, .rect = rect, .label = label, .style = &default_style } };
    errdefer b.widget.destroy();
    try group.add(&b.widget);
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
    return w.withPadding(try w.measureLabel(), w.style.box orelse w.style.get(.button_box));
}

pub fn value(b: *const Button) bool {
    return b.widget.flags.state;
}

// A callback on release or for a key may destroy the button, so nothing here
// touches it after one. With when.changed it must not: that calls back while
// the button is still pushed.
fn handle(w: *Widget, e: Event) bool {
    const b = from(w);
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
            if (!w.testShortcut()) return false;
            execute(w);
            return true;
        },
        else => return false,
    }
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
    // The ordinary settings of a widget act on the button parts here.
    var style = w.style.*;
    if (style.color) |v| style.button_color = v;
    if (style.box) |v| style.button_box = v;
    if (style.label_color) |v| style.text_color = v;

    const box = style.get(.button_box);
    var flags = w.flags;
    flags.output = true;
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
    try w.drawLabelIn(c, box.inset(flags, r), flags);
    try box.overlay(c, r);
}
