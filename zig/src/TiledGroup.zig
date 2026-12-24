// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Its children cover all of it, and the user can drag the edges between them.
//! Either give them rectangles that do so, or call setTiles().
//!
//! Edges that are in line at first move together, also if they are not next to
//! each other. For others put another TiledGroup inside. An edge pushes those in
//! its way along. When the group changes size, "group.resizable" says what
//! grows; by default it is only what is at the right and the bottom. With
//! setTiles() it is what the layout says.

const std = @import("std");
const app = @import("app.zig");
const platform = @import("platform.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const layouts = @import("Layout.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const TiledGroup = @This();

const Error = Widget.Error;

/// How near to an edge the mouse can drag it.
const reach = 4;

group: Group,
columns: Edges = .{},
rows: Edges = .{},
tiles: std.ArrayList(Tile) = .empty,
/// With a layout, so that hiding a tile and showing it again changes nothing.
kept: std.ArrayList(Offsets) = .empty,
/// Where the tiles would be if the user had not dragged anything.
natural: std.ArrayList(Rectangle) = .empty,
grip: Grip = .{},
/// What app.right_to_left was when the edges were found.
from_right: bool = false,
/// Since the button went down.
moved: bool = false,

/// The indexes are for the edges.
const Tile = struct { widget: *Widget, left: usize, right: usize, top: usize, bottom: usize };

/// How far the user moved the edges of a tile, which may be hidden now.
const Offsets = struct {
    widget: *const Widget,
    left: i32 = 0,
    right: i32 = 0,
    top: i32 = 0,
    bottom: i32 = 0,
    /// If it was shown until now. Then it counts more than others.
    recent: bool = false,
};

/// The edges that are dragged, and how far from them the mouse was.
const Grip = struct {
    column: ?usize = null,
    row: ?usize = null,
    dx: i32 = 0,
    dy: i32 = 0,

    fn cursor(g: Grip) ?platform.Cursor {
        if (g.column != null) return if (g.row != null) .move else .we;
        return if (g.row != null) .ns else null;
    }
};

/// All the edges in one direction, in order.
const Edges = struct {
    all: std.ArrayList(Edge) = .empty,

    const Edge = struct {
        natural: i32,
        /// How far the user moved it. This is kept when the group gets too
        /// small for it, so that it goes back there later.
        offset: i32 = 0,
        now: i32 = 0,
    };

    fn put(e: *Edges, at: i32) Error!void {
        for (e.all.items, 0..) |edge, i| {
            if (edge.natural == at) return;
            if (at < edge.natural) return e.all.insert(app.gpa, i, .{ .natural = at });
        }
        try e.all.append(app.gpa, .{ .natural = at });
    }

    fn find(e: *const Edges, at: i32) usize {
        return for (e.all.items, 0..) |edge, i| {
            if (edge.natural == at) break i;
        } else unreachable;
    }

    /// Those at both ends belong to the group.
    fn canMove(e: *const Edges, i: usize) bool {
        return 0 < i and i + 1 < e.all.items.len;
    }

    fn save(e: *const Edges, i: usize, offset: *i32) void {
        if (e.canMove(i)) offset.* = e.all.items[i].offset;
    }

    fn restore(e: *Edges, i: usize, offset: i32) void {
        if (e.canMove(i)) e.all.items[i].offset = offset;
    }

    fn settle(e: *Edges, start: i32, end: i32) void {
        var least = start;
        for (e.all.items) |*edge| {
            edge.now = @max(least, @min(edge.natural + edge.offset, end));
            least = edge.now;
        }
    }

    fn move(e: *Edges, index: usize, to: i32) bool {
        const all = e.all.items;
        const at = std.math.clamp(to, all[0].now, all[all.len - 1].now);
        if (all[index].now == at) return false;
        for (all, 0..) |*edge, i| {
            const now = if (i == index) at else if (i < index) @min(edge.now, at) else @max(edge.now, at);
            if (now == edge.now) continue;
            edge.now = now;
            edge.offset = now - edge.natural;
        }
        return true;
    }
};

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = Group.measureWidget, .layout = layout, .destroy = destroy };

