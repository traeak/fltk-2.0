// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A table for any number of rows. It asks the program for the text and the look of a cell when that
//! has to be drawn, and only then. So a million rows cost no more than those that can be seen. There is
//! a field for the cell that the user is editing, see Source.VTable.edit. Columns can also have widgets
//! that work, see Source.Widgets; there are only as many of them as can be seen.
//!
//! The table remembers which rows are selected by their numbers, so it has to know when rows
//! come and go: see rowsInserted(), rowsRemoved() and rowsChanged().

const std = @import("std");
const app = @import("app.zig");
const bidi = @import("bidi.zig");
const event = @import("event.zig");
const Event = event.Event;
const Canvas = @import("Canvas.zig");
const Color = @import("color.zig").Color;
const Columns = @import("Columns.zig");
const Flags = @import("flags.zig").Flags;
const Font = @import("fonts.zig").Font;
const Group = @import("Group.zig");
const Input = @import("Input.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const ScrollArea = @import("ScrollArea.zig");
const Scrollbar = @import("Scrollbar.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const files = @import("files.zig");
const label_text = @import("label.zig");
const walk = @import("walk.zig");
const Table = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default };
/// The field in which a cell is edited. A thin box leaves room for the text.
pub var editor_style: Style = .{ .parent = &Input.default_style, .box = &boxes.border.symbol };

/// What is null comes from the column, and then from the table. Selected rows always have the
/// selection colors.
pub const Cell = struct {
    /// Only has to be valid until the next cell is asked for. There are no @ codes in it, but it can
    /// have several lines if the rows are high enough.
    text: []const u8 = "",
    /// Behind the text.
    color: ?Color = null,
    text_color: ?Color = null,
    font: ?Font = null,
    /// What the user gets to edit, if that is not the text: such as "15" for "15 km".
    edit_text: ?[]const u8 = null,
    /// Cannot be edited, though its column can.
    read_only: bool = false,
};

pub const Source = struct {
    context: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        rows: *const fn (*anyopaque) usize,
        cell: *const fn (*anyopaque, row: usize, column: usize) Error!Cell,
        /// For rows of different heights. A row is hidden if this is 0. Without it all are as high as
        /// row_height says, and any number of rows is fast. With it every row is asked for
        /// its height when the rows changed, but still not for its cells.
        height: ?*const fn (*anyopaque, row: usize) i32 = null,
        /// The user has changed the text of a cell, in a column that is "editable". Keep it, or return
        /// false if it cannot be used: then the user may go on, or press escape. This may add, remove
        /// or sort rows, but not destroy the table. The text is only valid during the call.
        edit: ?*const fn (*anyopaque, row: usize, column: usize, text: []const u8) Error!bool = null,
        /// For the columns whose "sort" is .compare. Which of two rows comes first if the order is ascending.
        compare: ?*const fn (*anyopaque, a: usize, b: usize, column: usize) std.math.Order = null,
        /// For the columns that have "widgets" set.
        widgets: ?*const Widgets = null,
    };

    /// Makes widgets and fills them for a cell. They go on to other rows when the user scrolls, but stay
    /// in their column. `cell` still tells the color behind them, and the text for copying.
    ///
    /// The table owns the widgets. In a callback placeOf() tells the cell, and rowsChanged(),
    /// rowsInserted() and rowsRemoved() may be called at once.
    pub const Widgets = struct {
        /// Adds one widget to the group. It can be a Group with a layout.
        create: *const fn (*anyopaque, *Group, column: usize) Error!*Widget,
        /// Sets everything that is different from row to row. Also called after rowsChanged(), so do
        /// not set a text that is there already, as that moves the cursor.
        fill: *const fn (*anyopaque, row: usize, column: usize, *Widget) Error!void,
        /// Which cells of these columns have one. The others show their text. Null is for all.
        has: ?*const fn (*anyopaque, row: usize, column: usize) bool = null,
        /// If the source has no `height`: every row is as high as the highest of its own widgets measures, and at least
        /// as high as row_height or a line of text. If that changes later the row does, too. To find out, one widget
        /// for each column is filled for every row when the rows changed. So this is for thousands of rows, but not
        /// for millions.
        measures_each: bool = false,
    };
};

pub const Column = struct {
    /// For a button above the rows. There are none if all of these are empty.
    label: []const u8 = "",
    /// In pixels. At least this much if the column can grow. With "widgets" 0 is for as wide as
    /// they measure in the first row.
    width: i32 = 0,
    /// Its part of the room that is left, as in Browser.Column.
    grow: u16 = 0,
    /// At the left a widget fills its cell. Else it is only as wide as it measures. Left is where
    /// the column begins, see app.setRightToLeft().
    alignment: Alignment = .left,
    /// Behind the text.
    color: ?Color = null,
    text_color: ?Color = null,
    /// A double click or F2 opens a field for the text, if the source has an "edit". Double clicks do not
    /// activate the row there.
    editable: bool = false,
    /// What can be typed.
    accepts: Input.Accepts = .anything,
    /// There are widgets in the cells, if the source has some.
    widgets: bool = false,
    /// If a click on the header sorts the rows by this column, and a second one the other way round. The
    /// table does that by itself. It only shows the rows in another order: their numbers stay what they are
    /// for the source.
    sort: Sort = .none,

    pub const Alignment = enum { left, center, right };
    pub const Sort = enum {
        none,
        /// By Cell.text, with "a2" before "a10", and empty ones at the end.
        text,
        /// By the first number in Cell.edit_text or else Cell.text, such as "-5" or "1.5 km". Those
        /// without a number are at the end.
        number,
        /// Asks Source.VTable.compare, which has to be there.
        compare,
    };
};

pub const Reason = enum {
    /// A click on the header of "chosen_column".
    column,
    /// Other rows are selected.
    selected,
    /// A double click on the row "current", or the enter key if when.enter_key is set.
    activated,
};

pub const Place = struct { row: usize, column: usize };

pub const Sorted = struct { column: usize, descending: bool = false };

/// For rows that can be dragged to other widgets and programs.
pub const Dragging = struct {
    context: *anyopaque,
    /// Calls app.startDrag or app.startDragFiles for what is selected, with the widget of the table.
    /// nextSelected() and selectedText() tell what that is. False if there is nothing to drag, then the
    /// mouse selects rows as without this.
    start: *const fn (*anyopaque, *Table) app.Error!bool,
};

/// For rows that the user can put elsewhere.
pub const Moving = struct {
    context: *anyopaque,
    /// Puts the selected rows, together and in the same order, in front of the one that has this
    /// number now, or at the end if it is the number of rows. moveSelected() does that for a list.
    /// Must not destroy the table.
    move: *const fn (*anyopaque, *Table, usize) app.Error!void,
};

group: Group,
/// Change it with setSource().
source: ?Source = null,
/// Of all rows, if the source does not tell their heights. If null it goes by the size of
/// the text and by the widgets in the first row, or in each row with Widgets.measures_each, for
/// which this is the least height. Call rowsChanged() after setting this.
row_height: ?i32 = null,
/// If more than one row can be selected.
multiple: bool = false,
/// If set the user can drag the selected rows. With `multiple` a row must be selected before that, as
/// dragging the mouse over others selects them.
dragging: ?Dragging = null,
/// If set the user can put the selected rows elsewhere in the table with the mouse, and a line shows where. As
/// with `dragging` a row must be selected before that if there is `multiple`. The escape key ends it. If there
/// is `dragging`, too, that begins when the mouse leaves the table. Alt with the up and down keys moves them, too. Rows cannot be moved while "sorted" is set.
moving: ?Moving = null,
/// Behind every second row.
stripe_color: ?Color = null,
/// If the program sorts the rows itself. A click on a header changes "sorted" and shows an arrow there. The
/// program sorts in the callback, and then calls rowsChanged(). Else see Column.sort.
sorts: bool = false,
/// Change it with setSorted().
sorted: ?Sorted = null,
/// How many rows it should have room for, see Widget.measure. The width comes from the columns.
rows: u16 = 10,
area: ScrollArea,
heads: Columns = .{},
/// Why it called back.
reason: Reason = .selected,
/// Whose header, or else in which a cell, was clicked last.
chosen_column: usize = 0,
/// The row with the focus. If only one can be selected, it is this.
current: ?usize = null,
looks: []Look = &.{},
/// The row at each place from the top, and the place of each row, if the table sorts them.
order: []u32 = &.{},
places: []u32 = &.{},
must_sort: bool = false,
/// How many rows there are, and how many of them can be shown.
count: usize = 0,
shown: usize = 0,
/// If many can be selected.
selection: std.DynamicBitSetUnmanaged = .{},
first_visible: ?walk.Mark = null,
/// Of all rows together.
full_height: i32 = 0,
must_measure: bool = true,
wanted_in_view: ?usize = null,
/// The cell that is being edited. See startEdit() and stopEdit().
editing: ?Place = null,
/// Made for the first cell that is edited.
editor: ?*Input = null,
/// The widgets of the source.
pool: std.ArrayList(Pooled) = .empty,
/// Those of another source or other columns. One of them may be calling back now.
retired: std.ArrayList(*Widget) = .empty,
/// As high as the highest widget in the first row.
widget_height: i32 = 0,
must_measure_widgets: bool = true,
/// Of each row, for Source.Widgets.measures_each.
own_heights: std.ArrayList(i32) = .empty,
must_measure_each: bool = true,
restyled: u32 = 0,
/// With "hold" a row is dragged when the mouse moves. It is "stopped" after the escape key.
push: enum { nothing, select, deselect, hold, move, stopped, column_edge } = .nothing,
/// Where the line is while rows are moved: in front of this row, and how far from the top.
landing: ?struct { to: usize, y: i32 } = null,
/// If there is a timeout for scrolling.
scrolls: bool = false,

