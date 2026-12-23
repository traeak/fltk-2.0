// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A list or a tree to choose from. It only draws the rows that can be seen.
//!
//! The rows are widgets such as Item and Submenu: put them into "items", or
//! use add(). For data that is somewhere else, set a "source". That can use one
//! widget again and again, as each is only needed until the next is asked for.
//!
//! Any other widget in "items", such as a Button or a Group with a layout, works as
//! it does elsewhere. It gets the height that it measures and the width of the rows.
//! In rows from a source widgets are only drawn.

const std = @import("std");
const app = @import("app.zig");
const Button = @import("Button.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const ScrollArea = @import("ScrollArea.zig");
const Scrollbar = @import("Scrollbar.zig");
const Style = @import("Style.zig");
const Tooltip = @import("Tooltip.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const item_widgets = @import("items.zig");
const label_text = @import("label.zig");
const walk = @import("walk.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Browser = @This();

const Error = Widget.Error;

pub const Mark = walk.Mark;

pub var default_style: Style = .{ .parent = &Style.default };

pub const Source = struct {
    context: *anyopaque,
    vtable: *const VTable,
    /// Set this if there are only outermost rows and none are hidden. Together
    /// with row_height any number of rows is fast.
    flat: bool = false,

    /// The path has the index of each parent and then that of the row.
    pub const VTable = struct {
        /// How many rows are in this one, or null if it cannot have any. The
        /// empty path is for the outermost rows.
        children: *const fn (*anyopaque, []const u32) ?usize,
        /// The flags say if it is open (state), selected or hidden (invisible).
        item: *const fn (*anyopaque, []const u32) Error!*Widget,
        /// The browser changed the flags. Keep them if the widget is for
        /// other rows, too.
        flagsChanged: *const fn (*anyopaque, []const u32, *Widget) void = ignoreFlags,
        /// Deselects all rows, and returns if any was selected. Without it the
        /// browser goes through all of them.
        deselectAll: ?*const fn (*anyopaque) bool = null,
    };

    fn ignoreFlags(_: *anyopaque, _: []const u32, _: *Widget) void {}
};

/// Tabs in the labels of the rows go on to the next column. As in all labels
/// @r; puts what follows at the right, until @l; or @c;.
pub const Column = struct {
    /// For a button above the rows. There are none if all of these are empty.
    label: []const u8 = "",
    /// In pixels. At least this much if the column can grow.
    width: i32 = 0,
    /// Its part of the room that is left. Then all columns fit into the view as
    /// long as there is enough room.
    grow: u16 = 0,
};

pub const Reason = enum {
    /// A click on the header of "chosen_column".
    column,
    /// Other rows are selected.
    selected,
    /// The row "toggled" was opened or closed. If the current one was in there,
    /// it is the current one now.
    opened,
    /// A double click, or the enter key if when.enter_key is set.
    activated,
};

group: Group,
/// The rows, unless there is a source.
items: *Group,
source: ?Source = null,
/// Call rowsChanged() after setting this. Then rows need not be measured.
row_height: ?i32 = null,
/// If more than one row can be selected.
multiple: bool = false,
/// Lines between the rows of a tree.
shows_lines: bool = true,
/// How much it should have room for, see Widget.measure: characters across, and
/// rows. For columns with a header see setColumns.
columns: u16 = 20,
rows: u16 = 10,
area: ScrollArea,
/// Why it called back.
reason: Reason = .selected,
/// The row that the user opened or closed last.
toggled: Mark = .{},
/// The column whose header was clicked last.
chosen_column: usize = 0,
placed: []Placed = &.{},
/// The same as in "placed", for the labels.
widths: []i32 = &.{},
/// Above the view and the scrollbar.
header_area: Rectangle = .{},
resizing: Resizing = undefined,
/// The one with the focus. If only one can be selected, it is this.
current: ?Mark = null,
first_visible: ?Mark = null,
/// Of all rows together.
extent: Widget.Size = .{ .w = 0, .h = 0 },
/// If there is room for boxes next to the outermost rows.
has_boxes: bool = false,
/// See reveal().
wanted_in_view: ?Mark = null,
push: Push = .nothing,
pushed_box: Mark = .{},

const Push = enum { nothing, open_box, select, deselect, column_edge };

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

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .layout = layout, .destroy = destroy };

/// Calls back for every change by the user, see "reason". With when.release
/// only when the mouse button goes up.
pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*Browser {
    const b = try app.gpa.create(Browser);
    b.* = .{ .group = .init(&vtable, rect, label), .items = undefined, .area = undefined };
    const w = &b.group.widget;
    w.style = &default_style;
    w.when = .{ .changed = true };
    w.flags = .{ .align_top = true, .tab_to_focus = true, .click_to_focus = true };
    errdefer w.destroy();
    b.items = try .create(&b.group, .{}, "");
    b.items.widget.vtable = &items_vtable;
    b.items.resizable = .none;
    try b.area.init(&b.group);
    try parent.add(w);
    return b;
}

fn from(w: *Widget) *Browser {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const b = from(w);
    app.gpa.free(b.placed);
    app.gpa.free(b.widths);
    b.group.deinit();
    app.gpa.destroy(b);
}

// Rows

/// Adds an item and the groups it is in, as in "Fruit/Apple". For a name with
/// a slash use Item.create(browser.items, name, null).
pub fn add(b: *Browser, path: []const u8) Error!*Widget {
    return &(try item_widgets.add(b.items, path)).widget;
}

/// Call this when the source has other rows than before, or their looks are
/// different. Widgets in "items" do it on their own.
pub fn rowsChanged(b: *Browser) void {
    b.items.widget.relayout();
    b.group.widget.redraw();
}

// Columns

/// Replaces all columns, also the widths that the user has chosen. Copies the
/// labels.
pub fn setColumns(b: *Browser, columns: []const Column) Error!void {
    const has_header = for (columns) |column| {
        if (column.label.len > 0) break true;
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
        if (has_header) p.button = try .create(&b.group, .{}, "");
        made += 1;
        const w = &(p.button orelse continue).widget;
        w.flags = .{ .align_inside = true, .align_clip = true };
        w.setCallback(headerClicked, b);
        try w.copyLabel(column.label);
    }
    for (b.placed) |p| if (p.button) |button| button.widget.destroy();
    app.gpa.free(b.placed);
    app.gpa.free(b.widths);
    b.placed = placed;
    b.widths = widths;
    if (b.push == .column_edge) b.push = .nothing;
    b.rowsChanged();
}

/// The button above a column, for another style or callback.
pub fn header(b: *const Browser, column: usize) ?*Button {
    return b.placed[column].button;
}

/// As it is shown, which the user may have changed.
pub fn columnWidth(b: *const Browser, column: usize) i32 {
    return b.placed[column].width;
}

fn headerClicked(w: *Widget, data: ?*anyopaque) void {
    const b: *Browser = @ptrCast(@alignCast(data.?));
    b.chosen_column = for (b.placed, 0..) |p, i| {
        if (&p.button.?.widget == w) break i;
    } else return;
    b.reason = .column;
    b.group.widget.doCallback();
}

fn headerHeight(b: *const Browser) Error!i32 {
    var h: i32 = 0;
    for (b.placed) |p| if (p.button) |button| {
        h = @max(h, (try button.widget.measure()).h);
    };
    return h;
}

fn columnsGrow(b: *const Browser) bool {
    return for (b.placed) |p| {
        if (p.grow > 0) break true;
    } else false;
}

/// The least that all columns need.
fn columnsWidth(b: *const Browser) i32 {
    var sum: i32 = 0;
    for (b.placed) |p| sum += if (p.grow > 0) p.least else p.base;
    return sum;
}

fn placeColumns(b: *Browser, room: i32) void {
    for (b.placed) |*p| {
        p.fixed = p.grow == 0;
        p.width = p.base;
    }
    // Those that would get too narrow do not take part in the next round.
    var again = true;
    while (again) {
        again = false;
        var left = room;
        var parts: i32 = 0;
        for (b.placed) |p| {
            left -= if (p.fixed) p.width else p.base;
            if (!p.fixed) parts += p.grow;
        }
        for (b.placed) |*p| if (!p.fixed) {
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
    var x = b.area.view.x - b.area.x;
    for (b.placed, b.widths) |p, *width| {
        width.* = p.width;
        if (p.button) |button| button.widget.resize(.init(x, b.header_area.y, p.width, b.header_area.h));
        x += p.width;
    }
}

/// The column that the mouse can make wider or narrower here.
fn edgeAtMouse(b: *const Browser) ?usize {
    var found: ?usize = null;
    var x = b.area.view.x - b.area.x;
    for (b.placed, 0..) |p, i| {
        x += p.width;
        // The last one is as wide as there is room for.
        if (i + 1 == b.placed.len and b.columnsGrow()) break;
        if (@abs(app.current.x - x) <= edge_reach) found = i;
    }
    return found;
}

fn pushEdge(b: *Browser, column: usize) void {
    b.push = .column_edge;
    app.current.is_click = false;
    b.resizing = .{
        .column = column,
        .x = app.current.x,
        .width = b.placed[column].width,
        .next_width = if (column + 1 < b.placed.len) b.placed[column + 1].width else 0,
    };
}

fn dragEdge(b: *Browser) void {
    const r = b.resizing;
    var by = @max(app.current.x - r.x, min_column - r.width);
    if (b.columnsGrow()) {
        // All are as wide as together before, so the next one changes, too.
        by = @min(by, r.next_width - min_column);
        for (b.placed) |*p| p.base = p.width;
        b.placed[r.column + 1].setBase(r.next_width - by);
    }
    b.placed[r.column].setBase(r.width + by);
    b.group.widget.relayout();
    b.group.widget.redraw();
}

/// Not above the vertical scrollbar, where nothing of the header is seen.
fn onHeader(b: *const Browser) bool {
    var seen = b.header_area;
    seen.w = b.area.view.w;
    return Widget.eventInside(seen);
}

fn setEdgeCursor(b: *Browser) void {
    b.group.widget.cursor = if (b.onHeader() and b.edgeAtMouse() != null) .we else null;
}

/// That of the item, or else that of the browser.
fn showRowTooltip(b: *Browser) Error!void {
    const w = &b.group.widget;
    if (Widget.eventInside(b.area.view)) if (try b.rowAtMouse()) |m| {
        const row = try b.item(m);
        const place: Rectangle = .init(b.area.view.x, b.area.view.y + m.y - b.area.y, b.area.view.w, try b.rowHeight(row));
        return Tooltip.enter(w, place, row.tooltip);
    };
    Tooltip.enter(w, .{}, "");
}

fn sendToHeader(b: *Browser, e: Event) bool {
    for (b.placed) |p| if (p.button) |button| {
        if (Widget.eventInside(button.widget.rect)) return button.widget.send(e);
    };
    return false;
}

/// How the functions in walk.zig see it.
const Rows = struct {
    b: *const Browser,

    pub fn children(r: Rows, path: []const u32) ?usize {
        if (r.b.source) |s| return s.vtable.children(s.context, path);
        var g = r.b.items;
        for (path) |i| g = item_widgets.rowsIn(g.children.items[i]) orelse return null;
        return g.children.items.len;
    }
    pub fn uniform(r: Rows) ?i32 {
        const s = r.b.source orelse return null;
        return if (s.flat) r.b.row_height else null;
    }
    pub fn row(r: Rows, path: []const u32) Error!walk.Row {
        const w = try r.b.itemAt(path);
        if (!w.visible()) return .{ .height = 0 };
        return .{ .height = try r.b.rowHeight(w), .open = w.flags.state };
    }
};

/// Goes through the rows that are inside of closed or hidden ones, too.
const AllRows = struct {
    rows: Rows,

    pub fn children(r: AllRows, path: []const u32) ?usize {
        return r.rows.children(path);
    }
    pub fn row(_: AllRows, _: []const u32) Error!walk.Row {
        return .{ .height = 1, .open = true };
    }
};

fn rowsOf(b: *const Browser) Rows {
    return .{ .b = b };
}

fn itemAt(b: *const Browser, path: []const u32) Error!*Widget {
    if (b.source) |s| return s.vtable.item(s.context, path);
    var g = b.items;
    for (path[0 .. path.len - 1]) |i| g = g.children.items[i].asGroup().?;
    return g.children.items[path[path.len - 1]];
}

fn rowHeight(b: *const Browser, w: *Widget) Error!i32 {
    if (b.row_height) |h| return h;
    // From measureRows().
    if (b.source == null and w.rect.h > 0) return w.rect.h;
    return @max(1, (try b.measureRow(w)).h);
}

fn measureRow(b: *const Browser, w: *Widget) Error!Widget.Size {
    return if (b.isLive(w)) w.measure() else item_widgets.measure(w, b.group.widget.style);
}

// Widgets that take events

fn isLive(b: *const Browser, w: *const Widget) bool {
    return b.source == null and !item_widgets.isPlain(w);
}

/// Those that can be seen. All groups around them are at 0, 0 of the browser.
fn placeLive(b: *Browser) Error!void {
    if (b.source != null) return;
    var it = b.first_visible;
    while (it) |m| : (it = try b.next(m)) {
        const y = b.area.view.y + m.y - b.area.y;
        if (y >= b.area.view.bottom()) break;
        const v = try b.item(m);
        if (!b.isLive(v)) continue;
        const left = b.indent(&m);
        const r: Rectangle = .init(b.area.view.x - b.area.x + left, y, @max(1, b.area.content.w - left), try b.rowHeight(v));
        v.layout_damage = v.layout_damage.with(.{ .x = r.x != v.rect.x, .y = r.y != v.rect.y, .w = r.w != v.rect.w, .h = r.h != v.rect.h });
        v.rect = r;
        if (!v.layout_damage.any()) continue;
        try v.layout();
        v.layout_damage = .{};
    }
    // The browser is done with it.
    b.items.widget.layout_damage = .{};
}

/// The row at the mouse if its widget takes events.
fn liveAtMouse(b: *const Browser) Error!?Mark {
    if (b.source != null or !Widget.eventInside(b.area.view)) return null;
    const m = try b.rowAtMouse() orelse return null;
    const v = try b.item(m);
    return if (b.isLive(v) and Widget.eventInside(v.rect)) m else null;
}

fn sendToRow(b: *Browser, e: Event) Error!bool {
    const m = try b.liveAtMouse() orelse return false;
    return (try b.item(m)).send(e);
}

/// If a widget in a row has the focus.
fn focusIsInside(b: *const Browser) bool {
    return b.items.widget.containsOptional(app.focus());
}

/// The arrow keys take the focus along, so that other keys work in the row at once. In
/// rows with several widgets it stays with the one at the same place, or else begins at
/// the first.
fn focusCurrent(b: *Browser) Error!void {
    const was_inside = b.focusIsInside();
    if (try b.currentItem()) |v| if (b.isLive(v)) {
        if (v.asGroup()) |g| if (!v.containsOptional(app.focus())) {
            const wanted = if (was_inside) focusedPart(app.focus().?) else null;
            g.focus_index = if (wanted) |i| (if (i < g.children.items.len) i else null) else null;
        };
        // Or else "up" would begin at the last one.
        const key = app.current.key;
        app.current.key = .none;
        defer app.current.key = key;
        // It was only placed if it could be seen.
        if (b.group.widget.layout_damage.any()) try b.group.widget.layout();
        if (v.containsOptional(app.focus()) or v.takeFocus()) return;
    };
    if (was_inside) app.setFocus(&b.group.widget);
}

/// Which widget of its row this is or is in.
fn focusedPart(focused: *Widget) ?usize {
    var part: ?*Widget = null;
    var w = focused;
    // The row is in "items" or in a Submenu.
    while (w.parent) |g| : (w = &g.widget) {
        if (g.widget.vtable == &items_vtable or item_widgets.isPlain(&g.widget)) break;
        part = w;
    }
    return if (part) |p| p.parent.?.find(p) else null;
}

/// Keys bubble up from the widgets to the browser, not to the next one in "items".
fn handleItems(w: *Widget, e: Event) bool {
    return switch (e) {
        .show, .hide, .activate, .deactivate => Group.handleWidget(w, e),
        .focus_change => true,
        else => false,
    };
}

const items_vtable: Widget.VTable = .{
    .draw = Group.drawWidget,
    .handle = handleItems,
    .layout = Group.layoutWidget,
    .measure = Group.measureWidget,
    .destroy = destroyItems,
};

fn destroyItems(w: *Widget) void {
    const g = w.asGroup().?;
    g.deinit();
    app.gpa.destroy(g);
}

fn exists(b: *const Browser, m: *const Mark) bool {
    for (m.path(), 0..) |i, level| if (i >= (b.rowsOf().children(m.path()[0..level]) orelse 0)) return false;
    return true;
}

/// The widget of a row. From a source it is only valid until it gives another.
/// Marks are only valid until rows are added or removed.
pub fn item(b: *const Browser, m: Mark) Error!*Widget {
    return b.itemAt(m.path());
}

/// The current one, and when many can be selected not always a selected one.
pub fn currentItem(b: *const Browser) Error!?*Widget {
    const m = b.current orelse return null;
    return if (b.exists(&m)) try b.item(m) else null;
}

/// The first of the rows that are shown.
pub fn first(b: *const Browser) Error!?Mark {
    return walk.first(b.rowsOf());
}
pub fn next(b: *const Browser, m: Mark) Error!?Mark {
    return walk.next(b.rowsOf(), m);
}
pub fn previous(b: *const Browser, m: Mark) Error!?Mark {
    return walk.previous(b.rowsOf(), m);
}

/// Where a widget in "items" is.
pub fn find(b: *const Browser, w: *const Widget) ?Mark {
    var reversed: [walk.max_depth]u32 = undefined;
    var n: usize = 0;
    var at = w;
    while (n < walk.max_depth) {
        const g = at.parent orelse return null;
        reversed[n] = @intCast(g.find(at).?);
        n += 1;
        if (g == b.items) {
            std.mem.reverse(u32, reversed[0..n]);
            return .init(reversed[0..n]);
        }
        at = &g.widget;
    }
    return null;
}

pub fn isSelected(b: *const Browser, m: Mark) Error!bool {
    if (!b.multiple) return if (b.current) |c| c.eql(&m) else false;
    return (try b.item(m)).flags.selected;
}

/// None of these functions call back. True if this changed anything.
pub fn setSelected(b: *Browser, m: Mark, on: bool) Error!bool {
    if (!b.multiple) return if (on) b.selectOnly(m) else if (try b.isSelected(m)) b.selectOnly(null) else false;
    const w = try b.item(m);
    if (w.flags.selected == on or w.flags.output or w.flags.inactive) return false;
    w.flags.selected = on;
    if (b.source) |s| s.vtable.flagsChanged(s.context, m.path(), w);
    b.group.widget.redraw();
    return true;
}

/// Makes this the current row, and the only one that is selected.
pub fn selectOnly(b: *Browser, wanted: ?Mark) Error!bool {
    var changed = false;
    if (b.multiple) select: {
        if (b.source) |s| if (s.vtable.deselectAll) |deselectAll| {
            const was = if (wanted) |v| try b.isSelected(v) else false;
            // Keeps it out of the count.
            if (was) _ = try b.setSelected(wanted.?, false);
            changed = deselectAll(s.context);
            if (wanted) |v| if (try b.setSelected(v, true) and !was) {
                changed = true;
            };
            break :select;
        };
        const all: AllRows = .{ .rows = b.rowsOf() };
        var it = try walk.first(all);
        while (it) |m| : (it = try walk.next(all, m)) {
            const on = if (wanted) |v| v.eql(&m) else false;
            if (try b.setSelected(m, on)) changed = true;
        }
    } else if (wanted) |v| {
        changed = if (b.current) |c| !c.eql(&v) else true;
    } else changed = b.current != null;
    b.setCurrent(wanted);
    return changed;
}

/// Selects or deselects all that are shown between two rows, including them.
fn selectRange(b: *Browser, from_mark: Mark, to: Mark, on: bool) Error!bool {
    const forward = from_mark.order(&to) != .gt;
    var changed = false;
    var it: ?Mark = if (forward) from_mark else to;
    const end = if (forward) to else from_mark;
    while (it) |m| : (it = try b.next(m)) {
        if (m.order(&end) == .gt) break;
        if (try b.setSelected(m, on)) changed = true;
    }
    return changed;
}

/// Moves the focus to a row.
pub fn setCurrent(b: *Browser, m: ?Mark) void {
    b.current = m;
    b.group.widget.redraw();
}

/// True if this changed anything. Only those that can have rows can be opened.
pub fn setOpen(b: *Browser, m: Mark, open: bool) Error!bool {
    if (b.rowsOf().children(m.path()) == null) return false;
    const w = try b.item(m);
    if (w.flags.state == open) return false;
    w.flags.state = open;
    if (b.source) |s| s.vtable.flagsChanged(s.context, m.path(), w);
    // The focus must not get lost in there.
    if (!open) if (b.current) |c| if (m.contains(&c) and !m.eql(&c)) b.setCurrent(m);
    if (!open and b.source == null and w.containsOptional(app.focus())) app.setFocus(&b.group.widget);
    b.rowsChanged();
    return true;
}

/// Opens what the row is in, and scrolls no more than needed to show it.
pub fn reveal(b: *Browser, m: Mark) Error!void {
    for (1..m.path().len) |n| _ = try b.setOpen(.init(m.path()[0..n]), true);
    // Not now, as the size may still change.
    b.wanted_in_view = m;
    b.group.widget.relayout();
}

fn show(b: *Browser, m: Mark) Error!void {
    const h = (try b.rowsOf().row(m.path())).height;
    b.area.reveal(.init(b.area.x, m.y, 0, h));
}

// Places

/// The width of one level of a tree.
fn boxWidth(b: *const Browser) i32 {
    return @as(i32, @intFromFloat(b.group.widget.style.get(.text_size))) | 1;
}

fn indent(b: *const Browser, m: *const Mark) i32 {
    return (m.level + @as(i32, @intFromBool(b.has_boxes))) * b.boxWidth();
}

fn measure(w: *const Widget) Error!Widget.Size {
    const b = from(@constCast(w));
    const s = w.style;
    const digit = try app.fonts.width(s.get(.text_font), s.get(.text_size), "0");
    const line = b.row_height orelse @as(i32, @intFromFloat(s.get(.text_size) + s.get(.leading) + 0.5));
    const inside = s.get(.box).inset(w.flags, .sized(1000, 1000));
    const text: i32 = @intFromFloat(@ceil(digit * @as(f32, @floatFromInt(b.columns))));
    var wanted: i32 = 0;
    for (b.placed) |p| wanted += p.wanted;
    return .{
        .w = @max(text, wanted) + Scrollbar.thickness + 1000 - inside.w,
        .h = line * b.rows + try b.headerHeight() + 1000 - inside.h,
    };
}

fn layout(w: *Widget) Error!void {
    const b = from(w);
    try Widget.layoutDefault(w);
    // Not when only the size or the position changed.
    if (b.items.widget.layout_damage.any()) {
        b.items.widget.layout_damage = .{};
        try b.measureRows();
        w.redraw();
    }
    var inside = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    const high = @min(try b.headerHeight(), inside.h);
    b.header_area = .init(inside.x, inside.y, inside.w, high);
    inside.setTop(inside.y + high);
    if (b.placed.len > 0) b.extent.w = b.columnsWidth();
    b.area.arrange(inside, b.extent);
    if (!b.area.view.isEmpty()) if (b.wanted_in_view) |wanted| {
        b.wanted_in_view = null;
        if (b.exists(&wanted)) if (try walk.locate(b.rowsOf(), wanted)) |m| {
            try b.show(m);
            b.area.arrange(inside, b.extent);
        };
    };
    b.placeColumns(b.area.content.w);
    b.first_visible = try walk.seek(b.rowsOf(), b.first_visible, b.area.y);
    try b.placeLive();
    for (b.group.children.items) |child| {
        if (child == &b.items.widget or !child.layout_damage.any()) continue;
        try child.layout();
        child.layout_damage = .{};
    }
}

/// Goes through all rows that are not in closed ones.
fn measureRows(b: *Browser) Error!void {
    const style = b.group.widget.style;
    const rows = b.rowsOf();
    // The width does not matter if there are columns.
    const measures = b.row_height == null or (b.placed.len == 0 and b.area.horizontal != .never);
    b.has_boxes = if (rows.uniform() != null) false else for (0..rows.children(&.{}) orelse 0) |i| {
        if (rows.children(&.{@intCast(i)}) != null) break true;
    } else false;
    b.first_visible = null;
    b.extent = .{ .w = 0, .h = 0 };
    if (b.current) |*m| if (!b.exists(m)) {
        b.current = null;
    };
    if (b.source == null) b.forgetHeights(b.items);
    b.area.setLine(b.row_height orelse @intFromFloat(style.get(.text_size) + style.get(.leading) + 0.5));
    if (rows.uniform()) |height| {
        b.extent.h = height * @as(i32, @intCast(rows.children(&.{}) orelse 0));
        return;
    }
    var it = try walk.first(rows);
    while (it) |m| {
        const w = try b.item(m);
        if (measures) {
            const size = try b.measureRow(w);
            if (b.source == null) {
                if (w.rect.h != size.h) w.layout_damage.h = true;
                w.rect.h = @max(1, size.h);
            }
            b.extent.w = @max(b.extent.w, size.w + b.indent(&m));
        }
        if (b.current) |*c| if (c.eql(&m)) {
            c.y = m.y;
        };
        b.extent.h = m.y + try b.rowHeight(w);
        if (m.y <= b.area.y) b.first_visible = m;
        it = try walk.next(rows, m);
    }
}

fn forgetHeights(b: *const Browser, g: *Group) void {
    for (g.children.items) |w| {
        // What is in a live one still has to be laid out.
        const change = w.layout_damage;
        w.layout_damage = if (b.isLive(w)) change.with(.{ .h = true }) else .{};
        w.rect.h = 0;
        if (item_widgets.rowsIn(w)) |sub| b.forgetHeights(sub);
    }
}

/// The row at the height of the mouse.
fn rowAtMouse(b: *const Browser) Error!?Mark {
    const y = app.current.y - b.area.view.y + b.area.y;
    if (y < 0) return b.first();
    return walk.seek(b.rowsOf(), b.first_visible, y);
}

/// If the mouse is on the box that opens and closes the row.
fn onBox(b: *const Browser, m: *const Mark) bool {
    if (b.rowsOf().children(m.path()) == null) return false;
    const right = b.area.view.x - b.area.x + b.indent(m);
    return app.current.x < right and app.current.x >= right - b.boxWidth();
}

// Events

fn handle(w: *Widget, e: Event) bool {
    return from(w).handleEvent(e) catch |err| {
        app.fail(err);
        return true;
    };
}

/// This may call back, so do nothing after it.
fn tell(b: *Browser, reason: Reason) void {
    const w = &b.group.widget;
    b.reason = reason;
    if (w.when.changed or reason == .activated) {
        w.flags.changed = false;
        return w.doCallback();
    }
    w.flags.changed = true;
}

/// For what is done at once. This may call back, so do nothing after it.
fn tellAndFinish(b: *Browser, reason: Reason) void {
    // The callback may destroy the browser.
    const told = b.group.widget.when.changed;
    b.tell(reason);
    if (!told) b.finish();
}

/// At the end of a click, or after a key. Do nothing after it.
fn finish(b: *Browser) void {
    const w = &b.group.widget;
    if (!w.when.release or !(w.flags.changed or w.when.not_changed)) return;
    w.flags.changed = false;
    w.doCallback();
}

fn handleEvent(b: *Browser, e: Event) Error!bool {
    const w = &b.group.widget;
    switch (e) {
        .focus, .unfocus => {
            w.redraw();
            return true;
        },
        .focus_change => return true,
        .enter, .move => {
            b.setEdgeCursor();
            if (b.area.send(e) or (b.onHeader() and b.sendToHeader(e)) or try b.sendToRow(e)) return true;
            _ = Widget.handleDefault(w, e);
            try b.showRowTooltip();
            return true;
        },
        .shortcut => {
            for (b.placed) |p| if (p.button) |button| {
                if (w.reallyVisible() and button.widget.send(e)) return true;
            };
            if (b.source != null or !w.reallyVisible()) return false;
            var it = b.first_visible;
            while (it) |m| : (it = try b.next(m)) {
                if (m.y >= b.area.y + b.area.view.h) break;
                const v = try b.item(m);
                if (b.isLive(v) and v.send(e)) return true;
            }
            return false;
        },
        .dnd_drag => return b.sendToRow(e),
        .mouse_wheel => return b.area.send(e) or b.area.turn(app.current.dx, app.current.dy),
        .push => {
            if (w.isPushed()) return true;
            if (b.onHeader()) {
                b.pushEdge(b.edgeAtMouse() orelse return b.sendToHeader(e));
                return true;
            }
            if (!Widget.eventInside(b.area.view)) return b.area.send(e);
            if (try b.liveAtMouse()) |m| if ((try b.item(m)).send(e)) {
                if (!b.exists(&m)) return true;
                // With many the selection is only for clicks beside the widgets.
                if (b.multiple) b.setCurrent(m) else if (try b.selectOnly(m)) b.tell(.selected);
                return true;
            };
            try b.pushed();
            return true;
        },
        .drag => {
            if (b.push == .column_edge) b.dragEdge() else try b.dragged();
            return true;
        },
        .release => {
            if (w.isPushed()) return true;
            try b.released();
            return true;
        },
        .key => return b.handleKey(),
        .show, .hide, .activate, .deactivate => return Group.handleWidget(w, e),
        else => return Widget.handleDefault(w, e),
    }
}

fn pushed(b: *Browser) Error!void {
    const m = app.current.modifiers;
    const adds = b.multiple and (m.ctrl or m.shift);
    b.push = .select;
    if (adds) app.current.is_click = false;
    const here = try b.rowAtMouse() orelse {
        // Below the last one.
        app.current.is_click = false;
        app.current.clicks = 0;
        if (!adds and try b.selectOnly(null)) b.tell(.selected);
        return;
    };
    if (b.onBox(&here)) {
        b.push = .open_box;
        // With only one selected row this would select it.
        if (b.multiple) b.setCurrent(here);
        b.pushed_box = here;
        b.group.widget.redraw();
        return;
    }
    // Only the second click on the same row is a double click.
    if (b.current == null or !b.current.?.eql(&here)) app.current.clicks = 0;
    var changed = false;
    if (!adds) {
        changed = try b.selectOnly(here);
    } else {
        app.current.clicks = 0;
        if (m.ctrl and try b.isSelected(here)) b.push = .deselect;
        const start = if (m.shift) b.current orelse here else here;
        changed = try b.selectRange(start, here, b.push == .select);
        b.setCurrent(here);
    }
    try b.show(here);
    if (changed) b.tell(.selected);
}

fn dragged(b: *Browser) Error!void {
    const here = try b.rowAtMouse();
    if (b.push == .open_box) return b.group.widget.redraw();
    const start = b.current orelse return;
    const to = here orelse try b.last() orelse return;
    if (to.eql(&start)) return;
    app.current.clicks = 0;
    const changed = if (b.multiple) try b.selectRange(start, to, b.push == .select) else try b.selectOnly(to);
    b.setCurrent(to);
    try b.show(to);
    if (changed) b.tell(.selected);
}

fn released(b: *Browser) Error!void {
    const was = b.push;
    b.push = .nothing;
    b.group.widget.redraw();
    if (was == .column_edge) return b.setEdgeCursor();
    if (was == .open_box) {
        const m = b.pushed_box;
        app.current.is_click = false;
        const here = try b.rowAtMouse() orelse return;
        if (here.eql(&m) and b.onBox(&m)) try b.toggle(m);
        return;
    }
    const m = b.current orelse return b.finish();
    if (app.current.clicks == 0) return b.finish();
    // Else a third click would be another double click.
    app.current.is_click = false;
    if (b.rowsOf().children(m.path()) != null) return b.toggle(m);
    b.tell(.activated);
}

fn toggle(b: *Browser, m: Mark) Error!void {
    if (!try b.setOpen(m, !(try b.item(m)).flags.state)) return;
    b.toggled = m;
    b.tellAndFinish(.opened);
}

fn last(b: *const Browser) Error!?Mark {
    if (b.extent.h == 0) return null;
    return walk.seek(b.rowsOf(), b.first_visible, b.extent.h - 1);
}

fn handleKey(b: *Browser) Error!bool {
    const w = &b.group.widget;
    const m = app.current.modifiers;
    const key = app.current.key;
    if (key.character()) |c| {
        // It got the key already, or gets the focus now.
        if (b.focusIsInside()) return false;
        if (c == ' ') if (try b.currentItem()) |v| if (b.isLive(v) and v.takeFocus()) {
            return if (app.focus()) |f| f.send(.key) else true;
        };
        if (!b.multiple) return false;
        if (c == ' ') {
            const here = b.current orelse return false;
            _ = try b.setSelected(here, !try b.isSelected(here));
        } else if (c == 'a' and m.ctrl) {
            // All, or none with shift.
            var changed = false;
            if (m.shift) {
                const here = b.current;
                changed = try b.selectOnly(null);
                b.setCurrent(here);
            } else if (try b.first()) |start| changed = try b.selectRange(start, (try b.last()).?, true);
            if (!changed) return true;
        } else return false;
        b.tellAndFinish(.selected);
        return true;
    }
    if (key == .enter or key == .keypad_enter) {
        if (!w.when.enter_key or b.current == null) return false;
        b.tell(.activated);
        return true;
    }
    if (m.alt or m.meta) return false;
    const page = @max(1, b.area.view.h - @as(i32, @intFromFloat(b.area.vertical_bar.slider.number.line())));
    // The y of the current one is only right if there were no changes.
    if (w.layout_damage.any()) try w.layout();
    const here: ?Mark = if (b.current) |c| try walk.locate(b.rowsOf(), c) else null;
    var to: ?Mark = null;
    if (here) |c| switch (key) {
        .up => to = try b.previous(c),
        .down => to = try b.next(c),
        .home => to = try b.first(),
        .end => to = try b.last(),
        .page_up => to = try walk.seek(b.rowsOf(), c, @max(0, c.y - page)),
        .page_down => to = try walk.seek(b.rowsOf(), c, c.y + page) orelse try b.last(),
        .left, .right => {
            const open = (try b.item(c)).flags.state;
            const inside = b.rowsOf().children(c.path());
            if (inside != null and open == (key == .left)) {
                try b.toggle(c);
                return true;
            }
            if (key == .right and (inside orelse 0) > 0) to = try b.next(c);
            if (key == .left and c.level > 0) to = try walk.locate(b.rowsOf(), .init(c.path()[0..c.level]));
            if (to == null) {
                // Nothing to open or close here.
                const line = b.area.vertical_bar.slider.number.line();
                b.area.scrollBy(if (key == .left) -line else line, 0);
                return true;
            }
        },
        else => return false,
    } else switch (key) {
        .up, .down, .home, .page_up, .page_down => to = b.first_visible,
        .end => to = try b.last(),
        else => return false,
    }
    // At the end it stays here, instead of moving the focus to other widgets.
    const target = to orelse return true;
    var changed = false;
    if (b.multiple and m.shift) {
        changed = try b.selectRange(here orelse target, target, true);
        b.setCurrent(target);
    } else if (b.multiple and m.ctrl) {
        b.setCurrent(target);
    } else changed = try b.selectOnly(target);
    try b.show(target);
    try b.focusCurrent();
    if (changed) b.tellAndFinish(.selected);
    return true;
}

// Appearance

fn draw(w: *Widget, c: *Canvas) Error!void {
    const b = from(w);
    const own = w.damage.own();
    w.flags.highlight = false;
    if (own) try w.drawBox(c);
    if (own or b.items.widget.damage.any()) {
        try c.pushClip(b.area.view);
        defer c.popClip();
        try b.drawRows(c);
        b.items.widget.damage = .{};
    }
    try b.drawHeader(c, own);
    try b.area.draw(c, own);
}

fn drawHeader(b: *Browser, c: *Canvas, own: bool) Error!void {
    const strip = b.header_area;
    if (strip.h <= 0) return;
    const view = b.area.view;
    var x = view.x;
    {
        try c.pushClip(.init(view.x, strip.y, view.w, strip.h));
        defer c.popClip();
        for (b.placed) |p| {
            const w = &(p.button orelse continue).widget;
            x = @min(w.rect.right(), view.right());
            if (own) w.damage = .{ .all = true, .expose = true };
            if (w.damage.any()) try Group.drawChild(w, c);
        }
    }
    if (!own) return;
    c.color = b.group.widget.style.get(.button_color);
    c.fillRect(.init(x, strip.y, strip.right() - x, strip.h));
}

fn drawRows(b: *Browser, c: *Canvas) Error!void {
    const w = &b.group.widget;
    const view = b.area.view;
    const width = @max(view.w, b.area.content.w);
    c.color = w.style.get(.color);
    c.fillRect(view);
    var it = b.first_visible;
    while (it) |m| {
        const y = view.y + m.y - b.area.y;
        if (y >= view.bottom()) break;
        const v = try b.item(m);
        const h = try b.rowHeight(v);
        const left = b.indent(&m);
        const r: Rectangle = .init(view.x - b.area.x + left, y, width - left, h);
        const is_current = if (b.current) |current| current.eql(&m) else false;
        {
            // Columns begin at the same place on all levels.
            if (b.widths.len > 0) b.widths[0] -= left;
            defer if (b.widths.len > 0) {
                b.widths[0] += left;
            };
            const outer = label_text.column_widths;
            defer label_text.column_widths = outer;
            label_text.column_widths = b.widths;
            const selected = if (b.multiple) v.flags.selected else is_current;
            if (b.isLive(v)) {
                if (selected) {
                    // Light, as the widgets have their own colors for text.
                    c.color = w.style.get(.color).lerp(w.style.get(.selection_color), 0.25);
                    c.fillRect(r);
                }
                v.flags.inactive_r = v.flags.inactive or !w.reallyActive();
                // What is behind it was drawn just now.
                v.damage = .{ .all = true, .expose = true };
                label_text.column_widths = outer;
                try Group.drawChild(v, c);
            } else try item_widgets.draw(v, c, r, w.style, .{
                .selected = selected,
                .inactive = !w.reallyActive(),
            });
        }
        const open = v.flags.state;
        if (is_current and w.isFocused()) c.focusRect(.init(@max(r.x, view.x), y, @min(r.right(), view.right()) - @max(r.x, view.x), h));
        b.drawLines(c, &m, .init(view.x - b.area.x, y, left, h), open);
        it = try b.next(m);
    }
}

/// What is to the left of a row.
fn drawLines(b: *const Browser, c: *Canvas, m: *const Mark, r: Rectangle, open: bool) void {
    const size = b.boxWidth();
    const rows = b.rowsOf();
    const style = b.group.widget.style;
    c.color = style.get(.text_color).lerp(style.get(.color), 0.5);
    const middle = r.y + @divTrunc(r.h - 1, 2);
    var x = r.x + @divTrunc(size, 2);
    var level: usize = if (b.has_boxes) 0 else 1;
    while (level <= m.level) : (level += 1) {
        const goes_on = m.indexes[level] + 1 < rows.children(m.indexes[0..level]) orelse 0;
        const own = level == m.level;
        if (b.shows_lines) {
            const begins = m.level == 0 and m.indexes[0] == 0;
            const top = if (own and begins) middle else r.y;
            const bottom = if (goes_on) r.bottom() else if (own) middle + 1 else top;
            c.fillRect(.init(x, top, 1, bottom - top));
            if (own) c.fillRect(.init(x, middle, size - @divTrunc(size, 2), 1));
        }
        if (own and rows.children(m.path()) != null) {
            const box: Rectangle = .init(x - 4, middle - 4, 9, 9);
            const lines = c.color;
            const held = b.push == .open_box and b.pushed_box.eql(m) and b.onBox(m);
            c.color = if (held) .gray75 else style.get(.color);
            c.fillRect(box);
            c.color = lines;
            c.strokeRect(box);
            c.color = style.get(.text_color);
            c.fillRect(.init(box.x + 2, middle, 5, 1));
            if (!open) c.fillRect(.init(x, box.y + 2, 1, 5));
            c.color = lines;
        }
        x += size;
    }
}
