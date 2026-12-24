// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A table for any number of rows. It asks the program for the text and the look of a cell when that
//! has to be drawn, and only then. So a million rows cost no more than those that can be seen. The
//! only widget in it is a field for the cell that the user is editing, see Source.VTable.edit.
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
    };
};

pub const Column = struct {
    /// For a button above the rows. There are none if all of these are empty.
    label: []const u8 = "",
    /// In pixels. At least this much if the column can grow.
    width: i32 = 0,
    /// Its part of the room that is left, as in Browser.Column.
    grow: u16 = 0,
    alignment: Alignment = .left,
    /// Behind the text.
    color: ?Color = null,
    text_color: ?Color = null,
    /// A double click or F2 opens a field for the text, if the source has an "edit". Double clicks do not
    /// activate the row there.
    editable: bool = false,
    /// What can be typed.
    accepts: Input.Accepts = .anything,

    pub const Alignment = enum { left, center, right };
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

group: Group,
/// Change it with setSource().
source: ?Source = null,
/// Of all rows, if the source does not tell their heights. If null it goes by the size of
/// the text. Call rowsChanged() after setting this.
row_height: ?i32 = null,
/// If more than one row can be selected.
multiple: bool = false,
/// Behind every second row.
stripe_color: ?Color = null,
/// If a click on a header changes "sorted", with an arrow in the header. The program sorts its rows
/// in the callback, and then calls rowsChanged().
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
push: enum { nothing, select, deselect, column_edge } = .nothing,

const Look = struct { alignment: Column.Alignment, color: ?Color, text_color: ?Color, editable: bool, accepts: Input.Accepts };

/// Pixels are counted with 31 bits, and there has to be some room for sums. That is enough for
/// 67 million rows of 16 pixels.
const highest = 1 << 30;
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
    t.selection.deinit(app.gpa);
    t.group.deinit();
    app.gpa.destroy(t);
}

// Rows

/// Nothing is selected after this.
pub fn setSource(t: *Table, source: ?Source) Error!void {
    t.closeEditor();
    t.source = source;
    t.current = null;
    t.selection.unsetAll();
    t.area.scrollTo(0, 0);
    try t.rowsChanged();
}

/// Call this when there are other rows or heights than before. Those with the same number stay
/// selected; see selectOnly() if they mean something else now. If only the looks of
/// cells changed then `group.widget.redraw()` is enough. A cell that is being edited stays open if
/// there still is a row with its number.
pub fn rowsChanged(t: *Table) Error!void {
    const n = if (t.source) |s| s.vtable.rows(s.context) else 0;
    if (t.editing) |e| if (e.row >= n) t.closeEditor();
    try t.selection.resize(app.gpa, n, false);
    t.setCount(n);
    if (t.current) |row| if (row >= n) {
        t.current = null;
    };
}

fn setCount(t: *Table, n: usize) void {
    t.count = n;
    t.shown = @min(n, if (t.uniformHeight()) |h| @as(usize, @intCast(@divTrunc(highest, h))) else highest);
    t.first_visible = null;
    t.must_measure = true;
    t.group.widget.relayout();
    t.group.widget.redraw();
}

/// Call this after the program has put new rows in front of the one that had this number. The same
/// rows as before stay selected.
pub fn rowsInserted(t: *Table, at: usize, n: usize) Error!void {
    const old = t.count;
    const start = @min(at, old);
    try t.selection.resize(app.gpa, old + n, false);
    var i = old;
    while (i > start) {
        i -= 1;
        t.selection.setValue(i + n, t.selection.isSet(i));
    }
    t.selection.setRangeValue(.{ .start = start, .end = start + n }, false);
    if (t.current) |*row| if (row.* >= start) {
        row.* += n;
    };
    if (t.editing) |*e| if (e.row >= start) {
        e.row += n;
    };
    t.count = old + n;
    try t.rowsChanged();
}