const Look = struct {
    alignment: Column.Alignment,
    color: ?Color,
    text_color: ?Color,
    editable: bool,
    accepts: Input.Accepts,
    widgets: bool,
    fits_widgets: bool,
    sort: Column.Sort,
};

const Pooled = struct {
    widget: *Widget,
    column: usize,
    /// The row it is for now, if any.
    row: ?usize = null,
    /// Its row was removed, or is another one. This is found out by layout, as it may be calling back now.
    is_gone: bool = false,
    is_filled: bool = false,
    /// Only used while placing them.
    is_seen: bool = false,
};

/// Pixels are counted with 31 bits, and there has to be some room for sums. That is enough for
/// 67 million rows of 16 pixels.
const highest = 1 << 30;
/// In own_heights, for a row that is not measured yet.
const unknown = -1;
/// Beside the text.
const margin = 3;

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .layout = layout, .destroy = destroy };

/// Calls back for every change by the user, see "reason". With when.release
/// only when the mouse button goes up.
pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*Table {
    const t = try app.gpa.create(Table);
    t.* = .{ .group = .init(&vtable, rect, label), .area = undefined };
    const w = &t.group.widget;
    w.style = &default_style;
    w.when = .{ .changed = true };
    w.flags = .{ .align_top = true, .tab_to_focus = true, .click_to_focus = true };
    errdefer w.destroy();
    try t.area.init(&t.group);
    t.area.mirrors = true;
    try parent.add(w);
    return t;
}

fn from(w: *Widget) *Table {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const t = from(w);
    t.heads.deinit();
    app.gpa.free(t.looks);
    app.gpa.free(t.order);
    app.gpa.free(t.places);
    t.selection.deinit(app.gpa);
    t.pool.deinit(app.gpa);
    t.retired.deinit(app.gpa);
    t.own_heights.deinit(app.gpa);
    t.group.deinit();
    app.gpa.destroy(t);
}

// Rows

/// Nothing is selected after this.
pub fn setSource(t: *Table, source: ?Source) Error!void {
    t.closeEditor();
    const same = if (t.source) |old| if (source) |new| old.context == new.context and old.vtable == new.vtable else false else false;
    if (!same) try t.retirePool();
    t.source = source;
    t.current = null;
    t.selection.unsetAll();
    t.area.scrollToStart();
    try t.rowsChanged();
}

/// Call this when there are other rows or heights than before. Those with the same number stay
/// selected; see selectOnly() if they mean something else now. If only the looks of
/// cells changed then `group.widget.redraw()` is enough, but not for widgets. A cell that is being edited stays open if
/// there still is a row with its number.
pub fn rowsChanged(t: *Table) Error!void {
    const n = if (t.source) |s| s.vtable.rows(s.context) else 0;
    if (t.editing) |e| if (n <= e.row) t.closeEditor();
    for (t.pool.items) |*p| p.is_filled = false;
    try t.selection.resize(app.gpa, n, false);
    t.setCount(n);
    if (t.current) |row| if (n <= row) {
        t.current = null;
    };
}

fn setCount(t: *Table, n: usize) void {
    t.count = n;
    t.shown = @min(n, if (t.uniformHeight()) |h| @as(usize, @intCast(@divTrunc(highest, h))) else highest);
    t.first_visible = null;
    t.must_measure = true;
    t.must_measure_widgets = true;
    t.must_measure_each = true;
    t.must_sort = true;
    t.group.widget.relayout();
    t.group.widget.redraw();
}

/// Call this after the program has put new rows in front of the one that had this number. The same
/// rows as before stay selected.
pub fn rowsInserted(t: *Table, at: usize, n: usize) Error!void {
    const old = t.count;
    const start = @min(at, old);
    try t.selection.resize(app.gpa, old + n, false);
    const knows_heights = t.knowsHeights();
    if (knows_heights) @memset(try t.own_heights.addManyAt(app.gpa, start, n), unknown);
    var i = old;
    while (start < i) {
        i -= 1;
        t.selection.setValue(i + n, t.selection.isSet(i));
    }
    t.selection.setRangeValue(.{ .start = start, .end = start + n }, false);
    if (t.current) |*row| if (start <= row.*) {
        row.* += n;
    };
    if (t.editing) |*e| if (start <= e.row) {
        e.row += n;
    };
    for (t.pool.items) |*p| if (p.row) |*row| if (start <= row.*) {
        row.* += n;
    };
    t.count = old + n;
    try t.rowsChanged();
    if (knows_heights) t.must_measure_each = false;
}

/// Call this after the program has removed rows, beginning with this one.
pub fn rowsRemoved(t: *Table, at: usize, n: usize) Error!void {
    const old = t.count;
    const start = @min(at, old);
    const gone = @min(n, old - start);
    const knows_heights = t.knowsHeights();
    if (knows_heights) t.own_heights.replaceRangeAssumeCapacity(start, gone, &.{});
    if (t.editing) |*e| if (start + gone <= e.row) {
        e.row -= gone;
    } else if (start <= e.row) t.closeEditor();
    for (t.pool.items) |*p| if (p.row) |*row| if (start + gone <= row.*) {
        row.* -= gone;
    } else if (start <= row.*) {
        p.is_gone = true;
    };
    for (start + gone..old) |i| t.selection.setValue(i - gone, t.selection.isSet(i));
    t.selection.setRangeValue(.{ .start = old - gone, .end = old }, false);
    if (t.current) |row| if (start <= row) {
        if (start + gone <= row) {
            t.current = row - gone;
        } else {
            // The focus stays near. But if it is the selection then that is gone.
            t.current = if (!t.multiple) null else near: {
                const at_place = t.placeOfRow(row);
                var i = at_place + 1;
                const next = while (i < old) : (i += 1) {
                    const other = t.rowAt(i);
                    if (other < start or start + gone <= other) break other;
                } else previous: {
                    i = at_place;
                    while (0 < i) {
                        i -= 1;
                        const other = t.rowAt(i);
                        if (other < start or start + gone <= other) break :previous other;
                    }
                    break :near null;
                };
                break :near if (start <= next) next - gone else next;
            };
        }
    };
    t.count = old - gone;
    try t.rowsChanged();
    if (knows_heights) t.must_measure_each = false;
}

/// For Moving.move: puts the selected rows in front of this one, in the list that the source takes its rows
/// from. It has one item for each row.
pub fn moveSelected(t: *Table, comptime T: type, list: []T, to: usize) Error!void {
    std.debug.assert(list.len == t.count);
    const numbers = try t.numbersAfterMove(to);
    defer app.gpa.free(numbers);
    const old = try app.gpa.dupe(T, list);
    defer app.gpa.free(old);
    for (old, numbers) |v, n| list[n] = v;
    try t.renumber(numbers);
}

/// Call this after the program has done the same by itself. The same rows as before stay selected.
pub fn rowsMoved(t: *Table, to: usize) Error!void {
    const numbers = try t.numbersAfterMove(to);
    defer app.gpa.free(numbers);
    try t.renumber(numbers);
}

/// The new number of each row.
fn numbersAfterMove(t: *const Table, to: usize) Error![]u32 {
    const numbers = try app.gpa.alloc(u32, t.count);
    var n: u32 = 0;
    for ([_]struct { usize, usize, bool }{ .{ 0, @min(to, t.count), false }, .{ 0, t.count, true }, .{ @min(to, t.count), t.count, false } }) |part| {
        for (part[0]..part[1]) |row| if (t.isSelected(row) == part[2]) {
            numbers[row] = n;
            n += 1;
        };
    }
    return numbers;
}

fn renumber(t: *Table, numbers: []const u32) Error!void {
    var selected: std.DynamicBitSetUnmanaged = try .initEmpty(app.gpa, t.count);
    if (t.multiple) for (numbers, 0..) |n, old| if (t.selection.isSet(old)) selected.set(n);
    t.selection.deinit(app.gpa);
    t.selection = selected;
    if (t.current) |*row| row.* = numbers[row.*];
    if (t.editing) |*e| e.row = numbers[e.row];
    for (t.pool.items) |*p| if (p.row) |*row| if (row.* < numbers.len) {
        row.* = numbers[row.*];
    };
    try t.rowsChanged();
}

fn uniformHeight(t: *const Table) ?i32 {
    if (t.source) |s| if (s.vtable.height != null) return null;
    return if (t.measuresEach()) null else t.lineHeight();
}

fn measuresEach(t: *const Table) bool {
    const s = t.source orelse return false;
    const kit = s.vtable.widgets orelse return false;
    return s.vtable.height == null and kit.measures_each;
}

