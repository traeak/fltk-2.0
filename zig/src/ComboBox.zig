// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A field for typing, with a list of things to choose instead. The arrow, or
//! the up and down keys, open the list.

const std = @import("std");
const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Input = @import("Input.zig");
const Item = @import("items.zig").Item;
const Menu = @import("Menu.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const items = @import("items.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const ComboBox = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default };
pub var input_style: Style = .{ .parent = &Style.default, .box = &boxes.flat.symbol };

group: Group,
input: *Input,
/// Has the list. More can be added to it than with add(), such as submenus.
/// The label of an item is the text that it puts into the field.
menu: *Menu,

const vtable: Widget.VTable = .{
    .draw = draw,
    .handle = handle,
    .measure = measure,
    .layout = layout,
    .destroy = destroy,
    .prefers_focus = true,
};

/// The label goes to the left of it. This calls back when something was chosen,
/// and for what is typed as an Input does.
pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*ComboBox {
    const b = try app.gpa.create(ComboBox);
    b.* = .{ .group = .init(&vtable, rect, label), .input = undefined, .menu = undefined };
    const w = &b.group.widget;
    w.style = &default_style;
    w.flags = .{ .align_left = true, .tab_to_focus = true };
    errdefer w.destroy();
    b.input = try .create(&b.group, .{}, "");
    b.input.widget.style = &input_style;
    b.input.widget.when = .{ .changed = true };
    b.input.widget.setCallback(typed, b);
    b.menu = try .create(.button, &b.group, .{}, "");
    b.menu.drops_down = true;
    b.menu.widget().flags = .{};
    b.menu.widget().setCallback(picked, b);
    try parent.add(w);
    return b;
}

fn from(w: *Widget) *ComboBox {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const b = from(w);
    b.group.deinit();
    app.gpa.destroy(b);
}

/// Adds a text to the end of the list. Copies it.
pub fn add(b: *ComboBox, new: []const u8) Error!void {
    const i: *Item = try .create(&b.menu.group, "", null);
    errdefer i.widget.destroy();
    i.widget.flags.raw_label = true;
    try i.widget.copyLabel(new);
}

/// Removes the whole list. The text stays.
pub fn clear(b: *ComboBox) void {
    b.menu.group.clear();
}

/// Valid until the next change.
pub fn text(b: *const ComboBox) []const u8 {
    return b.input.text();
}

/// Does not call back. It does not have to be in the list.
pub fn setText(b: *ComboBox, new: []const u8) Error!void {
    _ = app.cancelPendingCallback(&b.group.widget);
    try b.input.setText(new);
}

/// Where the text is in the list, not looking into submenus. Null if the user
/// typed something else.
pub fn value(b: *const ComboBox) ?usize {
    const all = b.menu.group.children.items;
    // There may be several of them.
    if (b.menu.value()) |i| if (std.mem.eql(u8, all[i].label, b.text())) return i;
    return for (all, 0..) |w, i| {
        if (w.takesEvents() and w.asGroup() == null and std.mem.eql(u8, w.label, b.text())) break i;
    } else null;
}

/// Shows what is at this place in the list, or nothing. Does not call back.
pub fn setValue(b: *ComboBox, index: ?usize) Error!void {
    const all = b.menu.group.children.items;
    b.menu.group.focus_index = index;
    try b.setText(if (index) |i| if (i < all.len) all[i].label else "" else "");
}

fn typed(_: *Widget, data: ?*anyopaque) void {
    const b: *ComboBox = @ptrCast(@alignCast(data.?));
    b.notify();
}

fn picked(_: *Widget, data: ?*anyopaque) void {
    const b: *ComboBox = @ptrCast(@alignCast(data.?));
    const item = b.menu.item orelse return;
    b.setText(item.label) catch |err| return app.fail(err);
    b.input.select(b.text().len, 0);
    const w = &b.group.widget;
    w.flags.changed = true;
    if (@as(u8, @bitCast(w.when)) != 0) w.doCallback();
}

/// This may call back, so do nothing after it.
fn notify(b: *ComboBox) void {
    const w = &b.group.widget;
    w.flags.changed = true;
    if (w.when.changed) return w.doCallback();
    if (w.when.release or w.when.enter_key) app.setPendingCallback(w);
}

/// Waits until something is chosen. This may call back, so do nothing after it.
fn openList(b: *ComboBox, backwards: bool) void {
    const n = b.menu.group.children.items.len;
    if (n == 0) return;
    _ = b.input.widget.takeFocus();
    // Leaving another field may have called back.
    if (!b.input.widget.isFocused()) return;
    b.menu.group.focus_index = b.value();
    if (b.menu.group.focus_index == null and app.current.buttons == 0) b.menu.group.focus_index = if (backwards) n - 1 else 0;
    const w = &b.group.widget;
    const at = b.menu.widget().rect;
    b.menu.open(.init(-at.x, -at.y, w.rect.w, w.rect.h));
}

fn measure(w: *const Widget) Error!Widget.Size {
    const b = from(@constCast(w));
    // Its padding is enough for the box around it, too.
    var size = try b.input.widget.measure();
    for (b.menu.group.children.items) |item| if (item.visible()) {
        size.w = @max(size.w, (try items.measure(item, b.menu.widget().style)).w + 2 * Widget.padding);
    };
    return .{ .w = size.w + size.h, .h = size.h };
}

fn layout(w: *Widget) Error!void {
    const b = from(w);
    try Widget.layoutDefault(w);
    const r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    const side = @max(0, @min(r.h, r.w));
    b.input.widget.resize(Widget.placedIn(.init(r.x, r.y, r.w - side, r.h), r));
    b.menu.widget().resize(Widget.placedIn(.init(r.right() - side, r.y, side, side), r));
    try b.group.layoutChildren();
}

fn draw(w: *Widget, c: *Canvas) Error!void {
    const b = from(w);
    w.flags.highlight = false;
    const all = w.damage.own();
    if (all) try w.drawBox(c);
    for (b.group.children.items) |child| {
        if (all) child.damage = .{ .all = true, .expose = true };
        if (child.damage.any()) try Group.drawChild(child, c);
    }
}

fn handle(w: *Widget, e: Event) bool {
    const b = from(w);
    switch (e) {
        .push => if (b.menu.widget().rect.contains(app.current.x, app.current.y)) {
            b.openList(false);
            return true;
        },
        .shortcut => if (w.reallyVisible() and w.testShortcut() and b.input.widget.takeFocus()) {
            b.input.select(b.text().len, 0);
            return true;
        },
        .key => switch (app.current.key) {
            .up, .down => |key| {
                if (b.menu.group.children.items.len == 0) return Group.handleWidget(w, e);
                b.openList(key == .up);
                return true;
            },
            .enter, .keypad_enter => if (w.when.enter_key) {
                b.input.select(b.text().len, 0);
                if (app.cancelPendingCallback(w) or w.when.not_changed) w.doCallback();
                return true;
            },
            else => {},
        },
        else => {},
    }
    return Group.handleWidget(w, e);
}
