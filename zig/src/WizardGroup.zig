// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows one of its children at a time, such as the steps of an installation. The
//! program has the buttons for going on and back. Give the pages layouts, as they
//! get all of the room.

const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Group = @import("Group.zig");
const Widget = @import("Widget.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const WizardGroup = @This();

const Error = Widget.Error;

group: Group,

const vtable: Widget.VTable = .{ .draw = Group.drawWidget, .handle = handle, .measure = measure, .layout = layout, .destroy = destroy };

pub fn create(parent: *Group, rect: Rectangle) Error!*WizardGroup {
    const z = try app.gpa.create(WizardGroup);
    z.* = .{ .group = .init(&vtable, rect, "") };
    z.group.resizable = .none;
    errdefer z.group.widget.destroy();
    try parent.add(&z.group.widget);
    return z;
}

fn from(w: *Widget) *WizardGroup {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const z = from(w);
    z.group.deinit();
    app.gpa.destroy(z);
}

/// The index of the page that is shown.
pub fn value(z: *const WizardGroup) ?usize {
    const all = z.group.children.items;
    for (all, 0..) |page, i| if (page.visible()) return i;
    return if (all.len == 0) null else 0;
}

pub fn current(z: *const WizardGroup) ?*Widget {
    return z.group.children.items[z.value() orelse return null];
}

/// Does not call back. The focus goes along if it was in here.
pub fn setCurrent(z: *WizardGroup, page: *Widget) void {
    const w = &z.group.widget;
    const inside = w.containsOptional(app.focus());
    for (z.group.children.items) |other| if (other != page and other.visible()) other.hide();
    if (page.visible()) return;
    page.show();
    w.redraw();
    if (inside) _ = page.takeFocus();
}

/// Stays at the last one.
pub fn next(z: *WizardGroup) void {
    const all = z.group.children.items;
    const i = z.value() orelse return;
    if (i + 1 < all.len) z.setCurrent(all[i + 1]);
}

/// Stays at the first one.
pub fn previous(z: *WizardGroup) void {
    const i = z.value() orelse return;
    if (i > 0) z.setCurrent(z.group.children.items[i - 1]);
}

fn handle(w: *Widget, e: Event) bool {
    // Hidden buttons must not react to the enter key.
    if (e == .shortcut) return if (from(w).current()) |page| page.send(e) else false;
    return Group.handleWidget(w, e);
}

/// Has room for all pages, so that the window stays the same.
fn measure(w: *const Widget) Error!Widget.Size {
    const z = from(@constCast(w));
    var size: Widget.Size = .{ .w = 0, .h = 0 };
    for (z.group.children.items) |page| {
        const v = try page.measure();
        size = .{ .w = @max(size.w, v.w), .h = @max(size.h, v.h) };
    }
    const inside = w.style.get(.box).inset(.{}, .sized(1000, 1000));
    return .{ .w = size.w + 1000 - inside.w, .h = size.h + 1000 - inside.h };
}

fn layout(w: *Widget) Error!void {
    const z = from(w);
    try Widget.layoutDefault(w);
    // New pages are visible.
    if (z.current()) |page| z.setCurrent(page);
    const r = w.style.get(.box).inset(.{}, .sized(w.rect.w, w.rect.h));
    for (z.group.children.items) |page| page.resize(r);
    try z.group.layoutChildren();
}