fn lineHeight(t: *const Table) i32 {
    return if (t.row_height == null) @max(t.widget_height, t.leastHeight()) else t.leastHeight();
}

/// If those of the other rows can be kept when some come or go.
fn knowsHeights(t: *const Table) bool {
    return t.measuresEach() and !t.must_measure_each and t.own_heights.items.len == t.count;
}

/// Of a row without widgets.
fn leastHeight(t: *const Table) i32 {
    const style = t.group.widget.style;
    return @max(1, t.row_height orelse @as(i32, @intFromFloat(style.get(.text_size) + style.get(.leading) + 2.5)));
}

/// 0 if it is hidden.
fn heightOf(t: *const Table, row: usize) i32 {
    return t.uniformHeight() orelse height: {
        // Until the next layout those of other rows would be wrong.
        if (t.measuresEach()) break :height if (t.own_heights.items.len == t.count) @max(t.leastHeight(), t.own_heights.items[row]) else t.leastHeight();
        const s = t.source.?;
        break :height std.math.clamp(s.vtable.height.?(s.context, row), 0, highest);
    };
}

// Sorting. The marks for walk.zig have the place of a row from the top, all else has its number.

/// The row that is shown at this place, counted from the top and with those that are hidden.
pub fn rowAt(t: *const Table, place: usize) usize {
    // Else it is about to be sorted again.
    return if (t.order.len == t.count and place < t.count) t.order[place] else place;
}

/// The other way round.
pub fn placeOfRow(t: *const Table, row: usize) usize {
    return if (t.places.len == t.count and row < t.count) t.places[row] else row;
}

fn rowOf(t: *const Table, m: walk.Mark) usize {
    return t.rowAt(m.indexes[0]);
}

const Keys = struct {
    source: Source,
    by: Sorted,
    /// One of them has something for each row, or neither.
    numbers: []const f64 = &.{},
    texts: []const []const u8 = &.{},

    fn less(k: Keys, a: u32, b: u32) bool {
        const order: std.math.Order = if (0 < k.numbers.len) numbers: {
            const x = k.numbers[a];
            const y = k.numbers[b];
            if (std.math.isNan(x) != std.math.isNan(y)) return std.math.isNan(y);
            break :numbers if (std.math.isNan(x)) .eq else std.math.order(x, y);
        } else if (0 < k.texts.len) texts: {
            const x = k.texts[a];
            const y = k.texts[b];
            if ((x.len == 0) != (y.len == 0)) return y.len == 0;
            break :texts files.order(x, y);
        } else k.source.vtable.compare.?(k.source.context, a, b, k.by.column);
        // Rows that are equal stay as they are in the source.
        if (order == .eq) return a < b;
        return (order == .lt) != k.by.descending;
    }
};

fn sortRows(t: *Table) Error!void {
    const by = t.sorted;
    const how: Column.Sort = if (by) |s| (if (s.column < t.looks.len) t.looks[s.column].sort else .none) else .none;
    const keeps = how == .none or t.source == null or std.math.maxInt(u32) < t.count;
    const n = if (keeps) 0 else t.count;
    const order = try app.gpa.alloc(u32, n);
    errdefer app.gpa.free(order);
    const places = try app.gpa.alloc(u32, n);
    errdefer app.gpa.free(places);
    if (0 < n) {
        const s = t.source.?;
        var arena: std.heap.ArenaAllocator = .init(app.gpa);
        defer arena.deinit();
        var keys: Keys = .{ .source = s, .by = by.? };
        switch (how) {
            .none, .compare => {},
            .text => {
                const texts = try arena.allocator().alloc([]const u8, n);
                for (texts, 0..) |*text, row| text.* = try arena.allocator().dupe(u8, (try s.vtable.cell(s.context, row, by.?.column)).text);
                keys.texts = texts;
            },
            .number => {
                const numbers = try arena.allocator().alloc(f64, n);
                for (numbers, 0..) |*number, row| {
                    const cell = try s.vtable.cell(s.context, row, by.?.column);
                    number.* = firstNumber(cell.edit_text orelse cell.text);
                }
                keys.numbers = numbers;
            },
        }
        for (order, 0..) |*row, i| row.* = @intCast(i);
        std.sort.pdq(u32, order, keys, Keys.less);
        for (order, 0..) |row, place| places[row] = @intCast(place);
    }
    app.gpa.free(t.order);
    app.gpa.free(t.places);
    t.order = order;
    t.places = places;
    t.must_sort = false;
}

/// NaN if there is none.
fn firstNumber(text: []const u8) f64 {
    var start: usize = 0;
    while (start < text.len and !std.ascii.isDigit(text[start])) start += 1;
    if (start == text.len) return std.math.nan(f64);
    var end = start;
    while (end < text.len and std.ascii.isDigit(text[end])) end += 1;
    if (end + 1 < text.len and text[end] == '.' and std.ascii.isDigit(text[end + 1])) {
        end += 1;
        while (end < text.len and std.ascii.isDigit(text[end])) end += 1;
    }
    if (0 < start and text[start - 1] == '.') start -= 1;
    // In "2020-10" it is no sign, but then that is not the first number.
    const is_negative = std.mem.endsWith(u8, text[0..start], "-") or std.mem.endsWith(u8, text[0..start], "\u{2212}");
    const v = std.fmt.parseFloat(f64, text[start..end]) catch return std.math.nan(f64);
    return if (is_negative) -v else v;
}

/// How the functions in walk.zig see it.
const Rows = struct {
    t: *const Table,

    pub fn children(r: Rows, path: []const u32) ?usize {
        return if (path.len == 0) r.t.shown else null;
    }
    pub fn uniform(r: Rows) ?i32 {
        return r.t.uniformHeight();
    }
    pub fn row(r: Rows, path: []const u32) error{}!walk.Row {
        return .{ .height = r.t.heightOf(r.t.rowAt(path[0])) };
    }
};

fn walked(t: *const Table) Rows {
    return .{ .t = t };
}

/// Where a row is. Null if it is not shown.
fn find(t: *const Table, row: usize) ?walk.Mark {
    const all = t.walked();
    if (t.count <= row) return null;
    const place = t.placeOfRow(row);
    if (t.shown <= place) return null;
    if (all.uniform() != null) return try walk.locate(all, .init(&.{@intCast(place)}));
    // Not from the top, as it is probably near.
    var m = t.first_visible orelse try walk.first(all) orelse return null;
    while (m.indexes[0] < place) m = try walk.next(all, m) orelse return null;
    while (place < m.indexes[0]) m = try walk.previous(all, m) orelse return null;
    return if (m.indexes[0] == place) m else null;
}

fn seek(t: *const Table, y: i32) ?walk.Mark {
    return try walk.seek(t.walked(), t.first_visible, y);
}

fn last(t: *const Table) ?walk.Mark {
    return if (t.full_height == 0) null else t.seek(t.full_height - 1);
}

fn rowAtMouse(t: *const Table) ?walk.Mark {
    return t.seek(@max(0, app.current.y - t.area.view.y + t.area.y));
}

/// Scrolls no more than needed to show it.
pub fn reveal(t: *Table, row: usize) void {
    // Not now, as the size may still change.
    t.wanted_in_view = row;
    t.group.widget.relayout();
}

fn show(t: *Table, m: walk.Mark) void {
    t.area.reveal(.init(t.area.x, m.y, 0, t.heightOf(t.rowOf(m))));
}

// Columns

/// Replaces all columns, also the widths that the user has chosen. Copies the labels.
pub fn setColumns(t: *Table, columns: []const Column) Error!void {
    t.closeEditor();
    const looks = try app.gpa.alloc(Look, columns.len);
    errdefer app.gpa.free(looks);
    const plain = try app.gpa.alloc(Columns.Column, columns.len);
    defer app.gpa.free(plain);
    for (columns, looks, plain) |column, *look, *p| {
        look.* = .{ .alignment = column.alignment, .color = column.color, .text_color = column.text_color, .editable = column.editable, .accepts = column.accepts, .widgets = column.widgets, .fits_widgets = column.widgets and column.width == 0, .sort = column.sort };
        p.* = .{ .label = column.label, .width = column.width, .grow = column.grow };
    }
    try t.retirePool();
    try t.heads.set(&t.group, plain, headerClicked, t);
    app.gpa.free(t.looks);
    t.looks = looks;
    t.sorted = null;
    t.chosen_column = 0;
    t.must_measure = true;
    t.must_measure_widgets = true;
    t.must_measure_each = true;
    if (t.push == .column_edge) t.push = .nothing;
    t.group.widget.relayout();
    t.group.widget.redraw();
}

/// Null for the colors of the table.
pub fn setColumnColors(t: *Table, column: usize, color: ?Color, text_color: ?Color) void {
    t.looks[column].color = color;
    t.looks[column].text_color = text_color;
    t.group.widget.redraw();
}

/// The button above a column, for another style or tooltip.
pub fn header(t: *const Table, column: usize) ?*@import("Button.zig") {
    return t.heads.list[column].button;
}

/// As it is shown, which the user may have changed.
pub fn columnWidth(t: *const Table, column: usize) i32 {
    return t.heads.list[column].width;
}

