// Part of the Zig port of FLTK 2. Based on fltkl,
// Copyright (c) 2018 traeak, and used with permission.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Places the children of a group by how big they want to be, instead of by
//! coordinates. A layout is a tree of rows and columns that is separate from
//! the widgets, so it needs no extra groups:
//!
//!     try window.group.setLayout(column(&.{
//!         fixed(row(&.{ fixed(open), fixed(save), grow(space) })),
//!         grow(text),
//!     }), .{});
//!
//! What is left over goes to those that grow, or if none do between them all.
//! Across a row or column everything fills it. Hidden widgets take no room.
//! It is done again when a label changes or a widget is shown or hidden.
//!
//! A label outside of its widget gets room, too. In a column the widgets with
//! labels to the left line up.

const std = @import("std");
const app = @import("app.zig");
const Group = @import("Group.zig");
const Symbol = @import("Symbol.zig");
const Widget = @import("Widget.zig");
const Insets = @import("geometry.zig").Insets;
const Rectangle = @import("geometry.zig").Rectangle;

const Error = Widget.Error;
const Size = Symbol.Size;

pub const Layout = union(enum) {
    widget: *Widget,
    /// Nothing, but at least this much of it.
    gap: Size,
    row: []Cell,
    column: []Cell,
    /// All in the same place, for showing one at a time.
    stack: []Cell,
    /// The widget was removed from the group.
    gone,
};

pub const Cell = struct { layout: Layout, grows: bool };

pub const Options = struct {
    /// Between things.
    spacing: i32 = 5,
    /// Around everything.
    border: i32 = 5,
};

pub const space: Layout = .{ .gap = .{ .w = 0, .h = 0 } };

pub fn gap(w: i32, h: i32) Layout {
    return .{ .gap = .{ .w = w, .h = h } };
}

/// Keeps the size it wants. Takes a layout or a pointer to any widget.
pub fn fixed(what: anytype) Cell {
    return .{ .layout = of(what), .grows = false };
}

/// Gets a share of the room that is left over.
pub fn grow(what: anytype) Cell {
    return .{ .layout = of(what), .grows = true };
}

pub fn row(cells: []const Cell) Layout {
    return .{ .row = @constCast(cells) };
}
pub fn column(cells: []const Cell) Layout {
    return .{ .column = @constCast(cells) };
}
/// As big as the largest, also counting hidden ones. See Group.showOnly.
pub fn stack(cells: []const Cell) Layout {
    return .{ .stack = @constCast(cells) };
}

fn of(what: anytype) Layout {
    return if (@TypeOf(what) == Layout) what else .{ .widget = widgetOf(what) };
}

/// The part that all widgets have.
pub fn widgetOf(pointer: anytype) *Widget {
    const T = @typeInfo(@TypeOf(pointer)).pointer.child;
    if (T == Widget) return pointer;
    if (@hasField(T, "widget")) return &pointer.widget;
    // Before "slider", which may also be a part of a group.
    if (@hasField(T, "group")) return widgetOf(&pointer.group);
    if (@hasField(T, "slider")) return widgetOf(&pointer.slider);
    if (@hasField(T, "window")) return widgetOf(&pointer.window);
    @compileError(@typeName(T) ++ " is not a widget");
}

/// Makes them all as wide as the widest is now.
pub fn sameWidth(widgets: []const *Widget) Error!void {
    var most: i32 = 0;
    for (widgets) |w| most = @max(most, (try w.measure()).w);
    for (widgets) |w| {
        w.wanted.w = most;
        w.relayout();
    }
}

/// What a group keeps.
pub const Kept = struct {
    arena: std.heap.ArenaAllocator,
    root: Layout,
    options: Options,

    pub fn init(layout: Layout, options: Options) Error!Kept {
        var arena: std.heap.ArenaAllocator = .init(app.gpa);
        errdefer arena.deinit();
        const root = try copy(arena.allocator(), layout);
        return .{ .arena = arena, .root = root, .options = options };
    }

    fn copy(arena: std.mem.Allocator, layout: Layout) Error!Layout {
        switch (layout) {
            inline .row, .column, .stack => |cells, tag| {
                const new = try arena.dupe(Cell, cells);
                for (new) |*c| c.layout = try copy(arena, c.layout);
                return @unionInit(Layout, @tagName(tag), new);
            },
            else => return layout,
        }
    }

    pub fn measure(k: *const Kept) Error!Size {
        const size = try measureLayout(k.root, k.options.spacing);
        return .{ .w = size.w + 2 * k.options.border, .h = size.h + 2 * k.options.border };
    }

    pub fn arrange(k: *const Kept, area: Rectangle) Error!void {
        try arrangeLayout(k.root, area.inset(k.options.border), k.options.spacing, null);
    }

    pub fn forget(k: *Kept, w: *const Widget) void {
        forgetIn(&k.root, w);
    }
};

fn forgetIn(layout: *Layout, w: *const Widget) void {
    switch (layout.*) {
        .widget => |v| if (v == w) {
            layout.* = .gone;
        },
        .row, .column, .stack => |cells| for (cells) |*c| forgetIn(&c.layout, w),
        .gap, .gone => {},
    }
}

