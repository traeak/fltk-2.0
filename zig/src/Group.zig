// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A widget with others inside. It owns them.

const std = @import("std");
const app = @import("app.zig");
const event = @import("event.zig");
const Event = event.Event;
const Canvas = @import("Canvas.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const layouts = @import("Layout.zig");
const Group = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.none.symbol, .color = .gray75 };

/// How the places of the children follow from the original ones.
pub const Growth = struct {
    h: Axis,
    v: Axis,

    pub fn apply(g: Growth, o: Rectangle) Rectangle {
        const x = g.h.move(o.x);
        const y = g.v.move(o.y);
        return .init(x, y, g.h.move(o.right()) - x, g.v.move(o.bottom()) - y);
    }
};

pub const Resizable = union(enum) {
    /// Children keep their places when the group changes size.
    none,
    /// All children grow along with the group.
    all,
    /// Only this child grows, and what is beside or below it.
    child: *Widget,
};

widget: Widget,
children: std.ArrayList(*Widget) = .empty,
/// Where the focus was last.
focus_index: ?usize = null,
resizable: Resizable = .all,
/// For groups without a layout that place their children themselves, from right to left if
/// app.right_to_left is set. Then the arrow keys go the other way, too.
mirrors: bool = false,
/// From setLayout. Then `resizable` is not used.
kept_layout: ?layouts.Kept = null,
/// What layout() works from, so that shrinking and growing again restores
/// the original places. Empty until the first change of size.
original: std.ArrayList(Rectangle) = .empty,
original_size: Rectangle,

const vtable: Widget.VTable = .{
    .measure = measureWidget,
    .draw = drawWidget,
    .handle = handleWidget,
    .layout = layoutWidget,
    .destroy = destroy,
};

pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*Group {
    const g = try app.gpa.create(Group);
    g.* = .init(&vtable, rect, label);
    errdefer g.widget.destroy();
    try parent.add(&g.widget);
    return g;
}

/// For structs that embed a group. They have their own vtable.
pub fn init(own_vtable: *const Widget.VTable, rect: Rectangle, label: []const u8) Group {
    return .{
        .widget = .{
            .vtable = own_vtable,
            .rect = rect,
            .kind = .group,
            .label = label,
            .style = &default_style,
            .flags = .{ .tab_to_focus = true, .align_top = true },
        },
        .original_size = .sized(rect.w, rect.h),
    };
}

fn destroy(w: *Widget) void {
    const g = w.asGroup().?;
    g.deinit();
    app.gpa.destroy(g);
}

/// For structs that embed a group. Also ends the widget.
pub fn deinit(g: *Group) void {
    g.clear();
    g.dropLayout();
    g.children.deinit(app.gpa);
    g.original.deinit(app.gpa);
    g.widget.deinit();
}

/// Places the children by their sizes from now on, see Layout.zig. Those that
/// are not in the group yet are moved to it. Their order becomes the one that
/// the tab key follows. Children that are not mentioned stay where they are.
pub fn setLayout(g: *Group, layout: layouts.Layout, options: layouts.Options) Error!void {
    var new: layouts.Kept = try .init(layout, options);
    errdefer new.arena.deinit();
    try layouts.each(layout, g, adopt);
    const focused = if (g.focus_index) |i| if (i < g.children.items.len) g.children.items[i] else null else null;
    var order: Order = .{ .group = g };
    try layouts.each(layout, &order, Order.put);
    if (focused) |w| g.focus_index = g.find(w);
    g.original.clearRetainingCapacity();
    g.dropLayout();
    g.kept_layout = new;
    g.widget.relayout();
}

fn dropLayout(g: *Group) void {
    if (g.kept_layout) |*k| k.arena.deinit();
    g.kept_layout = null;
}

fn adopt(g: *Group, w: *Widget) Error!void {
    if (w.parent != g) try g.add(w);
}

const Order = struct {
    group: *Group,
    next: usize = 0,

    fn put(o: *Order, w: *Widget) Error!void {
        const all = o.group.children.items;
        const i = std.mem.indexOfScalar(*Widget, all, w).?;
        if (i < o.next) return;
        std.mem.copyBackwards(*Widget, all[o.next + 1 .. i + 1], all[o.next..i]);
        all[o.next] = w;
        o.next += 1;
    }
};