/// Shows the arrow, and sorts the rows if the column has a "sort". Null for the order that they have in the
/// source. Does not call back.
pub fn setSorted(t: *Table, sorted: ?Sorted) void {
    t.sorted = sorted;
    t.heads.arrow = if (sorted) |s| .{ .column = s.column, .direction = if (s.descending) .down else .up } else null;
    t.must_sort = true;
    t.must_measure = true;
    t.group.widget.relayout();
    t.group.widget.redraw();
}

fn headerClicked(w: *Widget, data: ?*anyopaque) void {
    const t: *Table = @ptrCast(@alignCast(data.?));
    // The rows may be sorted now. Headers do not take the focus, so it could still be open.
    t.leaveEditor() catch |err| return app.fail(err);
    t.chosen_column = t.heads.indexOf(w) orelse return;
    if (t.sorts or t.looks[t.chosen_column].sort != .none) {
        const again = if (t.sorted) |s| s.column == t.chosen_column and !s.descending else false;
        t.setSorted(.{ .column = t.chosen_column, .descending = again });
    }
    t.reason = .column;
    t.group.widget.doCallback();
}

// Editing

/// Opens a field for the text of a cell and scrolls to it. False if that cannot be edited, or if a
/// text that is being edited now cannot be used. The row becomes the current one, but this does not
/// call back.
pub fn startEdit(t: *Table, row: usize, column: usize) Error!bool {
    if (!try t.stopEdit(true)) return false;
    const s = t.source orelse return false;
    const w = &t.group.widget;
    if (s.vtable.edit == null or t.looks.len <= column or !t.looks[column].editable) return false;
    // The rows are only known after that.
    if (w.layout_damage.any()) try w.layout();
    const m = t.find(row) orelse return false;
    if (t.hasWidget(row, column)) return false;
    if (t.heightOf(row) == 0 or !w.reallyActive()) return false;
    const cell = try s.vtable.cell(s.context, row, column);
    if (cell.read_only) return false;
    const i = try t.makeEditor();
    const text = cell.edit_text orelse cell.text;
    i.kind = if (std.mem.indexOfScalar(u8, text, '\n') != null) .multiline else .normal;
    i.accepts = t.looks[column].accepts;
    try i.setText(text);
    i.select(text.len, 0);
    t.editing = .{ .row = row, .column = column };
    t.chosen_column = column;
    if (t.multiple) t.setCurrent(row) else _ = t.selectOnly(row);
    t.showCell(m, column);
    i.widget.show();
    w.relayout();
    if (i.widget.takeFocus()) app.setPendingCallback(&i.widget);
    return true;
}

/// Closes the field, after giving a changed text to the source if it is to be kept. False if the source
/// did not take it; then the field stays open. True if nothing was being edited.
pub fn stopEdit(t: *Table, keep: bool) Error!bool {
    const place = t.editing orelse return true;
    const i = t.editor.?;
    if (keep and i.widget.flags.changed) if (t.source) |s| if (s.vtable.edit) |edit| {
        _ = app.cancelPendingCallback(&i.widget);
        const text = try app.gpa.dupe(u8, i.text());
        defer app.gpa.free(text);
        if (!try edit(s.context, place.row, place.column, text)) {
            if (t.editing == null) return true;
            i.select(i.text().len, 0);
            if (i.widget.isFocused()) app.setPendingCallback(&i.widget);
            return false;
        }
        t.group.widget.redraw();
    };
    t.closeEditor();
    return true;
}

/// The user does something else. What the source does not take is lost.
fn leaveEditor(t: *Table) Error!void {
    if (!try t.stopEdit(true)) t.closeEditor();
}

fn closeEditor(t: *Table) void {
    if (t.editing == null) return;
    t.editing = null;
    const w = &t.editor.?.widget;
    _ = app.cancelPendingCallback(w);
    if (app.focus() == w) app.setFocus(&t.group.widget);
    w.hide();
    t.group.widget.redraw();
}

fn makeEditor(t: *Table) Error!*Input {
    if (t.editor) |i| return i;
    const i: *Input = try .create(&t.group, .{}, "");
    i.widget.vtable = &editor_vtable;
    i.widget.style = &editor_style;
    i.widget.flags.tab_to_focus = false;
    i.widget.when = .{ .release = true };
    i.widget.setCallback(editorLeft, t);
    i.widget.flags.invisible = true;
    t.editor = i;
    return i;
}

/// The focus has gone somewhere else.
fn editorLeft(_: *Widget, data: ?*anyopaque) void {
    const t: *Table = @ptrCast(@alignCast(data.?));
    // The user has gone to another program, and may come back.
    if (app.focus() == null) return;
    t.leaveEditor() catch |err| app.fail(err);
}

const editor_vtable: Widget.VTable = v: {
    var v = Input.vtable;
    v.handle = handleEditor;
    break :v v;
};

fn handleEditor(w: *Widget, e: Event) bool {
    if (e == .key) if (from(&w.parent.?.widget).handleEditorKey() catch |err| {
        app.fail(err);
        return true;
    }) return true;
    const used = Input.vtable.handle(w, e);
    // Or else the arrows would go on to the next widget.
    return used or (e == .key and switch (app.current.key) {
        .up, .down, .left, .right, .home, .end, .page_up, .page_down => true,
        else => false,
    });
}

/// The keys that leave the cell.
fn handleEditorKey(t: *Table) Error!bool {
    const place = t.editing orelse return false;
    const m = app.current.modifiers;
    const key = app.current.key;
    const several_lines = t.editor.?.kind == .multiline;
    if (key != .escape and key != .none) if (t.find(place.row)) |here| t.showCell(here, place.column);
    if (m.ctrl or m.alt or m.meta) {
        // As enter does not make a new line there.
        if (!several_lines or !m.ctrl or (key != .enter and key != .keypad_enter)) return false;
        try t.editor.?.insert("\n");
        return true;
    }
    switch (key) {
        .escape => t.closeEditor(),
        .enter, .keypad_enter => _ = try t.stopEdit(true),
        .tab => try t.editNext(m.shift),
        .up, .down => {
            if (several_lines) return false;
            if (!try t.stopEdit(true)) return true;
            // This may have changed the rows.
            try t.layoutNow();
            const here = t.find(t.current orelse place.row) orelse return true;
            const all = t.walked();
            const to = (if (key == .up) try walk.previous(all, here) else try walk.next(all, here)) orelse here;
            try t.goOn(to, place.column);
        },
        else => return false,
    }
    return true;
}

/// Also if the cell cannot be edited. This may call back, so do nothing after it.
fn goOn(t: *Table, to: walk.Mark, column: usize) Error!void {
    const row = t.rowOf(to);
    const changed = t.selectOnly(row);
    t.show(to);
    _ = try t.startEdit(row, column);
    if (changed) t.tellAndFinish();
}

/// The next cell that can be edited, in this row or one of those after it.
fn editNext(t: *Table, back: bool) Error!void {
    const place = t.editing.?;
    if (!try t.stopEdit(true)) return;
    try t.layoutNow();
    const s = t.source orelse return;
    const all = t.walked();
    var m = t.find(t.current orelse place.row) orelse return;
    const columns: i64 = @intCast(t.looks.len);
    const step: i64 = if (back) -1 else 1;
    var next = @as(i64, @intCast(place.column)) + step;
    // Not through a million rows that are read only.
    for (0..1000) |_| {
        while (0 <= next and next < columns) : (next += step) {
            const column: usize = @intCast(next);
            const row = t.rowOf(m);
            if (!t.looks[column].editable or t.hasWidget(row, column) or (try s.vtable.cell(s.context, row, column)).read_only) continue;
            return t.goOn(m, column);
        }
        m = (if (back) try walk.previous(all, m) else try walk.next(all, m)) orelse return;
        next = if (back) columns - 1 else 0;
    }
}

/// Where a cell is in the table, also if it cannot be seen.
fn cellRect(t: *const Table, m: walk.Mark, column: usize) Rectangle {
    const c = t.heads.list[column];
    return .init(t.area.view.x - t.area.x + c.x, t.area.view.y + m.y - t.area.y, c.width, t.heightOf(t.rowOf(m)));
}

fn showCell(t: *Table, m: walk.Mark, column: usize) void {
    const r = t.cellRect(m, column);
    const view = t.area.view;
    t.area.reveal(.init(r.x - view.x + t.area.x, m.y, r.w, r.h));
}

fn placeEditor(t: *Table) void {
    const e = t.editing orelse return;
    const w = &t.editor.?.widget;
    const m = t.find(e.row) orelse return t.closeEditor();
    const r = t.cellRect(m, e.column);
    if (r.h == 0) return t.closeEditor();
    if (r.eql(w.rect)) return;
    w.rect = r;
    w.layout_damage.contents = true;
}

fn editorAtMouse(t: *const Table) ?*Widget {
    if (t.editing == null or !Widget.eventInside(t.area.view)) return null;
    const w = &t.editor.?.widget;
    return if (Widget.eventInside(w.rect)) w else null;
}

// Widgets

/// The cell that this widget is in, also if it is somewhere within the one from Widgets.create. Only
/// valid until rows are added, removed or sorted.
pub fn placeOf(t: *const Table, w: *const Widget) ?Place {
    for (t.pool.items) |*p| if (p.widget.contains(w)) return placeOfPooled(p);
    return null;
}