/// Calls back for each widget, in order.
pub fn each(layout: Layout, context: anytype, function: fn (@TypeOf(context), *Widget) Error!void) Error!void {
    switch (layout) {
        .widget => |w| try function(context, w),
        .row, .column, .stack => |cells| for (cells) |c| try each(c.layout, context, function),
        .gap, .gone => {},
    }
}

fn isShown(layout: Layout) bool {
    return switch (layout) {
        .widget => |w| w.visible(),
        .gap => true,
        .gone => false,
        // An empty one is as good as hidden.
        .row, .column, .stack => |cells| for (cells) |c| {
            if (isShown(c.layout)) break true;
        } else false,
    };
}

/// The room for a label where the lines begin.
fn startOf(m: Insets) i32 {
    return if (app.right_to_left) m.right else m.left;
}

/// The room that is needed for labels to the left in a column.
fn commonLeft(cells: []const Cell) Error!i32 {
    var most: i32 = 0;
    for (cells) |c| if (c.layout == .widget and isShown(c.layout)) {
        most = @max(most, startOf(try c.layout.widget.labelMargins()));
    };
    return most;
}

fn margins(w: *const Widget, common_left: ?i32) Error!Insets {
    var m = try w.labelMargins();
    if (0 < startOf(m)) if (common_left) |left| {
        if (app.right_to_left) m.right = left else m.left = left;
    };
    return m;
}

fn measureLayout(layout: Layout, spacing: i32) Error!Size {
    return measureWith(layout, spacing, null);
}

fn measureWith(layout: Layout, spacing: i32, common_left: ?i32) Error!Size {
    var size: Size = .{ .w = 0, .h = 0 };
    switch (layout) {
        .widget => |w| {
            const m = try margins(w, common_left);
            size = try w.measure();
            size.w += m.left + m.right;
            size.h += m.top + m.bottom;
        },
        .gap => |v| size = v,
        .gone => {},
        .stack => |cells| for (cells) |c| {
            const v = try measureLayout(c.layout, spacing);
            size = .{ .w = @max(size.w, v.w), .h = @max(size.h, v.h) };
        },
        .row => |cells| {
            var n: i32 = 0;
            for (cells) |c| if (isShown(c.layout)) {
                const v = try measureLayout(c.layout, spacing);
                size = .{ .w = size.w + v.w, .h = @max(size.h, v.h) };
                n += 1;
            };
            size.w += spacing * @max(0, n - 1);
        },
        .column => |cells| {
            const left = try commonLeft(cells);
            var n: i32 = 0;
            for (cells) |c| if (isShown(c.layout)) {
                const v = try measureWith(c.layout, spacing, left);
                size = .{ .w = @max(size.w, v.w), .h = size.h + v.h };
                n += 1;
            };
            size.h += spacing * @max(0, n - 1);
        },
    }
    return size;
}

/// Hands out a number of pixels in nearly equal parts, the odd ones first.
const Share = struct {
    each: i32,
    odd: i32,

    fn init(total: i32, parts: i32) Share {
        if (parts <= 0) return .{ .each = 0, .odd = 0 };
        return .{ .each = @divTrunc(total, parts), .odd = @rem(total, parts) };
    }
    fn next(s: *Share) i32 {
        const one = std.math.sign(s.odd);
        s.odd -= one;
        return s.each + one;
    }
};

fn arrangeLayout(layout: Layout, area: Rectangle, spacing: i32, common_left: ?i32) Error!void {
    switch (layout) {
        .widget => |w| {
            var r = (try margins(w, common_left)).apply(area);
            r.w = @max(0, r.w);
            r.h = @max(0, r.h);
            w.resize(r);
        },
        .gap, .gone => {},
        .stack => |cells| for (cells) |c| try arrangeLayout(c.layout, area, spacing, null),
        inline .row, .column => |cells, tag| {
            const across = tag == .row;
            const left = if (across) null else try commonLeft(cells);
            var total: i32 = 0;
            var shown: i32 = 0;
            var growing: i32 = 0;
            for (cells) |c| if (isShown(c.layout)) {
                const size = try measureWith(c.layout, spacing, left);
                total += if (across) size.w else size.h;
                shown += 1;
                growing += @intFromBool(c.grows);
            };
            const extra = (if (across) area.w else area.h) - total - spacing * (shown - 1);
            var share: Share = .init(extra, growing);
            // Things do not overlap when there is not enough room.
            var between: Share = .init(if (0 < growing) 0 else @max(0, extra), shown - 1);
            var at = if (across) area.x else area.y;
            for (cells) |c| if (isShown(c.layout)) {
                const size = try measureWith(c.layout, spacing, left);
                const wanted = if (across) size.w else size.h;
                const length = @max(0, wanted + if (c.grows) share.next() else 0);
                const r: Rectangle = if (across)
                    Widget.placedIn(.init(at, area.y, length, area.h), area)
                else
                    .init(area.x, at, area.w, length);
                try arrangeLayout(c.layout, r, spacing, left);
                at += length + spacing + between.next();
            };
        },
    }
}