/// Calls back after an edge was dragged, with when.changed also meanwhile.
pub fn create(parent: *Group, rect: Rectangle) Error!*TiledGroup {
    const t = try app.gpa.create(TiledGroup);
    t.* = .{ .group = .init(&vtable, rect, "") };
    t.group.resizable = .none;
    errdefer t.group.widget.destroy();
    try parent.add(&t.group.widget);
    return t;
}

fn from(w: *Widget) *TiledGroup {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const t = from(w);
    t.group.deinit();
    for ([_]*Edges{ &t.columns, &t.rows }) |e| e.all.deinit(app.gpa);
    t.tiles.deinit(app.gpa);
    t.natural.deinit(app.gpa);
    t.kept.deinit(app.gpa);
    app.gpa.destroy(t);
}

/// Rows and columns of tiles that begin with the size they want, see
/// Layout.zig. What the user has dragged is forgotten.
pub fn setTiles(t: *TiledGroup, tiles: layouts.Layout) Error!void {
    try t.group.setLayout(tiles, .{ .spacing = 0, .border = 0 });
    t.tiles.clearRetainingCapacity();
    t.kept.clearRetainingCapacity();
}

/// Puts all edges back to where they were at first.
pub fn reset(t: *TiledGroup) void {
    for ([_]*Edges{ &t.columns, &t.rows }) |e| for (e.all.items) |*edge| {
        edge.offset = 0;
    };
    t.kept.clearRetainingCapacity();
    t.group.widget.relayout();
}

/// Moves the edge at the right of a child on the screen, as the user can. This is for when
/// the group has its size, so after the window is shown. The place is relative
/// to the group. Does not call back.
pub fn moveRight(t: *TiledGroup, child: *const Widget, x: i32) Error!void {
    const tile = try t.tileOf(child) orelse return;
    _ = t.moveTo(.{ .column = if (t.columns.canMove(tile.right)) tile.right else null }, x, 0);
}

/// The same for the edge below it.
pub fn moveBottom(t: *TiledGroup, child: *const Widget, y: i32) Error!void {
    const tile = try t.tileOf(child) orelse return;
    _ = t.moveTo(.{ .row = if (t.rows.canMove(tile.bottom)) tile.bottom else null }, 0, y);
}

fn tileOf(t: *TiledGroup, child: *const Widget) Error!?Tile {
    const w = &t.group.widget;
    if (w.layout_damage.any()) try w.layout();
    return for (t.tiles.items) |tile| {
        if (tile.widget == child) break tile;
    } else null;
}

fn moveTo(t: *TiledGroup, grip: Grip, x: i32, y: i32) bool {
    var any = false;
    if (grip.column) |i| any = t.columns.move(i, x);
    if (grip.row) |i| any = t.rows.move(i, y) or any;
    if (any) t.group.widget.relayout();
    return any;
}

// Layout

fn layout(w: *Widget) Error!void {
    const t = from(w);
    const g = &t.group;
    const why = w.layout_damage;
    try Widget.layoutDefault(w);
    const all: Rectangle = .sized(w.rect.w, w.rect.h);
    const area = if (g.kept_layout != null) w.style.get(.box).inset(.{}, all) else all;
    // The program placed the children anew.
    if (g.kept_layout == null and g.original.items.len == 0) t.tiles.clearRetainingCapacity();
    try t.findNatural(why, area);
    // A layout goes the other way then, and the edges are in another order.
    const turns = g.kept_layout != null and t.from_right != app.right_to_left;
    if (turns or !t.isCurrent()) try t.findEdges(turns);
    t.from_right = app.right_to_left;
    // If some are not in line any more, the first one counts.
    var i = t.tiles.items.len;
    while (0 < i) {
        i -= 1;
        const tile = t.tiles.items[i];
        const r = t.natural.items[i];
        t.columns.all.items[tile.left].natural = r.x;
        t.columns.all.items[tile.right].natural = r.right();
        t.rows.all.items[tile.top].natural = r.y;
        t.rows.all.items[tile.bottom].natural = r.bottom();
    }
    t.columns.settle(area.x, area.right());
    t.rows.settle(area.y, area.bottom());

    for (t.tiles.items) |tile| {
        const x = t.columns.all.items[tile.left].now;
        const y = t.rows.all.items[tile.top].now;
        const r: Rectangle = .init(x, y, t.columns.all.items[tile.right].now - x, t.rows.all.items[tile.bottom].now - y);
        if (r.eql(tile.widget.rect)) continue;
        tile.widget.resize(r);
        w.redraw();
    }
    for (g.children.items) |child| {
        if (!child.layout_damage.any()) continue;
        try child.layout();
        child.layout_damage = .{};
    }
}