/// The widget in a cell, if that can be seen now.
pub fn widgetAt(t: *const Table, row: usize, column: usize) ?*Widget {
    return if (t.pooledFor(row, column)) |p| p.widget else null;
}

fn placeOfPooled(p: *const Pooled) ?Place {
    return if (p.is_gone) null else .{ .row = p.row orelse return null, .column = p.column };
}

fn hasWidget(t: *const Table, row: usize, column: usize) bool {
    if (!t.looks[column].widgets) return false;
    const s = t.source orelse return false;
    const kit = s.vtable.widgets orelse return false;
    return if (kit.has) |has| has(s.context, row, column) else true;
}

fn pooledFor(t: *const Table, row: usize, column: usize) ?*Pooled {
    for (t.pool.items) |*p| if (p.row == row and p.column == column and !p.is_gone) return p;
    return null;
}

/// What the user is busy with stays in its row, also when that is scrolled away.
fn isBusy(p: *const Pooled) bool {
    return p.widget.containsOptional(app.focus()) or p.widget.containsOptional(app.pushed()) or app.isCallbackPending(p.widget);
}

fn takeFromRow(p: *Pooled) void {
    p.row = null;
    p.is_gone = false;
    p.is_filled = false;
    // Or else the next row would look as if the mouse was there.
    p.widget.throwFocus();
    p.widget.hide();
}

fn sparePooled(t: *Table, column: usize) Error!*Pooled {
    for (t.pool.items) |*p| if (p.row == null and p.column == column) return p;
    const s = t.source.?;
    try t.pool.ensureUnusedCapacity(app.gpa, 1);
    const w = try s.vtable.widgets.?.create(s.context, &t.group, column);
    t.pool.appendAssumeCapacity(.{ .widget = w, .column = column });
    w.hide();
    return &t.pool.items[t.pool.items.len - 1];
}

fn fillPooled(t: *Table, p: *Pooled) Error!void {
    // What was typed there comes first.
    if (p.is_filled or app.isCallbackPending(p.widget)) return;
    const s = t.source.?;
    try s.vtable.widgets.?.fill(s.context, p.row.?, p.column, p.widget);
    p.is_filled = true;
}

/// They are destroyed when the table gets its layout.
fn retirePool(t: *Table) Error!void {
    try t.retired.ensureUnusedCapacity(app.gpa, t.pool.items.len);
    for (t.pool.items) |*p| {
        t.keepFocus(p.widget);
        takeFromRow(p);
        t.retired.appendAssumeCapacity(p.widget);
    }
    t.pool.clearRetainingCapacity();
    t.widget_height = 0;
}

/// Takes the focus from something whose row is gone. Does not call back, as this may be
/// while the widgets get their places.
fn keepFocus(t: *Table, w: *Widget) void {
    const f = app.focus() orelse return;
    if (!w.contains(f)) return;
    _ = app.cancelPendingCallback(f);
    app.setFocus(&t.group.widget);
}

/// Before rows are measured.
fn checkPool(t: *Table) void {
    for (t.retired.items) |w| w.destroy();
    t.retired.clearRetainingCapacity();
    for (t.pool.items) |*p| if (p.row) |row| {
        if (!p.is_gone and row < t.count and t.hasWidget(row, p.column)) continue;
        t.keepFocus(p.widget);
        takeFromRow(p);
    };
}

/// All rows are as high as the first one needs, unless Widgets.measures_each is set.
fn measureWidgets(t: *Table) Error!void {
    if (!t.must_measure_widgets and t.restyled == app.restyled) return;
    if (t.restyled != app.restyled) t.must_measure_each = true;
    t.must_measure_widgets = false;
    t.restyled = app.restyled;
    const s = t.source orelse return;
    if (s.vtable.widgets == null) return;
    var high: i32 = 0;
    for (t.looks, 0..) |look, column| {
        if (!look.widgets) continue;
        const has_first = 0 < t.count and t.hasWidget(0, column);
        const p = (if (has_first) t.pooledFor(0, column) else null) orelse try t.sparePooled(column);
        if (has_first) {
            p.row = 0;
            try t.fillPooled(p);
        }
        const size = try p.widget.measure();
        high = @max(high, size.h);
        if (look.fits_widgets) try t.heads.fit(column, size.w);
    }
    if (high == t.widget_height) return;
    t.widget_height = high;
    t.must_measure = true;
}

/// For Source.Widgets.measures_each. Only layout measures, all others see what it found.
fn measureEach(t: *Table) Error!void {
    if (!t.measuresEach()) return;
    if (t.must_measure_each or t.own_heights.items.len != t.count) {
        try t.own_heights.resize(app.gpa, t.count);
        @memset(t.own_heights.items, unknown);
        t.must_measure_each = false;
        t.must_measure = true;
    }
    if (!t.must_measure) return;
    for (0..t.count) |row| if (t.own_heights.items[row] == unknown) {
        t.own_heights.items[row] = try t.neededHeight(row);
    };
}

/// If the widgets that have a row now do not measure what it was made for. They can have changed, or
/// something else was filled in.
fn heightsChanged(t: *Table) Error!bool {
    if (!t.measuresEach()) return false;
    var changed = false;
    // neededHeight() can add more.
    for (0..t.pool.items.len) |i| {
        // One with the focus can be out of sight, where the other cells of its row have no widgets.
        if (!t.pool.items[i].is_seen) continue;
        const place = placeOfPooled(&t.pool.items[i]) orelse continue;
        if (t.count <= place.row) continue;
        // Once for each row.
        const again = for (t.pool.items[0..i]) |*p| {
            if (p.row == place.row and !p.is_gone) break true;
        } else false;
        if (again) continue;
        const h = try t.neededHeight(place.row);
        if (h == t.own_heights.items[place.row]) continue;
        t.own_heights.items[place.row] = h;
        changed = true;
    }
    return changed;
}

/// Where a cell has no widget now, one that is free is filled for this.
fn neededHeight(t: *Table, row: usize) Error!i32 {
    var high: i32 = 0;
    for (t.looks, 0..) |look, column| {
        if (!look.widgets or !t.hasWidget(row, column)) continue;
        const p = if (t.pooledFor(row, column)) |p| p: {
            try t.fillPooled(p);
            break :p p;
        } else p: {
            const p = try t.sparePooled(column);
            const s = t.source.?;
            try s.vtable.widgets.?.fill(s.context, row, column, p.widget);
            break :p p;
        };
        high = @max(high, (try p.widget.measure()).h);
    }
    return @min(high, highest);
}

fn placeWidgets(t: *Table) Error!void {
    const s = t.source orelse return;
    if (s.vtable.widgets == null) return;
    const all = t.walked();
    const bottom = t.area.y + t.area.view.h;
    for (t.pool.items) |*p| p.is_seen = false;
    for ([_]bool{ false, true }) |takes| {
        var it = t.first_visible;
        while (it) |m| : (it = try walk.next(all, m)) {
            if (bottom <= m.y) break;
            const row = t.rowOf(m);
            for (t.looks, 0..) |look, column| {
                if (!look.widgets or !t.hasWidget(row, column)) continue;
                const p = t.pooledFor(row, column) orelse if (takes) try t.sparePooled(column) else continue;
                p.is_seen = true;
                if (!takes) continue;
                p.row = row;
                try t.fillPooled(p);
                p.widget.show();
                var r = t.cellRect(m, column);
                if (look.alignment != .left) {
                    const w = @min(r.w, (try p.widget.measure()).w);
                    r = Widget.placedIn(.init(r.x + if (look.alignment == .right) r.w - w else @divTrunc(r.w - w, 2), r.y, w, r.h), r);
                }
                try placeWidget(p.widget, r);
            }
        }
        if (takes) break;
        // First all that are free, so that no more are made than needed.
        for (t.pool.items) |*p| if (p.row != null and !p.is_seen) {
            if (!isBusy(p)) {
                takeFromRow(p);
                continue;
            }
            try t.fillPooled(p);
            // Where no click gets.
            const r = p.widget.rect;
            try placeWidget(p.widget, .init(r.x, -r.h, r.w, r.h));
        };
    }
}

fn placeWidget(v: *Widget, r: Rectangle) Error!void {
    v.layout_damage = v.layout_damage.with(.{ .x = r.x != v.rect.x, .y = r.y != v.rect.y, .w = r.w != v.rect.w, .h = r.h != v.rect.h });
    v.rect = r;
    if (!v.layout_damage.any()) return;
    try v.layout();
    v.layout_damage = .{};
}

fn layoutNow(t: *Table) Error!void {
    const w = &t.group.widget;
    if (w.layout_damage.any()) try w.layout();
}

fn widgetAtMouse(t: *const Table) ?*Widget {
    if (!Widget.eventInside(t.area.view)) return null;
    for (t.pool.items) |*p| if (placeOfPooled(p) != null and p.widget.visible() and Widget.eventInside(p.widget.rect)) return p.widget;
    return null;
}

fn sendToWidget(t: *const Table, e: Event) bool {
    return if (t.widgetAtMouse()) |v| v.send(e) else false;
}