/// Hides all children but this one.
pub fn showOnly(g: *Group, w: *Widget) void {
    for (g.children.items) |child| if (child != w) child.hide();
    w.show();
}

pub fn measureWidget(w: *const Widget) Error!Widget.Size {
    const g: *const Group = @alignCast(@fieldParentPtr("widget", w));
    const k = g.kept_layout orelse return .{ .w = g.original_size.w, .h = g.original_size.h };
    const size = try k.measure();
    const inside = w.style.get(.box).inset(.{}, .sized(1000, 1000));
    return .{ .w = size.w + 1000 - inside.w, .h = size.h + 1000 - inside.h };
}

/// Destroys all children.
pub fn clear(g: *Group) void {
    while (0 < g.children.items.len) g.children.items[g.children.items.len - 1].destroy();
}

// Children

pub fn add(g: *Group, w: *Widget) Error!void {
    try g.insert(w, g.children.items.len);
}

/// Takes the widget away from the group it was in.
pub fn insert(g: *Group, w: *Widget, index: usize) Error!void {
    try g.children.ensureUnusedCapacity(app.gpa, 1);
    var at = index;
    if (w.parent) |old| {
        if (old == g and g.find(w).? < index) at -= 1;
        old.remove(w);
    }
    // The index may have been set before there was a child for it.
    if (g.focus_index) |*i| {
        if (at <= i.* and i.* < g.children.items.len) i.* += 1;
    }
    g.children.insertAssumeCapacity(at, w);
    w.parent = g;
    const active = g.widget.reallyActive() and !w.flags.inactive;
    if (active and w.flags.inactive_r) {
        w.flags.inactive_r = false;
        _ = w.handle(.activate);
    } else if (!active and !w.flags.inactive_r) {
        w.flags.inactive_r = true;
        _ = w.handle(.deactivate);
    }
    if (w.reallyVisible()) _ = w.handle(.show);
    g.forgetSizes();
    w.redraw();
}

/// The caller owns the widget afterwards.
pub fn remove(g: *Group, w: *Widget) void {
    const i = std.mem.indexOfScalar(*Widget, g.children.items, w) orelse return;
    if (w.reallyVisible()) g.widget.redrawBehind();
    app.forget(w);
    _ = g.children.orderedRemove(i);
    w.parent = null;
    if (g.kept_layout) |*k| k.forget(w);
    if (g.focus_index) |f| {
        if (f == i) g.focus_index = null else if (i < f) g.focus_index = f - 1;
    }
    switch (g.resizable) {
        .child => |c| if (c == w) {
            g.resizable = .none;
        },
        else => {},
    }
    g.forgetSizes();
}

/// The index of the child that is or contains the widget.
pub fn find(g: *const Group, widget: ?*const Widget) ?usize {
    var w = widget orelse return null;
    while (w.parent != g) w = w.parentWidget() orelse return null;
    return std.mem.indexOfScalar(*Widget, g.children.items, @constCast(w));
}

// Layout

/// Lays out those that need it, after the group has placed them.
pub fn layoutChildren(g: *Group) Error!void {
    for (g.children.items) |child| {
        const why = child.layout_damage;
        if (!why.any()) continue;
        if (why.x or why.y or why.w or why.h) g.widget.redraw();
        try child.layout();
        child.layout_damage = .{};
    }
}

/// Call this after moving children, so that they are not moved back.
pub fn forgetSizes(g: *Group) void {
    g.original.clearRetainingCapacity();
    g.original_size = .sized(g.widget.rect.w, g.widget.rect.h);
    g.widget.relayout();
}

fn rememberSizes(g: *Group) Error!void {
    if (g.original.items.len == g.children.items.len) return;
    g.original.clearRetainingCapacity();
    try g.original.ensureTotalCapacity(app.gpa, g.children.items.len);
    for (g.children.items) |w| g.original.appendAssumeCapacity(w.rect);
}

const Axis = struct {
    /// The part of the group that takes up the change, before it.
    start: i32,
    end: i32,
    change: i32,

    fn move(a: Axis, v: i32) i32 {
        if (a.end <= v) return v + a.change;
        if (v <= a.start) return v;
        return v + @as(i32, @intCast(@divTrunc(@as(i64, a.change) * (v - a.start), a.end - a.start)));
    }
};