/// Hidden ones leave a hole, unless there is a layout.
fn isTile(t: *const TiledGroup, w: *const Widget) bool {
    return t.group.kept_layout == null or w.visible();
}

fn findNatural(t: *TiledGroup, why: Widget.LayoutDamage, area: Rectangle) Error!void {
    const g = &t.group;
    const children = g.children.items;
    t.natural.clearRetainingCapacity();
    try t.natural.ensureTotalCapacity(app.gpa, children.len);
    if (g.kept_layout) |*k| {
        // It moves the children. They must not notice, as this is not where
        // they will be.
        const saved = try app.gpa.alloc(struct { Rectangle, Widget.LayoutDamage }, children.len);
        defer app.gpa.free(saved);
        for (children, saved) |child, *s| s.* = .{ child.rect, child.layout_damage };
        defer for (children, saved) |child, s| {
            child.rect, child.layout_damage = s;
        };
        try k.arrange(area);
        for (children) |child| if (t.isTile(child)) {
            var r = child.rect;
            r.w = @max(0, r.w);
            r.h = @max(0, r.h);
            t.natural.appendAssumeCapacity(r);
        };
        return;
    }
    g.noteSize(why);
    const growth = try g.growth();
    for (g.original.items) |r| t.natural.appendAssumeCapacity(growth.apply(r));
}

/// If the edges are those of the children that there are now.
fn isCurrent(t: *const TiledGroup) bool {
    var i: usize = 0;
    for (t.group.children.items) |child| if (t.isTile(child)) {
        if (i == t.tiles.items.len or t.tiles.items[i].widget != child) return false;
        i += 1;
    };
    return i == t.tiles.items.len;
}

/// Notes the offsets of the edges there were.
fn keepOffsets(t: *TiledGroup) Error!void {
    if (t.group.kept_layout == null) return t.kept.clearRetainingCapacity();
    const children = t.group.children.items;
    var n: usize = 0;
    while (n < t.kept.items.len) {
        const o = &t.kept.items[n];
        o.recent = false;
        const here = for (children) |child| {
            if (child == o.widget) break true;
        } else false;
        if (here) n += 1 else _ = t.kept.swapRemove(n);
    }
    for (t.tiles.items) |tile| {
        const o = t.offsetsOf(tile.widget) orelse new: {
            try t.kept.append(app.gpa, .{ .widget = tile.widget });
            break :new &t.kept.items[t.kept.items.len - 1];
        };
        o.recent = true;
        t.columns.save(tile.left, &o.left);
        t.columns.save(tile.right, &o.right);
        t.rows.save(tile.top, &o.top);
        t.rows.save(tile.bottom, &o.bottom);
    }
}

fn offsetsOf(t: *TiledGroup, w: *const Widget) ?*Offsets {
    return for (t.kept.items) |*o| {
        if (o.widget == w) break o;
    } else null;
}