/// Call this after the program has removed rows, beginning with this one.
pub fn rowsRemoved(t: *Table, at: usize, n: usize) Error!void {
    const old = t.count;
    const start = @min(at, old);
    const gone = @min(n, old - start);
    if (t.editing) |*e| if (e.row >= start + gone) {
        e.row -= gone;
    } else if (e.row >= start) t.closeEditor();
    for (start + gone..old) |i| t.selection.setValue(i - gone, t.selection.isSet(i));
    t.selection.setRangeValue(.{ .start = old - gone, .end = old }, false);
    if (t.current) |row| if (row >= start) {
        if (row >= start + gone) {
            t.current = row - gone;
        } else {
            // The focus stays near. But if it is the selection then that is gone.
            t.current = if (t.multiple and old > gone) @min(start, old - gone - 1) else null;
        }
    };
    t.count = old - gone;
    try t.rowsChanged();
}

fn uniformHeight(t: *const Table) ?i32 {
    if (t.source) |s| if (s.vtable.height != null) return null;
    return t.lineHeight();
}

fn lineHeight(t: *const Table) i32 {
    const style = t.group.widget.style;
    return @max(1, t.row_height orelse @as(i32, @intFromFloat(style.get(.text_size) + style.get(.leading) + 2.5)));
}

/// 0 if it is hidden.
fn heightOf(t: *const Table, row: usize) i32 {
    return t.uniformHeight() orelse height: {
        const s = t.source.?;
        break :height std.math.clamp(s.vtable.height.?(s.context, row), 0, highest);
    };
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
        return .{ .height = r.t.heightOf(path[0]) };
    }
};

fn walked(t: *const Table) Rows {
    return .{ .t = t };
}

/// Where a row is. Null if it is not shown.
fn find(t: *const Table, row: usize) ?walk.Mark {
    const all = t.walked();
    if (row >= t.shown) return null;
    if (all.uniform() != null) return try walk.locate(all, .init(&.{@intCast(row)}));
    // Not from the top, as it is probably near.
    var m = t.first_visible orelse try walk.first(all) orelse return null;
    while (m.indexes[0] < row) m = try walk.next(all, m) orelse return null;
    while (m.indexes[0] > row) m = try walk.previous(all, m) orelse return null;
    return if (m.indexes[0] == row) m else null;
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
    t.area.reveal(.init(t.area.x, m.y, 0, t.heightOf(m.indexes[0])));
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
        look.* = .{ .alignment = column.alignment, .color = column.color, .text_color = column.text_color, .editable = column.editable, .accepts = column.accepts };
        p.* = .{ .label = column.label, .width = column.width, .grow = column.grow };
    }
    try t.heads.set(&t.group, plain, headerClicked, t);
    app.gpa.free(t.looks);
    t.looks = looks;
    t.sorted = null;
    t.chosen_column = 0;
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

/// Shows the arrow, and nothing else. The order of the rows is up to the program.
pub fn setSorted(t: *Table, sorted: ?Sorted) void {
    t.sorted = sorted;
    t.heads.arrow = if (sorted) |s| .{ .column = s.column, .direction = if (s.descending) .down else .up } else null;
    t.group.widget.redraw();
}