/// This may call back, so do nothing after it.
fn pushWidget(t: *Table) Error!bool {
    if (t.widgetAtMouse() == null) return false;
    // The field that was just left may have changed the rows.
    try t.layoutNow();
    const v = t.widgetAtMouse() orelse return false;
    if (!v.send(.push)) return false;
    // Buttons do not take the focus. But keys should not go to another row, which may be out of sight.
    if (t.focusedPlace() != null and !t.poolHasFocused(v)) app.setFocus(&t.group.widget);
    // A menu has called back by now, so the row may be another one or gone.
    const place = for (t.pool.items) |*p| {
        if (p.widget == v) break placeOfPooled(p) orelse return true;
    } else return true;
    t.chosen_column = place.column;
    // With many the selection is only for clicks beside the widgets.
    if (t.multiple) t.setCurrent(place.row) else if (t.selectOnly(place.row)) t.tellAndFinish();
    return true;
}

/// The cell whose widget has the focus, or a part of it.
fn focusedPlace(t: *const Table) ?Place {
    return t.placeOf(app.focus() orelse return null);
}

/// If it is still there, and has the focus.
fn poolHasFocused(t: *const Table, v: *const Widget) bool {
    for (t.pool.items) |*p| if (p.widget == v) return v.containsOptional(app.focus());
    return false;
}

/// Scrolls to the cell. False if there is nothing that takes the focus.
fn focusWidget(t: *Table, row: usize, column: usize) Error!bool {
    if (!t.hasWidget(row, column)) return false;
    try t.layoutNow();
    t.showCell(t.find(row) orelse return false, column);
    try t.layoutNow();
    const p = t.pooledFor(row, column) orelse return false;
    // Or else "up" would begin at the last one in a group.
    const key = app.current.key;
    app.current.key = .none;
    defer app.current.key = key;
    if (!p.widget.takeFocus()) return false;
    t.chosen_column = column;
    return true;
}

/// The one that was used last, or the first one in the row.
fn focusRow(t: *Table, row: usize) Error!bool {
    if (t.chosen_column < t.looks.len and try t.focusWidget(row, t.chosen_column)) return true;
    for (0..t.looks.len) |column| if (try t.focusWidget(row, column)) return true;
    return false;
}

/// To the next widget in the row.
fn focusNext(t: *Table, place: Place, back: bool) Error!bool {
    var column = place.column;
    while (if (back) 0 < column else column + 1 < t.looks.len) {
        if (back) column -= 1 else column += 1;
        if (try t.focusWidget(place.row, column)) return true;
    }
    return false;
}

// Selection. None of these functions call back.

pub fn isSelected(t: *const Table, row: usize) bool {
    if (!t.multiple) return t.current == row;
    return row < t.selection.capacity() and t.selection.isSet(row);
}

/// True if this changed anything.
pub fn setSelected(t: *Table, row: usize, on: bool) bool {
    if (t.count <= row or t.isSelected(row) == on) return false;
    if (!t.multiple) return t.selectOnly(if (on) row else null);
    t.selection.setValue(row, on);
    t.group.widget.redraw();
    return true;
}

/// Makes this the current row, and the only one that is selected. True if other rows are selected
/// than before.
pub fn selectOnly(t: *Table, wanted: ?usize) bool {
    const row = if (wanted) |r| (if (r < t.count) r else null) else null;
    var changed = t.current != row;
    if (t.multiple) {
        const was = if (row) |r| t.selection.isSet(r) else false;
        if (was) t.selection.unset(row.?);
        changed = !was and row != null or t.selection.findFirstSet() != null;
        t.selection.unsetAll();
        if (row) |r| t.selection.set(r);
    }
    t.setCurrent(row);
    return changed;
}

/// Moves the focus to a row.
pub fn setCurrent(t: *Table, row: ?usize) void {
    t.current = row;
    t.group.widget.redraw();
}

/// All between these two that are not hidden, including them.
fn selectRange(t: *Table, a: usize, b: usize, on: bool) bool {
    const uniform = t.uniformHeight() != null;
    var changed = false;
    const first_place = t.placeOfRow(a);
    const last_place = t.placeOfRow(b);
    for (@min(first_place, last_place)..@max(first_place, last_place) + 1) |place| {
        const row = t.rowAt(place);
        if (t.selection.isSet(row) == on or (!uniform and t.heightOf(row) == 0)) continue;
        t.selection.setValue(row, on);
        changed = true;
    }
    if (changed) t.group.widget.redraw();
    return changed;
}

/// The first selected row whose number is not lower than this. For going through all of them:
/// `var it = t.nextSelected(0); while (it) |row| : (it = t.nextSelected(row + 1))`.
pub fn nextSelected(t: *const Table, start: usize) ?usize {
    if (!t.multiple) return if (t.current) |row| (if (start <= row) row else null) else null;
    var row = start;
    const bits = @bitSizeOf(usize);
    while (row < t.count) {
        // Skips many at once.
        if (row % bits == 0 and t.selection.masks[row / bits] == 0) {
            row += bits;
        } else if (t.selection.isSet(row)) return row else row += 1;
    }
    return null;
}

/// The cells of the selected rows in the order in which they are shown, with tabs between them and a line for each row, as
/// spreadsheets take it. The caller frees it.
pub fn selectedText(t: *const Table, gpa: std.mem.Allocator) Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    const s = t.source orelse return out.toOwnedSlice(gpa);
    const is_sorted = 0 < t.order.len and t.order.len == t.count and t.multiple;
    var next = if (is_sorted) 0 else t.nextSelected(0) orelse t.count;
    while (next < t.count) : (next = if (is_sorted) next + 1 else t.nextSelected(next + 1) orelse t.count) {
        const row = if (is_sorted) t.rowAt(next) else next;
        if (!t.isSelected(row)) continue;
        for (0..t.looks.len) |column| {
            if (0 < column) try out.append(gpa, '\t');
            const start = out.items.len;
            try out.appendSlice(gpa, (try s.vtable.cell(s.context, row, column)).text);
            for (out.items[start..]) |*c| if (c.* == '\t' or c.* == '\n' or c.* == '\r') {
                c.* = ' ';
            };
        }
        try out.append(gpa, '\n');
    }
    return out.toOwnedSlice(gpa);
}

/// The selected rows, see selectedText().
pub fn copy(t: *const Table, to: event.Clipboard) app.Error!void {
    const text = try t.selectedText(app.gpa);
    defer app.gpa.free(text);
    if (0 < text.len) try app.copy(text, to);
}

// Places

fn measure(w: *const Widget) Error!Widget.Size {
    const t = from(@constCast(w));
    try t.measureWidgets();
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    return .{
        .w = @max(40, t.heads.wantedWidth()) + Scrollbar.thickness + 1000 - inside.w,
        .h = t.lineHeight() * t.rows + try t.heads.height() + 1000 - inside.h,
    };
}

fn layout(w: *Widget) Error!void {
    const t = from(w);
    try Widget.layoutDefault(w);
    if (t.must_measure) t.checkPool();
    try t.measureWidgets();
    try t.measureEach();
    if (t.must_measure) {
        if (t.must_sort) try t.sortRows();
        t.must_measure = false;
        t.measureRows();
    }
    var inside = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    const high = @min(try t.heads.height(), inside.h);
    t.heads.strip = .init(inside.x, inside.y, inside.w, high);
    inside.setTop(inside.y + high);
    try t.placeRows(inside);
    // Not without end, as a widget may measure something else each time.
    for (0..3) |_| {
        if (!try t.heightsChanged()) break;
        t.measureRows();
        try t.placeRows(inside);
        w.redraw();
    }
    if (!t.area.view.isEmpty()) t.wanted_in_view = null;
    for (t.group.children.items) |child| {
        if (!child.layout_damage.any()) continue;
        try child.layout();
        child.layout_damage = .{};
    }
}

fn placeRows(t: *Table, inside: Rectangle) Error!void {
    const size: Widget.Size = .{ .w = t.heads.leastWidth(), .h = t.full_height };
    t.area.arrange(inside, size);
    if (!t.area.view.isEmpty()) if (t.wanted_in_view) |row| if (t.find(row)) |m| {
        t.show(m);
        t.area.arrange(inside, size);
    };
    t.heads.place(&t.area);
    t.first_visible = t.seek(t.area.y);
    t.placeEditor();
    try t.placeWidgets();
}

fn measureRows(t: *Table) void {
    t.first_visible = null;
    t.area.setLine(t.lineHeight());
    if (t.uniformHeight()) |h| {
        // The style may be another one by now.
        t.shown = @min(t.count, @as(usize, @intCast(@divTrunc(highest, h))));
        t.full_height = h * @as(i32, @intCast(t.shown));
        return;
    }
    var y: i32 = 0;
    for (0..t.shown) |place| {
        const h = t.heightOf(t.rowAt(place));
        if (highest - y < h) {
            t.shown = place;
            break;
        }
        if (0 < h and y <= t.area.y) {
            t.first_visible = .init(&.{@intCast(place)});
            t.first_visible.?.y = y;
        }
        y += h;
    }
    t.full_height = y;
}

// Events

fn handle(w: *Widget, e: Event) bool {
    return from(w).handleEvent(e) catch |err| {
        app.fail(err);
        return true;
    };
}

