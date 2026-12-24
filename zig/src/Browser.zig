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
//! A source can have widgets that work, too, see Source.Widgets. The browser has only as many
//! of them as there are rows to be seen. All rows are as high as the first one, unless
//! Widgets.height tells it or Widgets.measures_each is set.

const std = @import("std");
const app = @import("app.zig");
const Button = @import("Button.zig");
const Columns = @import("Columns.zig");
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
        /// For rows with widgets that take clicks and keys.
        widgets: ?*const Widgets = null,
    };

    /// Makes widgets and fills them for a row. They go on to other rows when the user scrolls.
    /// `item` still tells if the row is open, selected or hidden, but is not drawn.
    ///
    /// The browser owns the widgets. These rows are as high as `height` says, or as they measure with
    /// `measures_each`. Without these all of them are as high as row_height, or else as high as the first one
    /// measures. In a callback Browser.find() tells the row, and
    /// rowsChanged() may be called at once.
    pub const Widgets = struct {
        /// Adds one widget to the group, such as a Group with a layout.
        create: *const fn (*anyopaque, *Group) Error!*Widget,
        /// Sets everything that is different from row to row. Also called after rowsChanged(), so do
        /// not set a text that is there already, as that moves the cursor.
        fill: *const fn (*anyopaque, []const u32, *Widget) Error!void,
        /// Which rows have them. The others show their `item`. Null is for all.
        has: ?*const fn (*anyopaque, []const u32) bool = null,
        /// For rows of different heights. A row is hidden if this is 0. Every row that is not inside of a closed
        /// one is asked for its height when the rows changed.
        height: ?*const fn (*anyopaque, []const u32) i32 = null,
        /// Without a `height`: every row is as high as its own widget measures, and at least as high as row_height.
        /// If that changes later, such as when a part of it is hidden, the row does, too. To find out, one
        /// widget is filled for every row that is not inside of a closed one when the rows changed. So this is
        /// for thousands of rows, but not for millions.
        measures_each: bool = false,
    };

    fn ignoreFlags(_: *anyopaque, _: []const u32, _: *Widget) void {}
};

/// Tabs in the labels of the rows go on to the next column. As in all labels
/// @r; puts what follows at the right, until @l; or @c;.
pub const Column = Columns.Column;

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
/// The rows, unless there is a source. Then it has the widgets of the source.
items: *Group,
/// Call rowsChanged() after changing this.
source: ?Source = null,
/// Call rowsChanged() after setting this. Then rows need not be measured. With Widgets.measures_each
/// it is the least height.
row_height: ?i32 = null,
/// If more than one row can be selected.
multiple: bool = false,
/// If set the user can drag the selected rows. With `multiple` a row must be selected before that, as
/// dragging the mouse over others selects them.
dragging: ?Dragging = null,
/// If set the user can put the selected rows elsewhere in the browser with the mouse, also into other
/// parents. A line or a frame shows where. As with `dragging` a row must be selected before that if there is
/// `multiple`. The escape key ends it. If there is `dragging`, too, that begins when the mouse leaves the browser.
/// Alt with the arrow keys moves them, too: left out of their parent, and right into the one before them.
moving: ?Moving = null,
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
heads: Columns = .{},
/// The widgets of the source.
pool: std.ArrayList(Pooled) = .empty,
pool_source: ?Source = null,
/// What the widgets of the rows measure, for Source.Widgets.measures_each. Those of closed rows may be missing.
sizes: std.HashMapUnmanaged(Mark, Widget.Size, MarkContext, 80) = .empty,
must_measure_each: bool = true,
restyled: u32 = 0,
/// What the first of them measures.
pooled_size: Widget.Size = .{ .w = 0, .h = 0 },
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
landing: ?Landing = null,
/// How many rows are moved, without those that are inside of others.
moved_count: usize = 0,
/// If there is a timeout for scrolling.
scrolls: bool = false,
pushed_box: Mark = .{},

const Pooled = struct {
    widget: *Widget,
    /// The row it is for now, if any.
    mark: ?Mark = null,
    is_filled: bool = false,
    /// Only used while placing them.
    is_seen: bool = false,
};

const MarkContext = struct {
    pub fn hash(_: MarkContext, m: Mark) u64 {
        return std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(m.path()));
    }
    pub fn eql(_: MarkContext, a: Mark, b: Mark) bool {
        return a.eql(&b);
    }
};

/// For rows that can be dragged to other widgets and programs.
pub const Dragging = struct {
    context: *anyopaque,
    /// Calls app.startDrag or app.startDragFiles for what is selected, with the widget of the browser.
    /// False if there is nothing to drag, then the mouse selects rows as without this.
    start: *const fn (*anyopaque, *Browser) app.Error!bool,
};

/// For rows that the user can put elsewhere.
pub const Moving = struct {
    context: ?*anyopaque = null,
    /// Puts the selected rows, together and in the same order, where the mark is. That is in front of the row which is there
    /// now, or after the last one in that parent. Rows inside of selected ones go along with those.
    /// Must not destroy the browser.
    move: *const fn (?*anyopaque, *Browser, Mark) app.Error!void,
    /// If the rows may go there. Null is for everywhere.
    accepts: ?*const fn (?*anyopaque, *Browser, Mark) bool = null,

    /// For the rows in "items", so without a source. Calls moveSelected().
    pub const own_rows: Moving = .{ .move = moveOwn };
    fn moveOwn(_: ?*anyopaque, b: *Browser, to: Mark) app.Error!void {
        try b.moveSelected(to);
    }
};

