// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A bar with buttons or other widgets, that the user can close and open again
//! with a small strip at its beginning. While it is closed only a thin bar with
//! the label is there, or for an upright one a tooltip with it.
//!
//! In a PackedGroup it can be at any side; elsewhere set "Widget.side" to .left
//! or .right for a bar that goes from the top to the bottom. Place the children
//! with Group.setLayout, or by coordinates that leave room for the strip.

const app = @import("app.zig");
const Canvas = @import("Canvas.zig");
const Event = @import("event.zig").Event;
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const items = @import("items.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const BarGroup = @This();

const Error = Widget.Error;

pub var default_style: Style = .{
    .parent = &Style.default,
    .box = &boxes.thin_up.symbol,
    .button_box = &boxes.flat.symbol,
    .color = .gray75,
    .label_size = 10,
};

group: Group,
/// Change it with setOpen().
is_open: bool = true,
/// The width of the strip, and how thick the bar is while it is closed.
strip: i32 = 14,
/// How thick it was before it was closed.
open_size: i32 = 0,
/// What it was created with, for children that are placed by coordinates.
made_for: Widget.Size,
pushed: bool = false,
hovered: bool = false,

const vtable: Widget.VTable = .{
    .draw = draw,
    .handle = handle,
    .layout = layout,
    .measure = measure,
    .destroy = destroy,
};

/// Calls back after the user has opened or closed it.
pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*BarGroup {
    const b = try app.gpa.create(BarGroup);
    b.* = .{ .group = .init(&vtable, rect, label), .made_for = .{ .w = rect.w, .h = rect.h } };
    const w = &b.group.widget;
    b.group.resizable = .none;
    w.style = &default_style;
    w.flags = .{ .tab_to_focus = true, .align_inside = true, .align_left = true };
    errdefer w.destroy();
    try parent.add(w);
    return b;
}

fn from(w: *Widget) *BarGroup {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const b = from(w);
    b.group.deinit();
    app.gpa.destroy(b);
}

/// Does not call back. True if this changed anything.
pub fn setOpen(b: *BarGroup, on: bool) bool {
    if (on == b.is_open) return false;
    const w = &b.group.widget;
    const across = w.side.isHorizontal();
    if (!on) {
        // Nobody could see where the focus is.
        if (w.containsOptional(app.focus())) w.throwFocus();
        b.open_size = if (across) w.rect.h else w.rect.w;
    }
    b.is_open = on;
    // There is no room for the label of an upright one.
    if (!across and !on and w.tooltip.len == 0) w.tooltip = w.label else if (on and w.tooltip.ptr == w.label.ptr) w.tooltip = "";
    const size = if (on) b.open_size else b.strip;
    w.resize(.init(w.rect.x, w.rect.y, if (across) w.rect.w else size, if (across) size else w.rect.h));
    if (on) b.group.forgetSizes();
    // Otherwise it would get its old size back the next time.
    if (w.parent) |p| p.forgetSizes();
    w.relayout();
    w.redraw();
    return true;
}

fn stripArea(b: *const BarGroup) Rectangle {
    const w = &b.group.widget;
    const all: Rectangle = .sized(w.rect.w, w.rect.h);
    if (!b.is_open) return all;
    return if (w.side.isHorizontal()) Widget.placedIn(.sized(b.strip, all.h), all) else .sized(all.w, b.strip);
}

fn measure(w: *const Widget) Error!Widget.Size {
    const g: *const Group = @alignCast(@fieldParentPtr("widget", w));
    const b: *const BarGroup = @alignCast(@fieldParentPtr("group", g));
    const across = w.side.isHorizontal();
    var size = b.made_for;
    if (g.kept_layout != null) {
        size = try Group.measureWidget(w);
        if (across) size.w += b.strip else size.h += b.strip;
    }
    if (!b.is_open) {
        if (across) size.h = b.strip else size.w = b.strip;
    }
    return size;
}

fn layout(w: *Widget) Error!void {
    const b = from(w);
    // The children wait where they are.
    if (!b.is_open) return Widget.layoutDefault(w);
    var r = w.style.get(.box).inset(.{}, .sized(w.rect.w, w.rect.h));
    if (w.side.isHorizontal()) {
        const inside = r;
        r.setLeft(r.x + b.strip);
        r = Widget.placedIn(r, inside);
    } else r.setTop(r.y + b.strip);
    try b.group.layoutIn(r);
}

fn draw(w: *Widget, c: *Canvas) Error!void {
    const b = from(w);
    const own = w.damage.own();
    const across = w.side.isHorizontal();
    if (b.is_open) {
        const label = w.label;
        w.label = "";
        defer w.label = label;
        try Group.drawWidget(w, c);
    } else if (own) {
        w.flags.highlight = false;
        try w.drawBox(c);
    }
    if (!own) return;

    const box = w.style.get(.box);
    const inside = box.inset(.{}, .sized(w.rect.w, w.rect.h));
    c.setStyle(w.style, .{ .output = true, .pushed = b.pushed, .highlight = b.hovered });
    const area = b.stripArea().intersect(inside);
    if (b.is_open or b.pushed or b.hovered) try w.style.get(.button_box).draw(c, area);
    const arrow: Rectangle = if (across) Widget.placedIn(.init(area.x, area.y, @min(area.w, b.strip), area.h), area) else .init(area.x, area.y, area.w, @min(area.h, b.strip));
    try items.drawArrow(c, arrow, if (b.is_open) .down else if (app.right_to_left) .left else .right);
    // There is no room for it beside the arrow of a narrow bar.
    if (b.is_open or !across) return;
    c.setStyle(w.style, w.flags.with(.{ .output = true }));
    var text = inside;
    if (app.right_to_left) text.setRight(arrow.x) else text.setLeft(arrow.right());
    try w.drawLabelIn(c, text, w.flags);
}

fn setState(b: *BarGroup, pushed: bool, hovered: bool) void {
    if (pushed == b.pushed and hovered == b.hovered) return;
    b.pushed = pushed;
    b.hovered = hovered;
    b.group.widget.redrawFor(.{ .highlight = true });
}

fn handle(w: *Widget, e: Event) bool {
    const b = from(w);
    const inside = Widget.eventInside(b.stripArea());
    switch (e) {
        .enter, .move => {
            b.setState(false, inside);
            if (inside) {
                app.setBelowMouse(w);
                return true;
            }
        },
        .leave => b.setState(false, false),
        .push => if (inside) {
            b.setState(true, true);
            return true;
        },
        .drag => {
            b.setState(inside, inside);
            return true;
        },
        .release => {
            if (w.isPushed()) return true;
            const was_pushed = b.pushed;
            b.setState(false, inside);
            if (!was_pushed) return true;
            _ = b.setOpen(!b.is_open);
            w.doCallback();
            return true;
        },
        .shortcut => {
            const used = Group.handleWidget(w, e);
            // Shortcuts work while it is closed, too. If one went to a field
            // then the user has to see that. The bar may be gone if not.
            if (used and w.containsOptional(app.focus())) _ = b.setOpen(true);
            return used;
        },
        .show, .hide, .activate, .deactivate => {},
        else => if (!b.is_open) return false,
    }
    return if (b.is_open or e == .show or e == .hide or e == .activate or e == .deactivate) Group.handleWidget(w, e) else false;
}