fn headerClicked(w: *Widget, data: ?*anyopaque) void {
    const t: *Table = @ptrCast(@alignCast(data.?));
    // The rows may be sorted now. Headers do not take the focus, so it could still be open.
    t.leaveEditor() catch |err| return app.fail(err);
    t.chosen_column = t.heads.indexOf(w) orelse return;
    if (t.sorts) {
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
    if (s.vtable.edit == null or column >= t.looks.len or !t.looks[column].editable) return false;
    // The rows are only known after that.
    if (w.layout_damage.any()) try w.layout();
    const m = t.find(row) orelse return false;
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
    const row: usize = to.indexes[0];
    const changed = t.selectOnly(row);
    t.show(to);
    _ = try t.startEdit(row, column);
    if (changed) t.tellAndFinish();
}

/// The next cell that can be edited, in this row or one of those after it.
fn editNext(t: *Table, back: bool) Error!void {
    const place = t.editing.?;
    if (!try t.stopEdit(true)) return;
    const s = t.source orelse return;
    const all = t.walked();
    var m = t.find(t.current orelse place.row) orelse return;
    const columns: i64 = @intCast(t.looks.len);
    const step: i64 = if (back) -1 else 1;
    var next = @as(i64, @intCast(place.column)) + step;
    // Not through a million rows that are read only.
    for (0..1000) |_| {
        while (next >= 0 and next < columns) : (next += step) {
            const column: usize = @intCast(next);
            if (!t.looks[column].editable or (try s.vtable.cell(s.context, m.indexes[0], column)).read_only) continue;
            return t.goOn(m, column);
        }
        m = (if (back) try walk.previous(all, m) else try walk.next(all, m)) orelse return;
        next = if (back) columns - 1 else 0;
    }
}

/// Where a cell is in the table, also if it cannot be seen.
fn cellRect(t: *const Table, m: walk.Mark, column: usize) Rectangle {
    var x = t.area.view.x - t.area.x;
    for (t.heads.list[0..column]) |c| x += c.width;
    return .init(x, t.area.view.y + m.y - t.area.y, t.heads.list[column].width, t.heightOf(m.indexes[0]));
}

fn showCell(t: *Table, m: walk.Mark, column: usize) void {
    const r = t.cellRect(m, column);
    const view = t.area.view;
    t.area.reveal(.init(r.x - view.x + t.area.x, m.y, @min(r.w, view.w), r.h));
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

// Selection. None of these functions call back.

pub fn isSelected(t: *const Table, row: usize) bool {
    if (!t.multiple) return t.current == row;
    return row < t.selection.capacity() and t.selection.isSet(row);
}

/// True if this changed anything.
pub fn setSelected(t: *Table, row: usize, on: bool) bool {
    if (row >= t.count or t.isSelected(row) == on) return false;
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
    for (@min(a, b)..@max(a, b) + 1) |row| {
        if (t.selection.isSet(row) == on or (!uniform and t.heightOf(row) == 0)) continue;
        t.selection.setValue(row, on);
        changed = true;
    }
    if (changed) t.group.widget.redraw();
    return changed;
}

/// The first selected row that is not before this one. For going through all of them:
/// `var it = t.nextSelected(0); while (it) |row| : (it = t.nextSelected(row + 1))`.
pub fn nextSelected(t: *const Table, start: usize) ?usize {
    if (!t.multiple) return if (t.current) |row| (if (row >= start) row else null) else null;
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

/// The cells of the selected rows, with tabs between them and a line for each row, as
/// spreadsheets take it. The caller frees it.
pub fn selectedText(t: *const Table, gpa: std.mem.Allocator) Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    const s = t.source orelse return out.toOwnedSlice(gpa);
    var it = t.nextSelected(0);
    while (it) |row| : (it = t.nextSelected(row + 1)) {
        for (0..t.looks.len) |column| {
            if (column > 0) try out.append(gpa, '\t');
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
    if (text.len > 0) try app.copy(text, to);
}

// Places

fn measure(w: *const Widget) Error!Widget.Size {
    const t = from(@constCast(w));
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    return .{
        .w = @max(40, t.heads.wantedWidth()) + Scrollbar.thickness + 1000 - inside.w,
        .h = t.lineHeight() * t.rows + try t.heads.height() + 1000 - inside.h,
    };
}

fn layout(w: *Widget) Error!void {
    const t = from(w);
    try Widget.layoutDefault(w);
    if (t.must_measure) {
        t.must_measure = false;
        t.measureRows();
    }
    var inside = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    const high = @min(try t.heads.height(), inside.h);
    t.heads.strip = .init(inside.x, inside.y, inside.w, high);
    inside.setTop(inside.y + high);
    const size: Widget.Size = .{ .w = t.heads.leastWidth(), .h = t.full_height };
    t.area.arrange(inside, size);
    if (!t.area.view.isEmpty()) if (t.wanted_in_view) |row| {
        t.wanted_in_view = null;
        if (t.find(row)) |m| {
            t.show(m);
            t.area.arrange(inside, size);
        }
    };
    t.heads.place(&t.area);
    t.first_visible = t.seek(t.area.y);
    t.placeEditor();
    for (t.group.children.items) |child| {
        if (!child.layout_damage.any()) continue;
        try child.layout();
        child.layout_damage = .{};
    }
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
    for (0..t.shown) |row| {
        const h = t.heightOf(row);
        if (h > highest - y) {
            t.shown = row;
            break;
        }
        if (h > 0 and y <= t.area.y) {
            t.first_visible = .init(&.{@intCast(row)});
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
        .dnd_drag => return if (t.editorAtMouse()) |i| i.send(e) else Widget.handleDefault(w, e),
        .enter, .move => {
            t.setEdgeCursor();
            if (t.editorAtMouse()) |i| if (i.send(e)) return true;
            if (t.area.send(e) or (t.heads.isBelowMouse(&t.area) and t.heads.send(e))) return true;
            return Widget.handleDefault(w, e);
        },
        .shortcut => return w.reallyVisible() and t.heads.sendShortcut(),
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
            t.pushed();
            return true;
        },
        .drag => {
            if (t.push == .column_edge) {
                t.heads.dragEdge();
                w.relayout();
                w.redraw();
            } else t.dragged();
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
    const here: usize = there.indexes[0];
    const column = t.heads.atMouse(&t.area);
    // Only the second click on the same row is a double click.
    if (t.current != here) app.current.clicks = 0;
    if (column) |i| t.chosen_column = i;
    var changed = false;
    if (!adds) {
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

fn dragged(t: *Table) void {
    const start = t.current orelse return;
    const there = t.rowAtMouse() orelse t.last() orelse return;
    const to: usize = there.indexes[0];
    if (to == start) return;
    app.current.clicks = 0;
    const changed = if (t.multiple) t.selectRange(start, to, t.push == .select) else t.selectOnly(to);
    t.setCurrent(to);
    t.show(there);
    if (changed) t.tell(.selected);
}

fn handleKey(t: *Table) app.Error!bool {
    const w = &t.group.widget;
    // It did not want the key.
    if (t.editing != null) return false;
    const m = app.current.modifiers;
    const key = app.current.key;
    // The places are only right if there were no changes.
    if (w.layout_damage.any()) try w.layout();
    if (key.character()) |c| {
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
            if (t.count == 0 or !t.selectRange(0, t.count - 1, !m.shift)) return true;
        } else return false;
        t.tellAndFinish();
        return true;
    }
    if (key == .enter or key == .keypad_enter) {
        if (!w.when.enter_key or t.current == null) return false;
        t.tell(.activated);
        return true;
    }
    if (m.alt or m.meta) return false;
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
    const row: usize = target.indexes[0];
    var changed = false;
    if (t.multiple and m.shift) {
        changed = t.selectRange(if (here) |v| v.indexes[0] else row, row, true);
        t.setCurrent(row);
    } else if (t.multiple and m.ctrl) {
        t.setCurrent(row);
    } else changed = t.selectOnly(row);
    t.show(target);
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
    var flags: Flags = .{ .raw_label = true, .align_left = alignment == .left, .align_right = alignment == .right };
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
        if (y >= view.bottom()) break;
        const row: usize = m.indexes[0];
        const line: Rectangle = .init(view.x, y, view.w, t.heightOf(row));
        if (!c.isVisible(line)) continue;
        const selected = t.isSelected(row);
        const behind: ?Color = if (selected) w.style.get(.selection_color) else if (row % 2 == 1) t.stripe_color else null;
        if (behind) |color| {
            c.color = color;
            c.fillRect(line);
        }
        const base = behind orelse w.style.get(.color);
        if (t.source) |s| {
            var x = view.x - t.area.x;
            for (t.heads.list, t.looks, 0..) |column, look, i| {
                const r: Rectangle = .init(x, y, column.width, line.h);
                x += column.width;
                if (r.x >= view.right()) break;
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
}