/// Where rows would go: a line this far from the top, or a frame around a parent of this height.
const Landing = struct { to: Mark, y: i32, h: i32 = 0 };

/// With "hold" a row is dragged when the mouse moves. It is "stopped" after the escape key.
const Push = enum { nothing, open_box, select, deselect, hold, move, stopped, column_edge };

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
    b.area.mirrors = true;
    try parent.add(w);
    return b;
}

fn from(w: *Widget) *Browser {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const b = from(w);
    b.heads.deinit();
    b.pool.deinit(app.gpa);
    b.sizes.deinit(app.gpa);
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
    for (b.pool.items) |*p| p.is_filled = false;
    b.must_measure_each = true;
    b.measureAgain();
}

fn measureAgain(b: *Browser) void {
    b.items.widget.relayout();
    b.group.widget.redraw();
}

// Columns

/// Replaces all columns, also the widths that the user has chosen. Copies the
/// labels.
pub fn setColumns(b: *Browser, columns: []const Column) Error!void {
    try b.heads.set(&b.group, columns, headerClicked, b);
    if (b.push == .column_edge) b.push = .nothing;
    b.measureAgain();
}

/// The button above a column, for another style or callback.
pub fn header(b: *const Browser, column: usize) ?*Button {
    return b.heads.list[column].button;
}

/// As it is shown, which the user may have changed.
pub fn columnWidth(b: *const Browser, column: usize) i32 {
    return b.heads.list[column].width;
}

fn headerClicked(w: *Widget, data: ?*anyopaque) void {
    const b: *Browser = @ptrCast(@alignCast(data.?));
    b.chosen_column = b.heads.indexOf(w) orelse return;
    b.reason = .column;
    b.group.widget.doCallback();
}

fn setEdgeCursor(b: *Browser) void {
    b.group.widget.cursor = if (b.heads.isBelowMouse(&b.area) and b.heads.edgeAtMouse(&b.area) != null) .we else null;
}

