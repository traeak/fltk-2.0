// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Text that belongs to another widget, after `Label` and `LeadingLabel` of fltkl. A
//! click on it, or the letter after an & in it, does what it does to a button, and
//! other widgets get the focus. It shows the tooltip of the widget, and is gray while
//! that is inactive.
//!
//! The own label of a widget is simpler, but it is always next to the widget.

const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Button = @import("Button.zig");
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Tooltip = @import("Tooltip.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Label = @This();

pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.none.symbol };

widget: Widget,
/// Null when that is gone.
target: ?*Widget,
/// All labels, so that they notice what happens to the targets.
next: ?*Label = null,

var first: ?*Label = null;

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .destroy = destroy };

pub fn create(group: *Group, text: []const u8, target: *Widget) Widget.Error!*Label {
    const l = try app.gpa.create(Label);
    l.* = .{ .target = target, .next = first, .widget = .{
        .vtable = &vtable,
        .rect = .{},
        .label = text,
        .style = &default_style,
        .flags = .{ .align_left = true, .align_inside = true },
    } };
    first = l;
    errdefer l.widget.destroy();
    try group.add(&l.widget);
    return l;
}

/// At the right side of its room, for a label in front of the widget.
pub fn createLeading(group: *Group, text: []const u8, target: *Widget) Widget.Error!*Label {
    const l = try create(group, text, target);
    l.widget.flags.align_left = false;
    l.widget.flags.align_right = true;
    return l;
}

fn from(w: *Widget) *Label {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const l = from(w);
    var link = &first;
    while (link.*) |other| : (link = &other.next) if (other == l) {
        link.* = l.next;
        break;
    };
    w.deinit();
    app.gpa.destroy(l);
}

/// For Widget.zig: this one is going away.
pub fn forget(w: *const Widget) void {
    var label = first;
    while (label) |l| : (label = l.next) if (l.target == w) {
        l.target = null;
        l.widget.redraw();
    };
}

/// For Widget.zig: this one, and what is in it, was activated or deactivated.
pub fn activeChanged(w: *const Widget) void {
    var label = first;
    while (label) |l| : (label = l.next) if (w.containsOptional(l.target)) l.widget.redraw();
}

/// As if the user had clicked on the widget. It may call back, so do nothing after.
fn use(l: *Label) void {
    const target = l.target orelse return;
    if (!target.reallyActive() or !target.reallyVisible()) return;
    if (Button.of(target)) |b| return b.click();
    _ = target.takeFocus();
}

fn handle(w: *Widget, e: Event) bool {
    const l = from(w);
    switch (e) {
        .enter, .move => {
            app.setBelowMouse(w);
            if (l.target) |t| if (w.tooltip.len == 0 and 0 < t.tooltip.len)
                Tooltip.enter(w, .sized(w.rect.w, w.rect.h), t.tooltip);
            return true;
        },
        .push, .drag => return true,
        .release => {
            if (Widget.eventInside(.sized(w.rect.w, w.rect.h))) l.use();
            return true;
        },
        .shortcut => {
            if (!w.testShortcut()) return false;
            l.use();
            return true;
        },
        else => return Widget.handleDefault(w, e),
    }
}

fn draw(w: *Widget, c: *Canvas) Widget.Error!void {
    const l = from(w);
    var flags = w.flags.without(.{ .highlight = true });
    if (l.target) |t| if (!t.reallyActive()) {
        flags.inactive_r = true;
    };
    const all: Rectangle = .sized(w.rect.w, w.rect.h);
    const box = w.style.get(.box);
    if (!box.fills_rectangle) try w.drawBackground(c);
    c.setStyle(w.style, flags);
    try box.draw(c, all);
    c.setStyle(w.style, flags.with(.{ .output = true }));
    try w.drawLabelIn(c, box.inset(flags, all), flags);
}
