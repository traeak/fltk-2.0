// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! The columns of a Browser or a Table: how wide they are, and the buttons above them, whose edges
//! can be dragged.

const std = @import("std");
const app = @import("app.zig");
const Button = @import("Button.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const ScrollArea = @import("ScrollArea.zig");
const Widget = @import("Widget.zig");
const items = @import("items.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Columns = @This();

const Error = Widget.Error;

pub const Column = struct {
    /// For a button above the rows. There are none if all of these are empty.
    label: []const u8 = "",
    /// In pixels. At least this much if the column can grow.
    width: i32 = 0,
    /// Its part of the room that is left. Then all columns fit into the view as
    /// long as there is enough room.
    grow: u16 = 0,
};

list: []Placed = &.{},
/// The same as in "list", for labels.
widths: []i32 = &.{},
/// Where the buttons are, above the view and the scrollbar.
strip: Rectangle = .{},
/// Shown in the button of a column.
arrow: ?struct { column: usize, direction: items.Arrow } = null,
resizing: Resizing = undefined,

const Placed = struct {
    button: ?*Button,
    grow: u16,
    /// What the program asked for. Only this counts for measure, or else the
    /// window would get larger when the user drags an edge.
    wanted: i32,
    /// For those that grow.
    least: i32,
    /// Before the room is given out.
    base: i32,
    width: i32 = 0,
    /// From the left of the content.
    x: i32 = 0,
    fixed: bool = false,

    fn setBase(p: *Placed, width: i32) void {
        p.base = width;
        p.least = @min(p.least, width);
    }
};

/// From the push on, so that scrolling does not matter.
const Resizing = struct { column: usize, x: i32, width: i32, next_width: i32 };

/// Columns do not get narrower than this.
const min_column = 4;
/// How near to the edge of a header the mouse can change its width.
const edge_reach = 2;

/// The buttons belong to the group, which destroys them.
pub fn deinit(h: *Columns) void {
    app.gpa.free(h.list);
    app.gpa.free(h.widths);
}

/// Replaces all columns, also the widths that the user has chosen. Copies the labels.
pub fn set(h: *Columns, owner: *Group, columns: []const Column, clicked: *const fn (*Widget, ?*anyopaque) void, data: ?*anyopaque) Error!void {
    const has_header = for (columns) |column| {
        if (0 < column.label.len) break true;
    } else false;
    const placed = try app.gpa.alloc(Placed, columns.len);
    errdefer app.gpa.free(placed);
    const widths = try app.gpa.alloc(i32, columns.len);
    errdefer app.gpa.free(widths);
    var made: usize = 0;
    errdefer for (placed[0..made]) |p| if (p.button) |button| button.widget.destroy();
    for (columns, placed, widths) |column, *p, *width| {
        const least = @max(min_column, column.width);
        p.* = .{ .button = null, .grow = column.grow, .wanted = least, .least = least, .base = least };
        width.* = least;
        if (has_header) p.button = try .create(owner, .{}, "");
        made += 1;
        const w = &(p.button orelse continue).widget;
        w.flags = .{ .align_inside = true, .align_clip = true };
        w.setCallback(clicked, data);
        try w.copyLabel(column.label);
    }
    for (h.list) |p| if (p.button) |button| button.widget.destroy();
    h.deinit();
    h.list = placed;
    h.widths = widths;
    h.arrow = null;
}

/// Which column this button is for.
pub fn indexOf(h: *const Columns, w: *const Widget) ?usize {
    return for (h.list, 0..) |p, i| {
        if (p.button) |button| if (&button.widget == w) break i;
    } else null;
}

pub fn height(h: *const Columns) Error!i32 {
    var high: i32 = 0;
    for (h.list) |p| if (p.button) |button| {
        high = @max(high, (try button.widget.measure()).h);
    };
    return high;
}

/// Makes a column wide enough for this and for its header. What the user has chosen stays.
pub fn fit(h: *Columns, column: usize, width: i32) Error!void {
    const p = &h.list[column];
    const head = if (p.button) |button| (try button.widget.measure()).w else 0;
    const wanted = @max(min_column, width, head);
    if (p.wanted == wanted) return;
    p.wanted = wanted;
    p.least = wanted;
    p.base = wanted;
}

fn canGrow(h: *const Columns) bool {
    return for (h.list) |p| {
        if (0 < p.grow) break true;
    } else false;
}

/// The least that all columns need.
pub fn leastWidth(h: *const Columns) i32 {
    var sum: i32 = 0;
    for (h.list) |p| sum += if (0 < p.grow) p.least else p.base;
    return sum;
}

/// What the program asked for.
pub fn wantedWidth(h: *const Columns) i32 {
    var sum: i32 = 0;
    for (h.list) |p| sum += p.wanted;
    return sum;
}

/// After the area was arranged.
pub fn place(h: *Columns, area: *const ScrollArea) void {
    for (h.list) |*p| {
        p.fixed = p.grow == 0;
        p.width = p.base;
    }
    // Those that would get too narrow do not take part in the next round.
    var again = true;
    while (again) {
        again = false;
        var left = area.content.w;
        var parts: i32 = 0;
        for (h.list) |p| {
            left -= if (p.fixed) p.width else p.base;
            if (!p.fixed) parts += p.grow;
        }
        for (h.list) |*p| if (!p.fixed) {
            const share: i32 = @intCast(@divTrunc(@as(i64, left) * p.grow, parts));
            left -= share;
            parts -= p.grow;
            p.width = p.base + share;
            if (p.width < p.least) {
                p.width = p.least;
                p.fixed = true;
                again = true;
                break;
            }
        };
    }
    var x: i32 = 0;
    for (h.list, h.widths) |*p, *shown| {
        shown.* = p.width;
        p.x = if (app.right_to_left) area.content.w - x - p.width else x;
        if (p.button) |button| button.widget.resize(.init(area.view.x - area.x + p.x, h.strip.y, p.width, h.strip.h));
        x += p.width;
    }
}

/// The column at the mouse, wherever that is vertically.
pub fn atMouse(h: *const Columns, area: *const ScrollArea) ?usize {
    const x = app.current.x - area.view.x + area.x;
    return for (h.list, 0..) |p, i| {
        if (p.x <= x and x < p.x + p.width) break i;
    } else null;
}

/// The column that the mouse can make wider or narrower here.
pub fn edgeAtMouse(h: *const Columns, area: *const ScrollArea) ?usize {
    var found: ?usize = null;
    for (h.list, 0..) |p, i| {
        // Where it ends.
        const x = area.view.x - area.x + if (app.right_to_left) p.x else p.x + p.width;
        // The last one is as wide as there is room for.
        if (i + 1 == h.list.len and h.canGrow()) break;
        if (@abs(app.current.x - x) <= edge_reach) found = i;
    }
    return found;
}

pub fn pushEdge(h: *Columns, column: usize) void {
    app.current.is_click = false;
    h.resizing = .{
        .column = column,
        .x = app.current.x,
        .width = h.list[column].width,
        .next_width = if (column + 1 < h.list.len) h.list[column + 1].width else 0,
    };
}

/// Then the widget has to be laid out and drawn again.
pub fn dragEdge(h: *Columns) void {
    const r = h.resizing;
    var by = @max(if (app.right_to_left) r.x - app.current.x else app.current.x - r.x, min_column - r.width);
    if (h.canGrow()) {
        // All are as wide as together before, so the next one changes, too.
        by = @min(by, r.next_width - min_column);
        for (h.list) |*p| p.base = p.width;
        h.list[r.column + 1].setBase(r.next_width - by);
    }
    h.list[r.column].setBase(r.width + by);
}

/// If the mouse is there, but not above the vertical scrollbar, where nothing of it is seen.
pub fn isBelowMouse(h: *const Columns, area: *const ScrollArea) bool {
    var seen = h.strip;
    seen.x = area.view.x;
    seen.w = area.view.w;
    return Widget.eventInside(seen);
}

pub fn send(h: *const Columns, e: Event) bool {
    for (h.list) |p| if (p.button) |button| {
        if (Widget.eventInside(button.widget.rect)) return button.widget.send(e);
    };
    return false;
}

pub fn sendShortcut(h: *const Columns) bool {
    return for (h.list) |p| {
        if (p.button) |button| if (button.widget.send(.shortcut)) break true;
    } else false;
}

/// Draws the buttons that need it, or everything.
pub fn draw(h: *const Columns, c: *Canvas, area: *const ScrollArea, owner: *const Widget, all: bool) Error!void {
    if (h.strip.h <= 0) return;
    const view = area.view;
    // Where the last one ends.
    var x = if (app.right_to_left) view.right() else view.x;
    {
        try c.pushClip(.init(view.x, h.strip.y, view.w, h.strip.h));
        defer c.popClip();
        for (h.list, 0..) |p, i| {
            const w = &(p.button orelse continue).widget;
            x = if (app.right_to_left) @max(w.rect.x, view.x) else @min(w.rect.right(), view.right());
            if (all) w.damage = .{ .all = true, .expose = true };
            if (!w.damage.any()) continue;
            try Group.drawChild(w, c);
            if (h.arrow) |a| if (a.column == i) try drawArrow(c, w, a.direction);
        }
    }
    if (!all) return;
    c.color = owner.style.get(.button_color);
    c.fillRect(if (app.right_to_left)
        .init(h.strip.x, h.strip.y, x - h.strip.x, h.strip.h)
    else
        .init(x, h.strip.y, h.strip.right() - x, h.strip.h));
}

fn drawArrow(c: *Canvas, w: *const Widget, direction: items.Arrow) Error!void {
    const size = 12;
    const r = w.rect;
    if (r.w < 2 * size) return;
    const at = Widget.placedIn(.init(r.right() - size - 3, r.y + 3, size, r.h - 6), r);
    // A long label may end here.
    c.color = w.style.get(.button_color);
    c.fillRect(at);
    c.color = w.style.get(.label_color);
    try items.drawArrow(c, at, direction);
}