/// For layout(), before growth().
pub fn noteSize(g: *Group, why: Widget.LayoutDamage) void {
    if (0 < g.original.items.len) return;
    // Until something is remembered, a dimension that did not change is the
    // one that the children were made for.
    if (!why.w) g.original_size.w = g.widget.rect.w;
    if (!why.h) g.original_size.h = g.widget.rect.h;
}

/// Remembers the places of the children if that was not done yet.
pub fn growth(g: *Group) Error!Growth {
    try g.rememberSizes();
    const all = g.original_size;
    var grows = all;
    switch (g.resizable) {
        .all => {},
        // Only what reaches to the end.
        .none => grows = .init(all.right(), all.bottom(), 0, 0),
        .child => |c| if (g.find(c)) |i| {
            grows = grows.intersect(g.original.items[i]);
        },
    }
    const r = g.widget.rect;
    return .{
        .h = .{ .start = grows.x, .end = grows.right(), .change = r.w - all.w },
        .v = .{ .start = grows.y, .end = grows.bottom(), .change = r.h - all.h },
    };
}

pub fn layoutWidget(w: *Widget) Error!void {
    try w.asGroup().?.layoutIn(w.style.get(.box).inset(.{}, .sized(w.rect.w, w.rect.h)));
}

/// For groups that use a part of their area for something else. With
/// setLayout() the children are placed in what is given.
pub fn layoutIn(g: *Group, area: Rectangle) Error!void {
    const w = &g.widget;
    const why = w.layout_damage;
    try Widget.layoutDefault(w);
    if (g.kept_layout) |*k| {
        try k.arrange(area);
        return g.layoutChildren();
    }
    g.noteSize(why);
    if ((why.w or why.h or why.contents) and g.resizable != .none) {
        const changes = try g.growth();
        for (g.children.items, g.original.items) |child, o| {
            const r = changes.apply(o);
            const old = child.rect;
            child.layout_damage = child.layout_damage.with(.{
                .x = r.x != old.x,
                .y = r.y != old.y,
                .w = r.w != old.w,
                .h = r.h != old.h,
            });
            child.rect = r;
        }
    }
    for (g.children.items) |child| {
        if (!child.layout_damage.any()) continue;
        try child.layout();
        child.layout_damage = .{};
    }
}

// Drawing

pub fn drawWidget(w: *Widget, c: *Canvas) Error!void {
    const g = w.asGroup().?;
    // The box of a group does not react to the mouse.
    w.flags.highlight = false;
    if (!w.damage.own()) {
        for (g.children.items) |child| if (child.damage.any()) try drawChild(child, c);
        return;
    }
    if (w.style.get(.box) == &boxes.none.symbol) try w.drawBackground(c) else try w.drawBox(c);
    try w.drawLabel(c);
    for (g.children.items) |child| {
        child.damage = .{ .all = true, .expose = true };
        try drawChild(child, c);
        try g.drawOutsideLabel(child, c);
    }
}

/// For groups that draw themselves.
pub fn drawChild(child: *Widget, c: *Canvas) Error!void {
    if (child.visible() and c.isVisible(child.rect)) {
        try c.pushMatrix();
        defer c.popMatrix();
        c.translate(child.rect.x, child.rect.y);
        // Windows cut off what does not fit, other widgets do not.
        const clip = child.kind == .window;
        if (clip) try c.pushClip(.sized(child.rect.w, child.rect.h));
        defer if (clip) c.popClip();
        try child.draw(c);
    }
    child.damage = .{};
}

pub fn drawOutsideLabel(g: *const Group, child: *Widget, c: *Canvas) Error!void {
    var flags = child.flags;
    if (flags.invisible or !flags.labelOutside() or child.label.len == 0) return;
    const w = g.widget.rect.w;
    const h = g.widget.rect.h;
    var r = child.rect;
    const to_left = Rectangle.init(0, r.y, r.x - 3, r.h);
    const to_right = Rectangle.init(r.right() + 3, r.y, w - r.right() - 3, r.h);
    if (flags.align_top and flags.align_bottom) {
        // Beside the widget: at its bottom with align_left, else at its top.
        if (flags.align_left) flags.align_top = false else flags.align_bottom = false;
        const on_right = flags.align_right != app.right_to_left;
        r = if (on_right) to_right else to_left;
        flags.align_left = on_right;
        flags.align_right = !on_right;
    } else if (flags.align_top) {
        r = .init(r.x, 0, r.w, r.y);
        flags = Widget.onScreen(flags);
        flags.align_top = false;
        flags.align_bottom = true;
    } else if (flags.align_bottom) {
        r = .init(r.x, r.bottom(), r.w, h - r.bottom());
        flags = Widget.onScreen(flags);
        flags.align_bottom = false;
        flags.align_top = true;
    } else {
        const on_right = !flags.align_left != app.right_to_left;
        r = if (on_right) to_right else to_left;
        flags.align_left = on_right;
        flags.align_right = !on_right;
    }
    flags.highlight = false;
    flags.pushed = false;
    flags.output = true;
    c.setStyle(child.style, flags);
    try child.style.get(.label_type).draw(c, child.label, r, flags);
}