fn findEdges(t: *TiledGroup, turns: bool) Error!void {
    try t.keepOffsets();
    if (turns) for (t.kept.items) |*o| {
        const left = o.left;
        o.left = -o.right;
        o.right = -left;
    };
    t.grip = .{};
    t.tiles.clearRetainingCapacity();
    t.columns.all.clearRetainingCapacity();
    t.rows.all.clearRetainingCapacity();
    for (t.natural.items) |r| {
        for ([_]i32{ r.x, r.right() }) |x| try t.columns.put(x);
        for ([_]i32{ r.y, r.bottom() }) |y| try t.rows.put(y);
    }
    try t.tiles.ensureTotalCapacity(app.gpa, t.natural.items.len);
    var i: usize = 0;
    for (t.group.children.items) |child| if (t.isTile(child)) {
        const r = t.natural.items[i];
        i += 1;
        t.tiles.appendAssumeCapacity(.{
            .widget = child,
            .left = t.columns.find(r.x),
            .right = t.columns.find(r.right()),
            .top = t.rows.find(r.y),
            .bottom = t.rows.find(r.bottom()),
        });
    };
    for ([_]bool{ false, true }) |recent| for (t.tiles.items) |tile| {
        const o = t.offsetsOf(tile.widget) orelse continue;
        if (o.recent != recent) continue;
        t.columns.restore(tile.left, o.left);
        t.columns.restore(tile.right, o.right);
        t.rows.restore(tile.top, o.top);
        t.rows.restore(tile.bottom, o.bottom);
    };
}

// Events

/// The nearest edges at the mouse. In a corner there are two.
fn gripAtMouse(t: *const TiledGroup) Grip {
    const x = app.current.x;
    const y = app.current.y;
    var g: Grip = .{ .dx = reach + 1, .dy = reach + 1 };
    for (t.tiles.items) |tile| {
        if (!tile.widget.visible()) continue;
        const r = tile.widget.rect;
        const dx = x - r.right();
        if (t.columns.canMove(tile.right) and @abs(dx) < @abs(g.dx) and r.y - reach <= y and y <= r.bottom() + reach) {
            g.column = tile.right;
            g.dx = dx;
        }
        const dy = y - r.bottom();
        if (t.rows.canMove(tile.bottom) and @abs(dy) < @abs(g.dy) and r.x - reach <= x and x <= r.right() + reach) {
            g.row = tile.bottom;
            g.dy = dy;
        }
    }
    return g;
}

fn handle(w: *Widget, e: Event) bool {
    const t = from(w);
    switch (e) {
        .enter, .move => {
            w.cursor = t.gripAtMouse().cursor();
            // Not what is below the edge.
            if (w.cursor != null) return Widget.handleDefault(w, e);
        },
        .push => {
            if (w.isPushed()) return true;
            const g = t.gripAtMouse();
            if (g.cursor() != null) {
                t.grip = g;
                t.moved = false;
                app.current.is_click = false;
                return true;
            }
        },
        .drag => {
            const g = t.grip;
            const now = t.moveTo(g, app.current.x - g.dx, app.current.y - g.dy);
            t.moved = t.moved or now;
            if (now and w.when.changed) w.doCallback();
            return true;
        },
        .release => {
            if (w.isPushed()) return true;
            const moved = t.moved;
            t.grip = .{};
            t.moved = false;
            if (moved and w.when.release) w.doCallback();
            return true;
        },
        else => {},
    }
    return Group.handleWidget(w, e);
}

// Appearance

fn draw(w: *Widget, c: *Canvas) Error!void {
    const g = &from(w).group;
    w.flags.highlight = false;
    const own = w.damage.own();
    if (own) {
        if (w.style.get(.box) == &boxes.none.symbol) try w.drawBackground(c) else try w.drawBox(c);
        try w.drawLabel(c);
    }
    for (g.children.items) |child| {
        if (own) child.damage = .{ .all = true, .expose = true };
        if (!child.damage.any()) continue;
        // The user can make it smaller than what is in it.
        try c.pushClip(child.rect);
        try Group.drawChild(child, c);
        c.popClip();
        if (own) try g.drawOutsideLabel(child, c);
    }
}