/// This may call back, so do nothing after it.
fn tell(t: *Table, reason: Reason) void {
    const w = &t.group.widget;
    t.reason = reason;
    if (w.when.changed or reason == .activated) {
        w.flags.changed = false;
        return w.doCallback();
    }
    w.flags.changed = true;
}

/// At the end of a click, or after a key. Do nothing after it.
fn finish(t: *Table) void {
    const w = &t.group.widget;
    if (!w.when.release or !(w.flags.changed or w.when.not_changed)) return;
    w.flags.changed = false;
    w.doCallback();
}

fn setEdgeCursor(t: *Table) void {
    t.group.widget.cursor = if (t.heads.isBelowMouse(&t.area) and t.heads.edgeAtMouse(&t.area) != null) .we else null;
}

fn handleEvent(t: *Table, e: Event) app.Error!bool {
    const w = &t.group.widget;
    switch (e) {
        .focus, .unfocus => {
            w.redraw();
            // The window has got the keyboard back.
            if (e == .focus and t.editing != null) if (t.editor.?.widget.takeFocus()) app.setPendingCallback(&t.editor.?.widget);
            return true;
        },
        .focus_change => return true,
        .dnd_drag => return if (t.editorAtMouse() orelse t.widgetAtMouse()) |i| i.send(e) else Widget.handleDefault(w, e),
        .enter, .move => {
            t.setEdgeCursor();
            if (t.editorAtMouse()) |i| if (i.send(e)) return true;
            if (t.area.send(e) or (t.heads.isBelowMouse(&t.area) and t.heads.send(e))) return true;
            if (t.sendToWidget(e)) return true;
            return Widget.handleDefault(w, e);
        },
        .shortcut => {
            if (!w.reallyVisible()) return false;
            if (t.heads.sendShortcut()) return true;
            for (t.pool.items) |*p| if (p.is_seen and placeOfPooled(p) != null and p.widget.send(e)) return true;
            return false;
        },
        .mouse_wheel => return t.area.send(e) or t.area.turn(app.current.dx, app.current.dy),
        .push => {
            if (w.isPushed()) return true;
            if (t.editorAtMouse()) |i| return i.send(e);
            if (t.heads.isBelowMouse(&t.area)) {
                t.heads.pushEdge(t.heads.edgeAtMouse(&t.area) orelse return t.heads.send(e));
                t.push = .column_edge;
                return true;
            }
            if (!Widget.eventInside(t.area.view)) return t.area.send(e);
            // Before the click selects something, as this may change the rows.
            try t.leaveEditor();
            if (try t.pushWidget()) return true;
            t.pushed();
            return true;
        },
        .drag => {
            if (t.push == .column_edge) {
                t.heads.dragEdge();
                w.relayout();
                w.redraw();
            } else try t.dragged();
            return true;
        },
        .release => {
            if (w.isPushed()) return true;
            const was = t.push;
            t.push = .nothing;
            if (was == .column_edge) {
                t.setEdgeCursor();
                return true;
            }
            if (was == .move or was == .stopped) {
                const landing = t.landing;
                t.setLanding(null);
                app.current.is_click = false;
                app.current.clicks = 0;
                if (landing) |l| if (t.moving) |moving| try moving.move(moving.context, t, @min(l.to, t.count));
                t.finish();
                return true;
            }
            if (was == .hold and t.multiple and t.current != null and t.selectOnly(t.current)) {
                t.tellAndFinish();
                return true;
            }
            if (t.current == null or app.current.clicks == 0) {
                t.finish();
                return true;
            }
            // Else a third click would be another double click.
            app.current.is_click = false;
            if (Widget.eventInside(t.area.view)) if (t.heads.atMouse(&t.area)) |column| {
                if (try t.startEdit(t.current.?, column)) return true;
            };
            t.tell(.activated);
            return true;
        },
        .timeout => {
            t.scrolls = false;
            if (t.push == .move) {
                t.area.scrollBy(0, @floatFromInt(t.area.edgeAtMouse() * @divTrunc(t.lineHeight() + 1, 2)));
                try t.moveOn();
            }
            return true;
        },
        .key => return t.handleKey(),
        .show, .hide, .activate, .deactivate => {
            if (e == .hide or e == .deactivate) try t.leaveEditor();
            return Group.handleWidget(w, e);
        },
        else => return Widget.handleDefault(w, e),
    }
}

fn pushed(t: *Table) void {
    const m = app.current.modifiers;
    const adds = t.multiple and (m.ctrl or m.shift);
    t.push = .select;
    if (adds) app.current.is_click = false;
    const there = t.rowAtMouse() orelse {
        // Below the last one.
        app.current.is_click = false;
        app.current.clicks = 0;
        if (!adds and t.selectOnly(null)) t.tell(.selected);
        return;
    };
    const here = t.rowOf(there);
    const column = t.heads.atMouse(&t.area);
    // Only the second click on the same row is a double click.
    if (t.current != here) app.current.clicks = 0;
    if (column) |i| t.chosen_column = i;
    var changed = false;
    if (!adds and (t.dragging != null or t.moving != null) and (!t.multiple or t.isSelected(here))) t.push = .hold;
    if (t.push == .hold and t.multiple) {
        // The others stay selected until the button goes up, as they may be dragged, too.
        t.setCurrent(here);
    } else if (!adds) {
        changed = t.selectOnly(here);
    } else {
        app.current.clicks = 0;
        if (m.ctrl and t.isSelected(here)) t.push = .deselect;
        const start = if (m.shift) t.current orelse here else here;
        changed = t.selectRange(start, here, t.push == .select);
        t.setCurrent(here);
    }
    t.show(there);
    if (changed) t.tell(.selected);
}

fn dragged(t: *Table) app.Error!void {
    if (t.push == .hold) {
        if (app.current.is_click or t.current == null) return;
        t.push = .select;
        if (t.moving != null and t.sorted == null and t.nextSelected(0) != null) {
            t.push = .move;
        } else if (try t.dragOut()) return;
    }
    if (t.push == .move) return t.moveOn();
    if (t.push == .stopped) return;
    const start = t.current orelse return;
    const there = t.rowAtMouse() orelse t.last() orelse return;
    const to = t.rowOf(there);
    if (to == start) return;
    app.current.clicks = 0;
    const changed = if (t.multiple) t.selectRange(start, to, t.push == .select) else t.selectOnly(to);
    t.setCurrent(to);
    t.show(there);
    if (changed) t.tell(.selected);
}

/// If the program began to drag something. Then do nothing after it.
fn dragOut(t: *Table) app.Error!bool {
    const d = t.dragging orelse return false;
    if (!try d.start(d.context, t)) return false;
    // There will be no release.
    t.push = .nothing;
    t.setLanding(null);
    t.finish();
    return true;
}

fn setLanding(t: *Table, landing: @FieldType(Table, "landing")) void {
    if (std.meta.eql(t.landing, landing)) return;
    t.landing = landing;
    t.group.widget.redraw();
}

/// The mouse is elsewhere while rows are moved, or the table has scrolled.
fn moveOn(t: *Table) app.Error!void {
    const w = &t.group.widget;
    if (!Widget.eventInside(.sized(w.rect.w, w.rect.h)) and try t.dragOut()) return;
    t.setLanding(t.landingAtMouse());
    if (t.scrolls or t.area.edgeAtMouse() == 0) return;
    try w.addTimeout(0.05);
    t.scrolls = true;
}

/// Null beside the table, and where the rows would stay as they are.
fn landingAtMouse(t: *const Table) @FieldType(Table, "landing") {
    const w = &t.group.widget;
    if (app.current.x < 0 or w.rect.w <= app.current.x) return null;
    const y = std.math.clamp(app.current.y - t.area.view.y, 0, @max(0, t.area.view.h - 1)) + t.area.y;
    var to = t.count;
    var line = t.full_height;
    if (t.seek(y)) |m| {
        const h = t.heightOf(t.rowOf(m));
        const after = @divTrunc(h, 2) <= y - m.y;
        to = m.indexes[0] + @as(usize, @intFromBool(after));
        line = if (after) m.y + h else m.y;
    }
    return if (t.changesOrder(to)) .{ .to = to, .y = line } else null;
}

/// False if this is between the selected rows, or beside them, and these are all.
fn changesOrder(t: *const Table, to: usize) bool {
    var first = to;
    while (0 < first and t.isSelected(first - 1)) first -= 1;
    var end = to;
    while (end < t.count and t.isSelected(end)) end += 1;
    return end - first != if (t.multiple) t.selection.count() else 1;
}

/// Past the row before or after them. This also brings together those that are not.
fn moveByKey(t: *Table, back: bool) app.Error!bool {
    const moving = t.moving orelse return false;
    if (t.sorted != null) return false;
    const first = t.nextSelected(0) orelse return false;
    var to = first;
    if (back) {
        while (0 < to) {
            to -= 1;
            if (0 < t.heightOf(to)) break;
        }
    } else {
        while (t.nextSelected(to)) |row| to = row + 1;
        while (to < t.count and t.heightOf(to) == 0) to += 1;
        to = @min(to + 1, t.count);
    }
    // At the end they stay there, instead of moving the focus to other widgets.
    if (!t.changesOrder(to)) return true;
    try moving.move(moving.context, t, to);
    if (t.current) |row| t.reveal(row);
    return true;
}