// Events

/// Where the current key moves the focus in the order of the children, or .none.
pub fn navigationKey(g: *const Group) event.Key {
    // Those are for shortcuts.
    if (app.current.modifiers.alt or app.current.modifiers.meta) return .none;
    return switch (app.current.key) {
        .tab => if (app.current.modifiers.ctrl) .none else if (app.current.modifiers.shift) .left else .right,
        // Children that were placed by coordinates stay where they are.
        .up, .down, .left, .right => |key| if (g.mirrors or g.kept_layout != null) app.readingKey() else key,
        else => .none,
    };
}

pub fn handleWidget(w: *Widget, e: Event) bool {
    const g = w.asGroup().?;
    const all = g.children.items;
    switch (e) {
        .focus_change => {
            g.focus_index = g.find(app.focus());
            return true;
        },
        .focus => return g.handleFocus(),
        .drag, .release, .leave => {},
        .key => return g.navigate(),
        .push, .enter, .move, .mouse_wheel, .dnd_drag => {
            // The last one is on top.
            var i = all.len;
            while (0 < i) {
                i -= 1;
                if (g.children.items.len <= i) continue;
                const child = g.children.items[i];
                if (child.rect.contains(app.current.x, app.current.y) and child.send(e)) return true;
            }
        },
        .show, .hide, .activate, .deactivate => for (all) |child| {
            _ = child.send(e);
        },
        else => {
            if (g.focus_index) |i| if (all[i].send(e)) return true;
            for (0..all.len) |i| if (i != g.focus_index and all[i].send(e)) return true;
        },
    }
    return Widget.handleDefault(w, e);
}

fn tryFocus(child: *Widget) bool {
    return child.flags.tab_to_focus and child.takeFocus();
}

/// Text fields, and the button that the enter key works on.
fn isPreferred(child: *const Widget) bool {
    if (child.vtable.prefers_focus) return true;
    for (child.shortcuts.items) |s| if (s.key == .enter) return true;
    return false;
}

fn handleFocus(g: *Group) bool {
    const all = g.children.items;
    switch (g.navigationKey()) {
        .right, .down => for (all) |child| if (tryFocus(child)) return true,
        .left, .up => {
            var i = all.len;
            while (0 < i) : (i -= 1) if (tryFocus(all[i - 1])) return true;
        },
        else => {
            if (g.focus_index) |i| if (all[i].takeFocus()) return true;
            for (all) |child| if (isPreferred(child) and tryFocus(child)) return true;
            for (all) |child| if (tryFocus(child)) return true;
        },
    }
    return false;
}

/// Moves the focus with tab and the arrow keys.
fn navigate(g: *Group) bool {
    const all = g.children.items;
    const key = g.navigationKey();
    if (all.len == 0 or key == .none) return false;
    const back = key == .left or key == .up;
    const previous = g.focus_index orelse 0;
    var i = previous;
    while (true) {
        if (back) {
            if (i == 0) {
                if (g.widget.parent != null) return false;
                i = all.len;
            }
            i -= 1;
        } else {
            i += 1;
            if (i == all.len) {
                if (g.widget.parent != null) return false;
                i = 0;
            }
        }
        if (i == previous) return tryFocus(all[i]);
        if (key == .up or key == .down) {
            // Only to widgets in the same column.
            const a = all[i].rect;
            const b = all[previous].rect;
            if (b.right() <= a.x or a.right() <= b.x) continue;
        }
        if (tryFocus(all[i])) return true;
    }
}