/// That of the item, or else that of the browser.
fn showRowTooltip(b: *Browser) Error!void {
    const w = &b.group.widget;
    if (Widget.eventInside(b.area.view)) if (try b.rowAtMouse()) |m| {
        const row = try b.item(m);
        const place: Rectangle = .init(b.area.view.x, b.area.view.y + m.y - b.area.y, b.area.view.w, try b.rowHeight(&m, row));
        return Tooltip.enter(w, place, row.tooltip);
    };
    Tooltip.enter(w, .{}, "");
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
        if (!s.flat) return null;
        if (s.vtable.widgets) |kit| if (kit.height != null or kit.measures_each) return null;
        if (r.b.row_height) |h| return h;
        const kit = s.vtable.widgets orelse return null;
        return if (kit.has == null) r.b.pooledHeight() else null;
    }
    pub fn row(r: Rows, path: []const u32) Error!walk.Row {
        const w = try r.b.itemAt(path);
        if (!w.visible()) return .{ .height = 0 };
        return .{ .height = try r.b.rowHeight(&.init(path), w), .open = w.flags.state };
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

/// The widget is that of item().
fn rowHeight(b: *const Browser, m: *const Mark, w: *Widget) Error!i32 {
    if (b.isPooled(m)) if (b.source.?.vtable.widgets.?.height) |height| {
        return std.math.clamp(height(b.source.?.context, m.path()), 0, 1 << 20);
    };
    if (b.measuresEach() and b.isPooled(m)) return b.ownHeight(m);
    if (b.row_height) |h| return h;
    if (b.isPooled(m)) return b.pooledHeight();
    // From measureRows().
    if (b.source == null and 0 < w.rect.h) return w.rect.h;
    return @max(1, (try b.measureRow(w)).h);
}

fn measureRow(b: *const Browser, w: *Widget) Error!Widget.Size {
    return if (b.isLive(w)) w.measure() else item_widgets.measure(w, b.group.widget.style);
}

// Widgets that take events

fn hasWidgets(b: *const Browser) bool {
    return if (b.source) |s| s.vtable.widgets != null else false;
}

fn isLive(b: *const Browser, w: *const Widget) bool {
    return b.source == null and !item_widgets.isPlain(w);
}

/// The widget of this row if it takes events. For one from a source it has to be in sight.
fn liveWidget(b: *const Browser, m: *const Mark) Error!?*Widget {
    if (b.source != null) return if (b.pooledFor(m)) |p| p.widget else null;
    const w = try b.item(m.*);
    return if (b.isLive(w)) w else null;
}

/// Those that can be seen. All groups around them are at 0, 0 of the browser.
fn placeLive(b: *Browser) Error!void {
    if (b.source != null) return b.placePooled();
    var it = b.first_visible;
    while (it) |m| : (it = try b.next(m)) {
        const y = b.area.view.y + m.y - b.area.y;
        if (b.area.view.bottom() <= y) break;
        const v = try b.item(m);
        if (!b.isLive(v)) continue;
        const left = b.indent(&m);
        try placeRow(v, .init(b.area.view.x - b.area.x + b.leftOf(left), y, @max(1, b.area.content.w - left), try b.rowHeight(&m, v)));
    }
    // The browser is done with it.
    b.items.widget.layout_damage = .{};
}

fn placeRow(v: *Widget, r: Rectangle) Error!void {
    v.layout_damage = v.layout_damage.with(.{ .x = r.x != v.rect.x, .y = r.y != v.rect.y, .w = r.w != v.rect.w, .h = r.h != v.rect.h });
    v.rect = r;
    if (!v.layout_damage.any()) return;
    try v.layout();
    v.layout_damage = .{};
}

// Widgets of a source

fn isPooled(b: *const Browser, m: *const Mark) bool {
    const s = b.source orelse return false;
    const kit = s.vtable.widgets orelse return false;
    return if (kit.has) |has| has(s.context, m.path()) else true;
}

fn measuresEach(b: *const Browser) bool {
    const s = b.source orelse return false;
    const kit = s.vtable.widgets orelse return false;
    return kit.height == null and kit.measures_each;
}

/// See Source.Widgets.measures_each. Only layout measures, all others see what it found.
fn ownHeight(b: *const Browser, m: *const Mark) i32 {
    const h = if (b.sizes.get(m.*)) |size| size.h else 0;
    return std.math.clamp(@max(h, b.row_height orelse 1), 1, 1 << 20);
}

/// If the row has no widget now then one that is free is filled for that.
fn sizeOf(b: *Browser, m: *const Mark) Error!Widget.Size {
    if (b.sizes.get(m.*)) |size| return size;
    const p = b.pooledFor(m) orelse try b.sparePooled();
    if (p.mark != null) {
        try b.fillPooled(p);
    } else {
        const s = b.source.?;
        try s.vtable.widgets.?.fill(s.context, m.path(), p.widget);
    }
    const size = try p.widget.measure();
    try b.sizes.put(app.gpa, m.*, size);
    return size;
}

/// If the widgets that have a row now do not measure what it was made for. They can have changed, or
/// something else was filled in.
fn sizesChanged(b: *Browser) Error!bool {
    if (!b.measuresEach()) return false;
    var changed = false;
    for (b.pool.items) |*p| if (p.mark) |m| {
        const known = b.sizes.getPtr(m) orelse continue;
        const size = try p.widget.measure();
        if (std.meta.eql(size, known.*)) continue;
        known.* = size;
        changed = true;
    };
    return changed;
}

fn pooledHeight(b: *const Browser) i32 {
    return @max(1, b.pooled_size.h);
}

fn pooledFor(b: *const Browser, m: *const Mark) ?*Pooled {
    for (b.pool.items) |*p| if (p.mark) |*mark| if (mark.eql(m)) return p;
    return null;
}

/// What the user is busy with stays in its row, also when that is scrolled away.
fn isBusy(p: *const Pooled) bool {
    return p.widget.containsOptional(app.focus()) or p.widget.containsOptional(app.pushed()) or app.isCallbackPending(p.widget);
}

fn takeFromRow(p: *Pooled) void {
    p.mark = null;
    p.is_filled = false;
    // Or else the next row would look as if the mouse was there.
    p.widget.throwFocus();
    p.widget.hide();
}

fn sparePooled(b: *Browser) Error!*Pooled {
    for (b.pool.items) |*p| if (p.mark == null) return p;
    const s = b.source.?;
    try b.pool.ensureUnusedCapacity(app.gpa, 1);
    const w = try s.vtable.widgets.?.create(s.context, b.items);
    b.pool.appendAssumeCapacity(.{ .widget = w });
    w.hide();
    return &b.pool.items[b.pool.items.len - 1];
}

fn fillPooled(b: *Browser, p: *Pooled) Error!void {
    // What was typed there comes first.
    if (p.is_filled or app.isCallbackPending(p.widget)) return;
    const s = b.source.?;
    try s.vtable.widgets.?.fill(s.context, p.mark.?.path(), p.widget);
    p.is_filled = true;
}

/// Before rows are measured.
fn checkPool(b: *Browser) void {
    const same = if (b.pool_source) |old| if (b.source) |new| old.context == new.context and old.vtable == new.vtable else false else b.source == null;
    if (!same) {
        if (0 < b.pool.items.len) b.keepFocus(&b.items.widget);
        for (b.pool.items) |p| p.widget.destroy();
        b.pool.clearRetainingCapacity();
        b.must_measure_each = true;
        b.pool_source = b.source;
    }
    for (b.pool.items) |*p| if (p.mark) |*m| {
        if (b.exists(m) and b.isPooled(m)) continue;
        b.keepFocus(p.widget);
        takeFromRow(p);
    };
}

/// Takes the focus from something whose row is gone. Does not call back, as this may be
/// while the widgets get their places.
fn keepFocus(b: *Browser, w: *Widget) void {
    const f = app.focus() orelse return;
    if (!w.contains(f)) return;
    _ = app.cancelPendingCallback(f);
    app.setFocus(&b.group.widget);
}

/// All are as high as this one.
fn measurePooled(b: *Browser, m: *const Mark) Error!void {
    const p = b.pooledFor(m) orelse spare: {
        const p = try b.sparePooled();
        p.mark = m.*;
        break :spare p;
    };
    try b.fillPooled(p);
    b.pooled_size = try p.widget.measure();
    if (b.row_height == null) b.area.setLine(b.pooledHeight());
}

fn placePooled(b: *Browser) Error!void {
    defer b.items.widget.layout_damage = .{};
    if (b.source.?.vtable.widgets == null) return;
    const view = b.area.view;
    for (b.pool.items) |*p| p.is_seen = false;
    for ([_]bool{ false, true }) |takes| {
        var it = b.first_visible;
        while (it) |m| : (it = try b.next(m)) {
            const y = view.y + m.y - b.area.y;
            if (view.bottom() <= y) break;
            if (!b.isPooled(&m)) continue;
            const p = b.pooledFor(&m) orelse if (takes) try b.sparePooled() else continue;
            p.is_seen = true;
            if (!takes) continue;
            if (p.mark == null) p.mark = m;
            try b.fillPooled(p);
            p.widget.show();
            const left = b.indent(&m);
            try placeRow(p.widget, .init(view.x - b.area.x + b.leftOf(left), y, @max(1, b.area.content.w - left), try b.rowHeight(&m, try b.item(m))));
        }
        if (takes) break;
        // First all that are free, so that no more are made than needed.
        for (b.pool.items) |*p| if (p.mark != null and !p.is_seen) {
            if (!isBusy(p)) {
                takeFromRow(p);
                continue;
            }
            try b.fillPooled(p);
            // Where no click gets.
            try placeRow(p.widget, .init(p.widget.rect.x, -p.widget.rect.h, p.widget.rect.w, p.widget.rect.h));
        };
    }
}

/// Scrolls to the row if its widgets are not there.
fn wantLive(b: *Browser, m: *const Mark) Error!?*Widget {
    if (b.isPooled(m)) {
        if (try walk.locate(b.rowsOf(), m.*)) |here| try b.show(here);
        try b.layoutNow();
    }
    return b.liveWidget(m);
}

fn layoutNow(b: *Browser) Error!void {
    const w = &b.group.widget;
    if (w.layout_damage.any()) try w.layout();
}

/// The row at the mouse if its widget takes events.
fn liveAtMouse(b: *const Browser) Error!?Mark {
    if (!Widget.eventInside(b.area.view)) return null;
    const m = try b.rowAtMouse() orelse return null;
    const v = try b.liveWidget(&m) orelse return null;
    return if (Widget.eventInside(v.rect)) m else null;
}

fn sendToRow(b: *Browser, e: Event) Error!bool {
    const m = try b.liveAtMouse() orelse return false;
    return (try b.liveWidget(&m)).?.send(e);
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
    const part = if (was_inside) focusedPart(app.focus().?) else null;
    if (try b.currentLive()) |v| {
        // For others, such as menus, it is what was chosen.
        if (v.asGroup()) |g| if (v.vtable.handle == &Group.handleWidget and !v.containsOptional(app.focus())) {
            g.focus_index = if (part) |i| (if (i < g.children.items.len) i else null) else null;
        };
        // Or else "up" would begin at the last one.
        const key = app.current.key;
        app.current.key = .none;
        defer app.current.key = key;
        // It was only placed if it could be seen.
        try b.layoutNow();
        if (v.containsOptional(app.focus()) or v.takeFocus()) return;
    }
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

/// If it is in a row that is selected, but not that row itself.
fn isInSelected(b: *const Browser, m: *const Mark) Error!bool {
    for (1..m.level + 1) |n| if (try b.isSelected(.init(m.path()[0..n]))) return true;
    return false;
}

/// The next selected row that is not inside of another one. Also goes through closed ones.
fn nextMoved(b: *const Browser, after: ?Mark) Error!?Mark {
    if (!b.multiple) {
        const m = b.current orelse return null;
        return if (after == null and b.exists(&m)) m else null;
    }
    const all: AllRows = .{ .rows = b.rowsOf() };
    var it = if (after) |m| try walk.next(all, m) else try walk.first(all);
    while (it) |m| : (it = try walk.next(all, m)) if (try b.isSelected(m) and !try b.isInSelected(&m)) return m;
    return null;
}

/// Puts the selected rows of "items" where the mark is, see Moving. Opens the parent they are in then.
pub fn moveSelected(b: *Browser, to: Mark) Error!void {
    std.debug.assert(b.source == null);
    if (try b.isInSelected(&to)) return;
    var moved: std.ArrayList(*Widget) = .empty;
    defer moved.deinit(app.gpa);
    var it = try b.nextMoved(null);
    while (it) |m| : (it = try b.nextMoved(m)) try moved.append(app.gpa, try b.item(m));
    const parent = if (to.level == 0) b.items else (try b.item(.init(to.path()[0..to.level]))).asGroup().?;
    const current = try b.currentItem();
    const siblings = parent.children.items;
    // What they will be in front of.
    const behind = for (siblings[@min(to.indexes[to.level], siblings.len)..]) |w| {
        if (std.mem.indexOfScalar(*Widget, moved.items, w) == null) break w;
    } else null;
    // Either all of them are moved or none.
    try parent.children.ensureUnusedCapacity(app.gpa, moved.items.len);
    for (moved.items) |w| try parent.insert(w, if (behind) |other| parent.find(other).? else parent.children.items.len);
    if (parent != b.items) parent.widget.flags.state = true;
    b.first_visible = null;
    b.rowsChanged();
    b.setCurrent(if (current) |w| b.find(w) else null);
    if (b.current) |m| try b.reveal(m);
}

fn exists(b: *const Browser, m: *const Mark) bool {
    for (m.path(), 0..) |i, level| if ((b.rowsOf().children(m.path()[0..level]) orelse 0) <= i) return false;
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

fn currentLive(b: *Browser) Error!?*Widget {
    const m = b.current orelse return null;
    return if (b.exists(&m)) b.wantLive(&m) else null;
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

/// Which row a widget in "items" is in, or one that the source has made.
pub fn find(b: *const Browser, w: *const Widget) ?Mark {
    if (b.source != null) {
        for (b.pool.items) |p| if (p.widget.contains(w)) return p.mark;
        return null;
    }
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
    if (!open) if (app.focus()) |f| if (b.items.widget.contains(f)) if (b.find(f)) |inner| {
        if (m.contains(&inner) and !m.eql(&inner)) app.setFocus(&b.group.widget);
    };
    b.measureAgain();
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

/// Where a row begins that is that far inside. From right to left the boxes are at its other end.
fn leftOf(_: *const Browser, inside: i32) i32 {
    return if (app.right_to_left) 0 else inside;
}

fn measure(w: *const Widget) Error!Widget.Size {
    const b = from(@constCast(w));
    const s = w.style;
    const digit = try app.fonts.width(s.get(.text_font), s.get(.text_size), "0");
    const line = b.row_height orelse @as(i32, @intFromFloat(s.get(.text_size) + s.get(.leading) + 0.5));
    const inside = s.get(.box).inset(w.flags, .sized(1000, 1000));
    const text: i32 = @intFromFloat(@ceil(digit * @as(f32, @floatFromInt(b.columns))));
    return .{
        .w = @max(text, b.heads.wantedWidth()) + Scrollbar.thickness + 1000 - inside.w,
        .h = line * b.rows + try b.heads.height() + 1000 - inside.h,
    };
}

fn layout(w: *Widget) Error!void {
    const b = from(w);
    try Widget.layoutDefault(w);
    if (b.restyled != app.restyled) {
        b.restyled = app.restyled;
        b.must_measure_each = true;
    }
    // Not when only the size or the position changed.
    if (b.items.widget.layout_damage.any() or (b.must_measure_each and b.measuresEach())) {
        b.checkPool();
        b.items.widget.layout_damage = .{};
        try b.measureRows();
        w.redraw();
    }
    var inside = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    const high = @min(try b.heads.height(), inside.h);
    b.heads.strip = .init(inside.x, inside.y, inside.w, high);
    inside.setTop(inside.y + high);
    if (0 < b.heads.list.len) b.extent.w = b.heads.leastWidth();
    try b.placeRows(inside);
    // Not without end, as a widget may measure something else each time.
    for (0..3) |_| {
        if (!try b.sizesChanged()) break;
        try b.measureRows();
        if (0 < b.heads.list.len) b.extent.w = b.heads.leastWidth();
        try b.placeRows(inside);
        w.redraw();
    }
    if (!b.area.view.isEmpty()) b.wanted_in_view = null;
    for (b.group.children.items) |child| {
        if (child == &b.items.widget or !child.layout_damage.any()) continue;
        try child.layout();
        child.layout_damage = .{};
    }
}

fn placeRows(b: *Browser, inside: Rectangle) Error!void {
    b.area.arrange(inside, b.extent);
    if (!b.area.view.isEmpty()) if (b.wanted_in_view) |wanted| {
        if (b.exists(&wanted)) if (try walk.locate(b.rowsOf(), wanted)) |m| {
            try b.show(m);
            b.area.arrange(inside, b.extent);
        };
    };
    b.heads.place(&b.area);
    b.first_visible = try walk.seek(b.rowsOf(), b.first_visible, b.area.y);
    try b.placeLive();
}

/// Goes through all rows that are not in closed ones.
fn measureRows(b: *Browser) Error!void {
    const style = b.group.widget.style;
    const rows = b.rowsOf();
    // The width does not matter if there are columns.
    const measures = b.row_height == null or (b.heads.list.len == 0 and b.area.horizontal != .never);
    b.has_boxes = if (rows.uniform() != null) false else for (0..rows.children(&.{}) orelse 0) |i| {
        if (rows.children(&.{@intCast(i)}) != null) break true;
    } else false;
    if (b.must_measure_each) b.sizes.clearRetainingCapacity();
    b.must_measure_each = false;
    b.first_visible = null;
    b.extent = .{ .w = 0, .h = 0 };
    if (b.current) |*m| if (!b.exists(m)) {
        b.current = null;
    };
    if (b.source == null) b.forgetHeights(b.items);
    b.area.setLine(b.row_height orelse @intFromFloat(style.get(.text_size) + style.get(.leading) + 0.5));
    b.pooled_size = .{ .w = 0, .h = 0 };
    var has_pooled_size = !measures or !b.hasWidgets();
    if (rows.uniform() != null and !has_pooled_size) {
        const one: Mark = .{};
        if (b.exists(&one) and b.isPooled(&one)) try b.measurePooled(&one);
        b.extent.w = b.pooled_size.w;
    }
    if (rows.uniform()) |height| {
        b.extent.h = height * @as(i32, @intCast(rows.children(&.{}) orelse 0));
        return;
    }
    var it = try walk.first(rows);
    while (it) |m| {
        const w = try b.item(m);
        if (b.measuresEach() and b.isPooled(&m)) {
            // Before its height is asked for.
            b.extent.w = @max(b.extent.w, (try b.sizeOf(&m)).w + b.indent(&m));
        } else if (measures and b.isPooled(&m)) {
            if (!has_pooled_size) try b.measurePooled(&m);
            has_pooled_size = true;
            b.extent.w = @max(b.extent.w, b.pooled_size.w + b.indent(&m));
        } else if (measures) {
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
        b.extent.h = m.y + try b.rowHeight(&m, w);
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
    const right = b.indent(m);
    var x = app.current.x - b.area.view.x + b.area.x;
    if (app.right_to_left) x = b.area.content.w - 1 - x;
    return x < right and right - b.boxWidth() <= x;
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
            if (b.area.send(e) or (b.heads.isBelowMouse(&b.area) and b.heads.send(e)) or try b.sendToRow(e)) return true;
            _ = Widget.handleDefault(w, e);
            try b.showRowTooltip();
            return true;
        },
        .shortcut => {
            if (w.reallyVisible() and b.heads.sendShortcut()) return true;
            if (!w.reallyVisible()) return false;
            var it = b.first_visible;
            while (it) |m| : (it = try b.next(m)) {
                if (b.area.y + b.area.view.h <= m.y) break;
                if (try b.liveWidget(&m)) |v| if (v.send(e)) return true;
            }
            return false;
        },
        .dnd_drag => return b.sendToRow(e),
        .mouse_wheel => return b.area.send(e) or b.area.turn(app.current.dx, app.current.dy),
        .push => {
            if (w.isPushed()) return true;
            if (b.heads.isBelowMouse(&b.area)) {
                b.heads.pushEdge(b.heads.edgeAtMouse(&b.area) orelse return b.heads.send(e));
                b.push = .column_edge;
                return true;
            }
            if (!Widget.eventInside(b.area.view)) return b.area.send(e);
            if (try b.liveAtMouse()) |m| if ((try b.liveWidget(&m)).?.send(e)) {
                if (!b.exists(&m)) return true;
                // Buttons do not take the focus. But keys should not go to another row, which may be out of sight.
                if (b.focusIsInside()) {
                    const v = try b.liveWidget(&m);
                    if (v == null or !v.?.containsOptional(app.focus())) {
                        app.setFocus(w);
                        // This may have called back.
                        if (!b.exists(&m)) return true;
                    }
                }
                // With many the selection is only for clicks beside the widgets.
                if (b.multiple) b.setCurrent(m) else if (try b.selectOnly(m)) b.tell(.selected);
                return true;
            };
            try b.pushed();
            return true;
        },
        .drag => {
            if (b.push == .column_edge) {
                b.heads.dragEdge();
                w.relayout();
                w.redraw();
            } else try b.dragged();
            return true;
        },
        .release => {
            if (w.isPushed()) return true;
            try b.released();
            return true;
        },
        .timeout => {
            b.scrolls = false;
            if (b.push == .move) {
                b.area.scrollBy(0, @as(f64, @floatFromInt(b.area.edgeAtMouse())) * @ceil(b.area.vertical_bar.slider.number.line() / 2));
                try b.moveOn();
            }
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
    if (!adds and (b.dragging != null or b.moving != null) and (!b.multiple or try b.isSelected(here))) b.push = .hold;
    if (b.push == .hold and b.multiple) {
        // The others stay selected until the button goes up, as they may be dragged, too.
        b.setCurrent(here);
    } else if (!adds) {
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
    if (b.push == .hold) {
        if (app.current.is_click or b.current == null) return;
        b.push = .select;
        if (b.moving != null and try b.countMoved() != null) b.push = .move else if (b.dragOut()) return;
    }
    if (b.push == .move) return b.moveOn();
    if (b.push == .stopped) return;
    const start = b.current orelse return;
    const to = here orelse try b.last() orelse return;
    if (to.eql(&start)) return;
    app.current.clicks = 0;
    const changed = if (b.multiple) try b.selectRange(start, to, b.push == .select) else try b.selectOnly(to);
    b.setCurrent(to);
    try b.show(to);
    if (changed) b.tell(.selected);
}

/// If the program began to drag something. Then do nothing after it.
fn dragOut(b: *Browser) bool {
    const d = b.dragging orelse return false;
    const began = d.start(d.context, b) catch |err| failed: {
        app.fail(err);
        break :failed false;
    };
    if (!began) return false;
    // There will be no release.
    b.push = .nothing;
    b.setLanding(null);
    b.finish();
    return true;
}

fn setLanding(b: *Browser, landing: ?Landing) void {
    if (landing == null and b.landing == null) return;
    if (landing) |new| if (b.landing) |old| if (new.to.eql(&old.to) and new.y == old.y and new.h == old.h) return;
    b.landing = landing;
    b.group.widget.redraw();
}

/// The mouse is elsewhere while rows are moved, or the browser has scrolled.
fn moveOn(b: *Browser) Error!void {
    const w = &b.group.widget;
    if (!Widget.eventInside(.sized(w.rect.w, w.rect.h)) and b.dragOut()) return;
    b.setLanding(try b.landingAtMouse());
    if (b.scrolls or b.area.edgeAtMouse() == 0) return;
    try w.addTimeout(0.05);
    b.scrolls = true;
}

/// Null beside the browser, where the rows would stay as they are, and where they cannot go.
fn landingAtMouse(b: *Browser) Error!?Landing {
    const w = &b.group.widget;
    if (app.current.x < 0 or w.rect.w <= app.current.x) return null;
    const rows = b.rowsOf();
    const y = std.math.clamp(app.current.y - b.area.view.y, 0, @max(0, b.area.view.h - 1)) + b.area.y;
    var l: Landing = .{ .to = .init(&.{@intCast(rows.children(&.{}) orelse 0)}), .y = b.extent.h };
    if (try walk.seek(rows, b.first_visible, y)) |m| {
        const row = try rows.row(m.path());
        const inside = if (m.level + 1 < walk.max_depth) rows.children(m.path()) else null;
        const quarter = @divTrunc(4 * (y - m.y), @max(1, row.height));
        l = .{ .to = m, .y = m.y };
        if (inside != null and (quarter == 1 or quarter == 2)) {
            // Into it, after what is there.
            l.h = row.height;
            l.to.level += 1;
            l.to.indexes[l.to.level] = @intCast(inside.?);
        } else if (2 <= quarter) {
            l.y += row.height;
            if (row.open and 0 < inside orelse 0) {
                l.to.level += 1;
                l.to.indexes[l.to.level] = 0;
            } else {
                l.to.indexes[l.to.level] += 1;
                // After the last one in a parent, farther out is after that parent.
                var x = app.current.x - b.area.view.x + b.area.x;
                if (app.right_to_left) x = b.area.content.w - 1 - x;
                while (0 < l.to.level and x < b.indent(&l.to) - b.boxWidth() and
                    (rows.children(l.to.path()[0..l.to.level]) orelse 0) <= l.to.indexes[l.to.level])
                {
                    l.to.level -= 1;
                    l.to.indexes[l.to.level] += 1;
                }
            }
        }
    }
    return if (try b.canMoveTo(l.to)) l else null;
}

/// Sets moved_count, and returns the first and the last of them.
fn countMoved(b: *Browser) Error!?[2]Mark {
    const first_one = try b.nextMoved(null) orelse return null;
    var last_one = first_one;
    b.moved_count = 1;
    while (try b.nextMoved(last_one)) |m| {
        last_one = m;
        b.moved_count += 1;
    }
    return .{ first_one, last_one };
}

/// Not into themselves, nor where the program does not want them. Also false if they would stay as they are.
fn canMoveTo(b: *Browser, to: Mark) Error!bool {
    if (try b.isInSelected(&to)) return false;
    // Between the selected ones, if these are all.
    const n = b.rowsOf().children(to.path()[0..to.level]) orelse 0;
    var sibling = to;
    const index = &sibling.indexes[sibling.level];
    var together: usize = 0;
    while (0 < index.*) {
        index.* -= 1;
        if (!try b.isSelected(sibling)) break;
        together += 1;
    }
    index.* = to.indexes[to.level];
    while (index.* < n and try b.isSelected(sibling)) : (index.* += 1) together += 1;
    if (together == b.moved_count) return false;
    const accepts = b.moving.?.accepts orelse return true;
    return accepts(b.moving.?.context, b, to);
}

/// Up and down past the next one in the same parent. Left is out of the parent and behind it, and right
/// into the parent before them.
fn moveByKey(b: *Browser, key: @import("event.zig").Key) Error!bool {
    const moving = b.moving orelse return false;
    const first_one, const last_one = try b.countMoved() orelse return false;
    const rows = b.rowsOf();
    var to = if (key == .down) last_one else first_one;
    const index = &to.indexes[to.level];
    const n = rows.children(to.path()[0..to.level]) orelse 0;
    switch (key) {
        .up, .right => {
            // Not to those that are hidden.
            while (0 < index.*) {
                index.* -= 1;
                if (0 < (try rows.row(to.path())).height) break;
            } else if (key == .right) return true;
            if (key == .right) {
                if (walk.max_depth <= to.level + 1) return true;
                const inside = rows.children(to.path()) orelse return true;
                to.level += 1;
                to.indexes[to.level] = @intCast(inside);
            }
        },
        .down => {
            index.* += 1;
            while (index.* < n and (try rows.row(to.path())).height <= 0) index.* += 1;
            if (index.* < n) index.* += 1;
        },
        else => {
            if (to.level == 0) return true;
            to.level -= 1;
            to.indexes[to.level] += 1;
        },
    }
    // At the end they stay there, instead of moving the focus to other widgets.
    if (!try b.canMoveTo(to)) return true;
    moving.move(moving.context, b, to) catch |err| app.fail(err);
    if (b.current) |m| if (b.exists(&m)) try b.reveal(m);
    return true;
}

fn released(b: *Browser) Error!void {
    const was = b.push;
    b.push = .nothing;
    b.group.widget.redraw();
    if (was == .column_edge) return b.setEdgeCursor();
    if (was == .move or was == .stopped) {
        const landing = b.landing;
        b.setLanding(null);
        app.current.is_click = false;
        app.current.clicks = 0;
        // The rows may have changed since then.
        if (landing) |l| if (b.moving) |moving| if (l.to.level == 0 or b.exists(&.init(l.to.path()[0..l.to.level]))) {
            moving.move(moving.context, b, l.to) catch |err| app.fail(err);
        };
        return b.finish();
    }
    if (was == .open_box) {
        const m = b.pushed_box;
        app.current.is_click = false;
        const here = try b.rowAtMouse() orelse return;
        if (here.eql(&m) and b.onBox(&m)) try b.toggle(m);
        return;
    }
    const m = b.current orelse return b.finish();
    if (was == .hold and b.multiple and try b.selectOnly(m)) return b.tellAndFinish(.selected);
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
    if (b.push == .move and key == .escape) {
        b.push = .stopped;
        b.setLanding(null);
        return true;
    }
    if (key.character()) |c| {
        // It got the key already, or gets the focus now.
        if (b.focusIsInside()) return false;
        if (c == ' ') if (try b.currentLive()) |v| if (v.takeFocus()) {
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
    if (m.alt and !m.ctrl and !m.meta and !m.shift) switch (key) {
        .up, .down, .left, .right => return b.moveByKey(app.readingKey()),
        else => {},
    };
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
            // Rows open to where they end.
            const back = app.readingKey() == .left;
            const open = (try b.item(c)).flags.state;
            const inside = b.rowsOf().children(c.path());
            if (inside != null and open == back) {
                try b.toggle(c);
                return true;
            }
            if (!back and 0 < (inside orelse 0)) to = try b.next(c);
            if (back and 0 < c.level) to = try walk.locate(b.rowsOf(), .init(c.path()[0..c.level]));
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
    try b.heads.draw(c, &b.area, w, own);
    try b.area.draw(c, own);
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
        if (view.bottom() <= y) break;
        const v = try b.item(m);
        const h = try b.rowHeight(&m, v);
        const left = b.indent(&m);
        const open = v.flags.state;
        const r: Rectangle = .init(view.x - b.area.x + b.leftOf(left), y, width - left, h);
        const is_current = if (b.current) |current| current.eql(&m) else false;
        {
            // Columns begin at the same place on all levels.
            if (0 < b.heads.widths.len) b.heads.widths[0] -= left;
            defer if (0 < b.heads.widths.len) {
                b.heads.widths[0] += left;
            };
            const outer = label_text.column_widths;
            defer label_text.column_widths = outer;
            label_text.column_widths = b.heads.widths;
            const selected = if (b.multiple) v.flags.selected else is_current;
            if (try b.liveWidget(&m)) |live| {
                if (selected) {
                    // Light, as the widgets have their own colors for text.
                    c.color = w.style.get(.color).lerp(w.style.get(.selection_color), 0.25);
                    c.fillRect(r);
                }
                live.flags.inactive_r = live.flags.inactive or !w.reallyActive();
                // What is behind it was drawn just now.
                live.damage = .{ .all = true, .expose = true };
                label_text.column_widths = outer;
                try Group.drawChild(live, c);
            } else try item_widgets.draw(v, c, r, w.style, .{
                .selected = selected,
                .inactive = !w.reallyActive(),
            });
        }
        if (is_current and w.isFocused()) c.focusRect(.init(@max(r.x, view.x), y, @min(r.right(), view.right()) - @max(r.x, view.x), h));
        b.drawLines(c, &m, .init(view.x - b.area.x + if (app.right_to_left) width - left else 0, y, left, h), open);
        it = try b.next(m);
    }
    if (b.landing) |l| {
        c.color = w.style.get(.selection_color);
        const y = view.y + l.y - b.area.y;
        if (0 < l.h) {
            const frame: Rectangle = .init(view.x, y, view.w, l.h);
            c.strokeRect(frame);
            c.strokeRect(frame.inset(1));
        } else {
            const left = b.indent(&l.to);
            c.fillRect(Widget.placedIn(.init(view.x + left, std.math.clamp(y - 1, view.y, @max(view.y, view.bottom() - 2)), view.w - left, 2), view));
        }
    }
}

/// What is in front of a row.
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
            c.fillRect(Widget.placedIn(.init(x, top, 1, bottom - top), r));
            if (own) c.fillRect(Widget.placedIn(.init(x, middle, size - @divTrunc(size, 2), 1), r));
        }
        if (own and rows.children(m.path()) != null) {
            const box = Widget.placedIn(.init(x - 4, middle - 4, 9, 9), r);
            const lines = c.color;
            const held = b.push == .open_box and b.pushed_box.eql(m) and b.onBox(m);
            c.color = if (held) .gray75 else style.get(.color);
            c.fillRect(box);
            c.color = lines;
            c.strokeRect(box);
            c.color = style.get(.text_color);
            c.fillRect(.init(box.x + 2, middle, 5, 1));
            if (!open) c.fillRect(.init(box.x + 4, box.y + 2, 1, 5));
            c.color = lines;
        }
        x += size;
    }
}