fn handleKey(t: *Table) app.Error!bool {
    const w = &t.group.widget;
    if (t.push == .move and app.current.key == .escape) {
        t.push = .stopped;
        t.setLanding(null);
        return true;
    }
    // It did not want the key.
    if (t.editing != null) return false;
    const m = app.current.modifiers;
    const key = app.current.key;
    // The places are only right if there were no changes.
    try t.layoutNow();
    const focused = t.focusedPlace();
    if (key.character()) |c| {
        // It got the key already, or gets the focus now.
        if (focused != null) return false;
        if (c == ' ' and !m.ctrl and !m.alt and !m.meta) if (t.current) |row| if (try t.focusRow(row)) {
            return if (app.focus()) |f| f.send(.key) else true;
        };
        if (c == 'c' and m.ctrl) {
            if (t.nextSelected(0) == null) return false;
            try t.copy(.clipboard);
            return true;
        }
        if (!t.multiple) return false;
        if (c == ' ') {
            const here = t.current orelse return false;
            _ = t.setSelected(here, !t.isSelected(here));
        } else if (c == 'a' and m.ctrl) {
            // All, or none with shift.
            if (t.count == 0 or !t.selectRange(t.rowAt(0), t.rowAt(t.count - 1), !m.shift)) return true;
        } else return false;
        t.tellAndFinish();
        return true;
    }
    if (key == .enter or key == .keypad_enter) {
        if (!w.when.enter_key or t.current == null) return false;
        t.tell(.activated);
        return true;
    }
    if (m.alt and !m.ctrl and !m.meta and !m.shift and (key == .up or key == .down)) return t.moveByKey(key == .up);
    if (m.alt or m.meta) return false;
    if (focused) |place| switch (key) {
        .escape => {
            app.setFocus(w);
            return true;
        },
        .left, .right => if (try t.focusNext(place, app.readingKey() == .left)) return true,
        // At the end of the row it leaves the table.
        .tab => return !m.ctrl and try t.focusNext(place, m.shift),
        else => {},
    };
    if (key == .f2) {
        const row = t.current orelse return false;
        if (try t.startEdit(row, t.chosen_column)) return true;
        for (0..t.looks.len) |column| if (try t.startEdit(row, column)) return true;
        return false;
    }
    const all = t.walked();
    const page = @max(1, t.area.view.h - t.lineHeight());
    const here = if (t.current) |row| t.find(row) else null;
    const to: ?walk.Mark = switch (key) {
        .up => if (here) |v| try walk.previous(all, v) else t.first_visible,
        .down => if (here) |v| try walk.next(all, v) else t.first_visible,
        .home => try walk.first(all),
        .end => t.last(),
        .page_up => if (here) |v| t.seek(@max(0, v.y - page)) else t.first_visible,
        .page_down => if (here) |v| t.seek(v.y + page) orelse t.last() else t.first_visible,
        .left, .right => {
            const line: f64 = @floatFromInt(t.lineHeight());
            t.area.scrollBy(if (key == .left) -line else line, 0);
            return true;
        },
        else => return false,
    };
    // At the end it stays here, instead of moving the focus to other widgets.
    const target = to orelse return true;
    const row = t.rowOf(target);
    var changed = false;
    if (t.multiple and m.shift) {
        changed = t.selectRange(if (here) |v| t.rowOf(v) else row, row, true);
        t.setCurrent(row);
    } else if (t.multiple and m.ctrl) {
        t.setCurrent(row);
    } else changed = t.selectOnly(row);
    t.show(target);
    // The focus goes along.
    if (focused) |place| if (!try t.focusWidget(row, place.column)) app.setFocus(w);
    if (changed) t.tellAndFinish();
    return true;
}

/// This may call back, so do nothing after it.
fn tellAndFinish(t: *Table) void {
    // The callback may destroy the table.
    const told = t.group.widget.when.changed;
    t.tell(.selected);
    if (!told) t.finish();
}

// Appearance

fn draw(w: *Widget, c: *Canvas) Error!void {
    const t = from(w);
    const own = w.damage.own();
    w.flags.highlight = false;
    if (own) {
        try w.drawBox(c);
        try c.pushClip(t.area.view);
        defer c.popClip();
        try t.drawRows(c);
    } else for (t.pool.items) |*p| {
        if (!p.widget.damage.any()) continue;
        // With what is behind it.
        try c.pushClip(t.area.view);
        defer c.popClip();
        try c.pushClip(p.widget.rect);
        defer c.popClip();
        if (p.widget.visible()) try t.drawRows(c);
        p.widget.damage = .{};
    }
    if (t.editor) |i| {
        try c.pushClip(t.area.view);
        defer c.popClip();
        if (own) i.widget.damage = .{ .all = true, .expose = true };
        if (i.widget.damage.any()) try Group.drawChild(&i.widget, c);
    }
    try t.heads.draw(c, &t.area, w, own);
    try t.area.draw(c, own);
}

fn drawCell(c: *Canvas, text: []const u8, r: Rectangle, alignment: Column.Alignment) Error!void {
    var flags = Widget.onScreen(.{ .raw_label = true, .align_left = alignment == .left, .align_right = alignment == .right });
    const room: f32 = @floatFromInt(r.w);
    if (std.mem.indexOfScalar(u8, text, '\n') != null or try c.textWidth(text) <= room) return label_text.drawText(c, text, r, flags);
    // Numbers without their first digits would be other numbers, so the start is always there, and
    // the end shows that something is missing.
    const dots = "\u{2026}";
    const wide: i32 = @intFromFloat(@ceil(try c.textWidth(dots)));
    // Hebrew and Arabic start at the right.
    const is_rtl = bidi.isNeeded(text) and rtl: {
        const p: bidi.Paragraph = try .init(app.gpa, text, .automatic);
        defer p.deinit(app.gpa);
        break :rtl p.level == 1;
    };
    flags.align_left = !is_rtl;
    flags.align_right = is_rtl;
    {
        try c.pushClip(.init(if (is_rtl) r.x + wide else r.x, r.y, r.w - wide, r.h));
        defer c.popClip();
        try label_text.drawText(c, text, r, flags);
    }
    try label_text.drawText(c, dots, .init(if (is_rtl) r.x else r.right() - wide, r.y, wide, r.h), flags);
}

fn drawRows(t: *Table, c: *Canvas) Error!void {
    const w = &t.group.widget;
    const view = t.area.view;
    const inactive = !w.reallyActive();
    c.setStyle(w.style, .{ .inactive_r = inactive });
    c.color = w.style.get(.color);
    c.fillRect(view);
    const size = c.size;
    var it = t.first_visible;
    while (it) |m| : (it = try walk.next(t.walked(), m)) {
        const y = view.y + m.y - t.area.y;
        if (view.bottom() <= y) break;
        const row = t.rowOf(m);
        const line: Rectangle = .init(view.x, y, view.w, t.heightOf(row));
        if (!c.isVisible(line)) continue;
        const selected = t.isSelected(row);
        const behind: ?Color = if (selected) w.style.get(.selection_color) else if (m.indexes[0] % 2 == 1) t.stripe_color else null;
        if (behind) |color| {
            c.color = color;
            c.fillRect(line);
        }
        const base = behind orelse w.style.get(.color);
        if (t.source) |s| {
            for (t.heads.list, t.looks, 0..) |column, look, i| {
                const r: Rectangle = .init(view.x - t.area.x + column.x, y, column.width, line.h);
                if (!c.isVisible(r)) continue;
                const cell = try s.vtable.cell(s.context, row, i);
                var color = base;
                var ink = w.style.get(.text_color);
                if (selected) {
                    ink = w.style.get(.selection_text_color).contrast(base);
                } else {
                    if (cell.color orelse look.color) |own| {
                        c.color = own;
                        c.fillRect(r);
                        color = own;
                    }
                    ink = cell.text_color orelse look.text_color orelse ink.contrast(color);
                }
                if (if (look.widgets) t.pooledFor(row, i) else null) |p| {
                    if (selected) {
                        // Light, as the widgets have their own colors for text.
                        c.color = w.style.get(.color).lerp(base, 0.25);
                        c.fillRect(r);
                    }
                    p.widget.flags.inactive_r = p.widget.flags.inactive or inactive;
                    p.widget.damage = .{ .all = true, .expose = true };
                    try c.pushClip(r);
                    defer c.popClip();
                    try Group.drawChild(p.widget, c);
                    continue;
                }
                c.color = if (inactive) ink.lerp(color, 0.5) else ink;
                c.background = color;
                c.font = cell.font orelse w.style.get(.text_font);
                c.size = size;
                try c.pushClip(r);
                defer c.popClip();
                try drawCell(c, cell.text, .init(r.x + margin, r.y, r.w - 2 * margin, r.h), look.alignment);
            }
        }
        if (t.current == row and w.isFocused()) c.focusRect(line);
    }
    if (t.landing) |l| {
        c.color = w.style.get(.selection_color);
        c.fillRect(.init(view.x, std.math.clamp(view.y + l.y - t.area.y - 1, view.y, @max(view.y, view.bottom() - 2)), view.w, 2));
    }
}
