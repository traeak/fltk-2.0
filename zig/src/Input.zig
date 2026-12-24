// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A field for typing text into, with one line or several.

const std = @import("std");
const bidi = @import("bidi.zig");
const line_break = @import("line_break.zig");
const shape = @import("shape.zig");
const Spot = shape.Spot;
const Color = @import("color.zig").Color;
const app = @import("app.zig");
const event = @import("event.zig");
const Event = event.Event;
const Canvas = @import("Canvas.zig");
const Codepoints = @import("fonts.zig").Codepoints;
const Font = @import("fonts.zig").Font;
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const digits = @import("digits.zig");
const Widget = @import("Widget.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Input = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default };
pub var output_style: Style = .{ .parent = &Style.default };

pub const Kind = enum {
    normal,
    /// Shows stars, and does not copy.
    secret,
    multiline,
    /// Several lines, broken between words to fit the width.
    word_wrap,
};

/// For fields that only take numbers. Does not check that it is a whole one.
pub const Accepts = enum {
    anything,
    integer,
    number,

    pub fn allows(a: Accepts, new: []const u8) bool {
        const characters = switch (a) {
            .anything => return true,
            .integer => "+-0123456789",
            .number => "+-.0123456789eE",
        };
        return std.mem.indexOfNone(u8, new, characters) == null;
    }
};

widget: Widget,
kind: Kind = .normal,
/// The user can select and copy the text, but not change it.
read_only: bool = false,
/// Typing and pasting anything else does nothing.
accepts: Accepts = .anything,
/// How much text it should have room for, see Widget.measure.
columns: u16 = 20,
/// The up and down keys, the wheel, and dragging with alt change the digit at the
/// cursor. The other text can be anything, such as a formula.
changes_digits: bool = false,
/// Where dragging a digit has got to.
digit_x: ?i32 = null,
turned: f64 = 0,
rows: u16 = 1,
buffer: std.ArrayList(u8) = .empty,
/// Byte offsets into the text. What is between them is selected.
cursor: usize = 0,
mark: usize = 0,
/// Lines of Chinese and Japanese are divided without a space. Then the cursor can be in the same
/// place at the end of a line, if this is set, and at the start of the next one. Where Hebrew or
/// Arabic begins or ends, it is beside the character before it if this is set.
at_line_end: bool = false,
/// The button went down here, on the selected text. If the mouse moves then that is
/// dragged, or else the cursor goes here.
drag_from: ?usize = null,
/// Where the text would go that is dragged over this.
drop_at: ?usize = null,
scroll_x: i32 = 0,
scroll_y: i32 = 0,
/// Where the up and down keys try to stay.
wanted_x: ?f32 = null,
undo_state: Undo = .{},

const Undo = struct {
    /// What was removed, and how much was put before `at` instead.
    removed: std.ArrayList(u8) = .empty,
    inserted: usize = 0,
    at: ?usize = null,
    is_redo: bool = false,
};

/// For widgets that use a field as a part of them and look at its keys first.
pub const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy, .prefers_focus = true };
const output_vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy };

/// The label goes to the left of it, unless the alignment is changed.
pub fn create(group: *Group, rect: Rectangle, label: []const u8) Error!*Input {
    const i = try app.gpa.create(Input);
    i.* = .{ .widget = .{
        .vtable = &vtable,
        .rect = rect,
        .label = label,
        .style = &default_style,
        .cursor = .insert,
        .flags = .{ .align_left = true, .tab_to_focus = true, .click_to_focus = true },
    } };
    errdefer i.widget.destroy();
    try group.add(&i.widget);
    return i;
}

/// Only shows text. Others change it with setText().
pub fn createOutput(group: *Group, rect: Rectangle, label: []const u8) Error!*Input {
    const i = try create(group, rect, label);
    i.read_only = true;
    i.widget.vtable = &output_vtable;
    i.widget.style = &output_style;
    return i;
}

/// See `changes_digits`. Set `accepts` to allow only numbers.
pub fn createNumeric(group: *Group, rect: Rectangle, label: []const u8) Error!*Input {
    const i = try create(group, rect, label);
    i.changes_digits = true;
    i.columns = 10;
    return i;
}

fn from(w: *Widget) *Input {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const i = from(w);
    i.buffer.deinit(app.gpa);
    i.undo_state.removed.deinit(app.gpa);
    w.deinit();
    app.gpa.destroy(i);
}

// The text

/// Valid until the next change.
pub fn text(i: *const Input) []const u8 {
    return i.buffer.items;
}

/// Does not call back, and cannot be undone.
pub fn setText(i: *Input, new: []const u8) Error!void {
    const owned = try app.gpa.dupe(u8, new);
    i.buffer.deinit(app.gpa);
    i.buffer = .fromOwnedSlice(owned);
    i.undo_state.at = null;
    i.cursor = if (i.isMultiline()) 0 else new.len;
    i.mark = i.cursor;
    i.wanted_x = null;
    i.scroll_x = 0;
    i.scroll_y = 0;
    i.widget.flags.changed = false;
    _ = app.cancelPendingCallback(&i.widget);
    i.update();
}

pub fn selected(i: *const Input) []const u8 {
    return i.buffer.items[@min(i.cursor, i.mark)..@max(i.cursor, i.mark)];
}

pub fn select(i: *Input, cursor: usize, mark: usize) void {
    i.wanted_x = null;
    i.cursor = @min(cursor, i.buffer.items.len);
    i.mark = @min(mark, i.buffer.items.len);
    i.at_line_end = false;
    i.update();
}

/// Replaces the part between two offsets and puts the cursor after it. All
/// editing goes through this. The new text must not be part of this field.
pub fn replace(i: *Input, a: usize, b: usize, new: []const u8) Error!void {
    if (i.read_only or !i.accepts.allows(new)) return;
    i.changed(try i.exchange(a, b, new));
}

/// Without telling anybody. Returns the end of the new text.
fn exchange(i: *Input, a: usize, b: usize, new: []const u8) Error!usize {
    const start = @min(a, b, i.buffer.items.len);
    const end = @min(@max(a, b), i.buffer.items.len);
    const n = end - start;
    const u = &i.undo_state;
    try i.buffer.ensureUnusedCapacity(app.gpa, new.len);
    try u.removed.ensureUnusedCapacity(app.gpa, n);

    // Joins this with the previous change if they touch.
    if (u.is_redo) u.at = null;
    u.is_redo = false;
    const old = i.buffer.items[start..end];
    if (n > 0) {
        if (u.at == start) {
            u.removed.appendSliceAssumeCapacity(old);
        } else if (u.at == end and u.inserted == 0) {
            u.removed.insertSliceAssumeCapacity(0, old);
        } else if (u.at == end and n < u.inserted) {
            u.inserted -= n;
        } else {
            u.removed.clearRetainingCapacity();
            u.removed.appendSliceAssumeCapacity(old);
            u.inserted = 0;
        }
        u.at = start;
    }
    if (new.len > 0 and u.at != start) {
        u.removed.clearRetainingCapacity();
        u.inserted = 0;
    }
    u.inserted += new.len;
    u.at = start + new.len;

    i.buffer.replaceRangeAssumeCapacity(start, n, new);
    return start + new.len;
}

/// Replaces what is selected.
pub fn insert(i: *Input, new: []const u8) Error!void {
    try i.replace(i.cursor, i.mark, new);
}

pub fn copy(i: *const Input, to: event.Clipboard) app.Error!void {
    if (i.kind == .secret or i.cursor == i.mark) return;
    try app.copy(i.selected(), to);
}

pub fn cut(i: *Input) app.Error!void {
    if (i.cursor == i.mark) return;
    try i.copy(.clipboard);
    try i.insert("");
}

pub fn paste(i: *Input, source: event.Clipboard) void {
    app.paste(&i.widget, source);
}

/// Doing it again redoes the change.
pub fn undo(i: *Input) Error!void {
    const u = &i.undo_state;
    const at = u.at orelse return;
    if (u.removed.items.len == 0 and u.inserted == 0) return;
    const start = at - u.inserted;
    var taken: std.ArrayList(u8) = .empty;
    errdefer taken.deinit(app.gpa);
    try taken.appendSlice(app.gpa, i.buffer.items[start..at]);
    try i.buffer.replaceRange(app.gpa, start, u.inserted, u.removed.items);
    u.inserted = u.removed.items.len;
    u.at = start + u.inserted;
    u.removed.deinit(app.gpa);
    u.removed = taken;
    u.is_redo = !u.is_redo;
    i.changed(start + u.inserted);
}

/// This may call back, so do nothing after it.
fn changed(i: *Input, cursor: usize) void {
    i.select(cursor, cursor);
    // Beside what was typed, also where the direction changes.
    const start, const end = i.paragraphAt(i.cursor);
    if (i.kind != .secret and i.cursor > start and shape.isNeeded(i.buffer.items[start..end])) i.at_line_end = true;
    i.tell();
}

fn tell(i: *Input) void {
    const w = &i.widget;
    w.flags.changed = true;
    if (w.when.changed) return w.doCallback();
    if (w.when.release or w.when.enter_key) app.setPendingCallback(w);
}

/// Makes the digit at the cursor larger or smaller by so many. This may call back,
/// so do nothing after it.
pub fn changeDigit(i: *Input, by: i32) Error!void {
    if (i.read_only or by == 0) return;
    var new: std.ArrayList(u8) = .empty;
    defer new.deinit(app.gpa);
    try new.appendSlice(app.gpa, i.text());
    // The digit is selected afterwards.
    var at = if (i.mark > i.cursor) i.mark - 1 else if (i.mark < i.cursor) i.cursor - 1 else i.cursor;
    for (0..@abs(by)) |_| at = try digits.step(app.gpa, &new, at, by > 0, i.accepts != .integer) orelse return;
    const old = i.text();
    // Only what is different, for undo.
    const start = std.mem.indexOfDiff(u8, old, new.items) orelse return i.select(at, at + 1);
    var same: usize = 0;
    while (same < @min(old.len, new.items.len) - start and old[old.len - 1 - same] == new.items[new.items.len - 1 - same]) same += 1;
    _ = try i.exchange(start, old.len - same, new.items[start .. new.items.len - same]);
    i.select(at, at + 1);
    const w = &i.widget;
    if (!w.when.changed and w.when.enter_key) {
        // The number is complete.
        _ = app.cancelPendingCallback(w);
        return w.doCallback();
    }
    i.tell();
}

fn update(i: *Input) void {
    i.widget.redrawFor(.{ .value = true });
}

// Places in the text

fn isMultiline(i: *const Input) bool {
    return i.kind == .multiline or i.kind == .word_wrap;
}

fn next(i: *const Input, at: usize) usize {
    var it: Codepoints = .{ .bytes = i.buffer.items, .pos = at };
    _ = it.next();
    return it.pos;
}

fn previous(i: *const Input, at: usize) usize {
    if (at == 0) return 0;
    var p = at - 1;
    while (p > 0 and at - p < 4 and i.buffer.items[p] & 0xc0 == 0x80) p -= 1;
    return if (i.next(p) == at) p else at - 1;
}

fn isWord(c: u8) bool {
    return c >= 128 or std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "#%&-/@\\_~", c) != null;
}

pub fn wordEnd(i: *const Input, from_index: usize) usize {
    const t = i.buffer.items;
    if (i.kind == .secret) return t.len;
    var p = from_index;
    while (p < t.len and (p == 0 or !isWord(t[p - 1]))) p += 1;
    while (p < t.len and isWord(t[p])) p += 1;
    return p;
}

pub fn wordStart(i: *const Input, from_index: usize) usize {
    const t = i.buffer.items;
    if (i.kind == .secret or t.len == 0) return 0;
    var p = @min(from_index, t.len);
    while (p > 0 and (p == t.len or !isWord(t[p]))) p -= 1;
    while (p > 0 and isWord(t[p - 1])) p -= 1;
    return p;
}

/// Goes through a line as it is shown: control characters look like ^A, tabs
/// fill up to eight columns.
const Walker = struct {
    i: *const Input,
    font: Font,
    size: f32,
    pos: usize,
    end: usize,
    column: usize = 0,
    x: f32 = 0,
    control: [2]u8 = undefined,

    /// Returns what is shown for the next character.
    fn next(w: *Walker) Error!?[]const u8 {
        if (w.pos >= w.end) return null;
        const first = w.i.buffer.items[w.pos];
        const start = w.pos;
        w.pos = w.i.next(start);
        const shown: []const u8 = if (w.i.kind == .secret)
            "*"
        else if (first == '\t' and w.i.isMultiline())
            "        "[w.column % 8 ..]
        else if (first < ' ' or first == 127) control: {
            w.control = .{ '^', first ^ 0x40 };
            break :control &w.control;
        } else w.i.buffer.items[start..w.pos];
        w.column += if (first >= 128) 1 else shown.len;
        if (first >= ' ' and first != 127 and w.i.kind != .secret) {
            // Letters depend on their neighbors.
            var at = start;
            w.x += try app.fonts.widthAt(w.font, w.size, w.i.buffer.items, &at);
        } else w.x += try app.fonts.width(w.font, w.size, shown);
        return shown;
    }
};

fn walk(i: *const Input, start: usize, end: usize) Walker {
    const s = i.widget.style;
    return .{ .i = i, .font = s.get(.text_font), .size = s.get(.text_size), .pos = start, .end = end };
}

/// How far to the right of the left end of its line this is.
fn xOf(i: *const Input, line: Line, spot: Spot) Error!f32 {
    if (try i.rowOf(line)) |row| {
        defer row.deinit(app.gpa);
        return row.xOf(spot);
    }
    var w = i.walk(line.start, spot.at);
    while (try w.next()) |_| {}
    return w.x;
}

fn widthOf(i: *const Input, line: Line) Error!f32 {
    var w = i.walk(line.start, line.end);
    while (try w.next()) |_| {}
    return w.x;
}

/// What is between two line breaks in the text.
fn paragraphAt(i: *const Input, at: usize) [2]usize {
    const t = i.buffer.items;
    if (!i.isMultiline()) return .{ 0, t.len };
    return .{
        if (std.mem.lastIndexOfScalar(u8, t[0..at], '\n')) |n| n + 1 else 0,
        std.mem.indexOfScalarPos(u8, t, at, '\n') orelse t.len,
    };
}

/// Where the characters of a line are. Null if they are in the order of the text, one after the
/// other.
fn rowOf(i: *const Input, line: Line) Error!?shape.Row {
    if (i.kind == .secret) return null;
    const start, const end = i.paragraphAt(line.start);
    const t = i.buffer.items[start..end];
    if (!shape.isNeeded(t)) return null;
    const p: bidi.Paragraph = try .init(app.gpa, t, .automatic);
    defer p.deinit(app.gpa);
    var cells: std.ArrayList(shape.Cell) = .empty;
    errdefer cells.deinit(app.gpa);
    var w = i.walk(line.start, line.end);
    while (true) {
        const at = w.pos;
        const x = w.x;
        if (try w.next() == null) break;
        try cells.append(app.gpa, .{ .at = at, .end = w.pos, .w = w.x - x, .is_space = i.buffer.items[at] == ' ' });
    }
    var row: shape.Row = try .init(app.gpa, p, try cells.toOwnedSlice(app.gpa), line.start, start);
    row.alignIn(@floatFromInt(@max(0, i.textArea().w - 8)));
    return row;
}

/// The end does not include the newline or space that the line is broken at. Between Chinese
/// and Japanese characters there is none, and the next line starts at the end of this one.
const Line = struct {
    start: usize,
    end: usize,
    /// Null for the last one.
    next: ?usize = null,
    number: usize = 0,
};

fn lineFrom(i: *const Input, start: usize, number: usize) Error!Line {
    const t = i.buffer.items;
    var line: Line = .{ .start = start, .end = t.len, .number = number };
    if (!i.isMultiline()) return line;
    if (i.kind == .multiline) {
        if (std.mem.indexOfScalarPos(u8, t, start, '\n')) |at| {
            line.end = at;
            line.next = at + 1;
        }
        return line;
    }
    const width: f32 = @floatFromInt(i.textArea().w - 8);
    var w = i.walk(start, t.len);
    var space: ?[2]usize = null;
    while (w.pos < t.len) {
        const at = w.pos;
        if (t[at] == '\n') {
            line.end = at;
            line.next = at + 1;
            break;
        }
        _ = try w.next();
        if (t[at] == ' ') {
            space = .{ at, at + 1 };
            continue;
        }
        if (at > start and line_break.allowed(t, at)) space = .{ at, at };
        if (w.x > width) if (space) |s| {
            line.end = s[0];
            line.next = s[1];
            break;
        };
    }
    return line;
}

fn after(i: *const Input, line: Line) Error!?Line {
    return try i.lineFrom(line.next orelse return null, line.number + 1);
}

fn cursorSpot(i: *const Input) Spot {
    return .{ .at = i.cursor, .ends = i.at_line_end };
}

fn cursorLine(i: *const Input) Error!Line {
    return i.lineOf(i.cursorSpot());
}

fn lineOf(i: *const Input, spot: Spot) Error!Line {
    var line = try i.lineFrom(0, 0);
    while (line.next) |n| {
        if (spot.at < n or (spot.ends and spot.at == line.end)) break;
        line = try i.lineFrom(n, line.number + 1);
    }
    return line;
}

/// The nearest place between two characters.
fn nearest(i: *const Input, line: Line, x: f32) Error!Spot {
    if (try i.rowOf(line)) |row| {
        defer row.deinit(app.gpa);
        return row.nearest(x);
    }
    var w = i.walk(line.start, line.end);
    while (true) {
        const at = w.pos;
        const left = w.x;
        if (try w.next() == null) return .{ .at = at, .ends = true };
        if (x < (left + w.x) / 2) return .{ .at = at };
    }
}

// Appearance

/// If the label is inside, the text begins after it.
fn labelWidth(i: *const Input) i32 {
    const w = &i.widget;
    if (w.label.len == 0 or w.flags.labelOutside()) return 0;
    const font = w.style.get(.label_font);
    const size = w.style.get(.label_size);
    const width = (app.fonts.width(font, size, w.label) catch 0) + (app.fonts.width(font, size, ":") catch 0);
    return @intFromFloat(width + 2.5);
}

fn textArea(i: *const Input) Rectangle {
    const w = &i.widget;
    var r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    r.setLeft(@min(r.right(), r.x + i.labelWidth()));
    return r;
}

fn lineHeight(i: *const Input) i32 {
    const s = i.widget.style;
    return @max(1, @as(i32, @intFromFloat(s.get(.text_size) + s.get(.leading) + 0.5)));
}

fn measure(w: *const Widget) Error!Widget.Size {
    const i: *const Input = @alignCast(@fieldParentPtr("widget", w));
    const digit = try app.fonts.width(w.style.get(.text_font), w.style.get(.text_size), "0");
    return w.withPadding(.{
        .w = i.labelWidth() + @as(i32, @intFromFloat(@ceil(digit * @as(f32, @floatFromInt(i.columns))))),
        .h = i.lineHeight() * i.rows,
    }, w.style.get(.box));
}

fn margin(r: Rectangle) i32 {
    return std.math.clamp(r.w - 9, 1, 3);
}

fn baseline(c: *Canvas, height: i32) Error!f32 {
    const m = try c.fonts.metrics(c.font, c.size);
    return @floor((@as(f32, @floatFromInt(height)) + m.ascent - m.descent + 1) / 2);
}

/// What is being composed with an input method, within the text that is shown.
const Composed = struct {
    all: [2]usize,
    chosen: [2]usize,

    fn thickness(p: Composed, at: usize) i32 {
        return if (at < p.all[0] or p.all[1] <= at) 0 else if (p.chosen[0] <= at and at < p.chosen[1]) 2 else 1;
    }
    /// See shape.Row.part.
    pub fn same(p: Composed, a: usize, b: usize) bool {
        return p.thickness(a) == p.thickness(b);
    }
};

fn draw(w: *Widget, c: *Canvas) Error!void {
    const i = from(w);
    const p = app.composedIn(w) orelse return i.drawShown(c, null);
    // Only while this draws, it takes the place of what is selected.
    const start = @min(i.cursor, i.mark);
    const end = @max(i.cursor, i.mark);
    const real = .{ i.buffer, i.cursor, i.mark, i.at_line_end, i.drop_at };
    i.buffer = .fromOwnedSlice(try std.mem.concat(app.gpa, u8, &.{ real[0].items[0..start], p.text, real[0].items[end..] }));
    defer {
        i.buffer.deinit(app.gpa);
        i.buffer, i.cursor, i.mark, i.at_line_end, i.drop_at = real;
    }
    i.cursor = start + p.caret;
    i.mark = i.cursor;
    if (0 < p.caret) i.at_line_end = true;
    i.drop_at = null;
    try i.drawShown(c, .{
        .all = .{ start, start + p.text.len },
        .chosen = .{ start + p.chosen[0], start + p.chosen[1] },
    });
}

fn drawShown(i: *Input, c: *Canvas, composed: ?Composed) Error!void {
    const w = &i.widget;
    const flags = w.flags.without(.{ .highlight = true });
    const r = i.textArea();
    if (w.damage.all or w.damage.expose) {
        const saved = w.flags;
        w.flags = flags;
        defer w.flags = saved;
        try w.drawBox(c);
        if (i.labelWidth() > 0) {
            const all = w.style.get(.box).inset(flags, .sized(w.rect.w, w.rect.h));
            c.setStyle(w.style, flags.with(.{ .output = true }));
            const y: f32 = @floatFromInt(all.y);
            const x: f32 = @floatFromInt(all.x + 2);
            const line = y + try baseline(c, all.h);
            try c.drawTextLine(w.label, x, line);
            try c.drawText(":", x + try c.textWidth(w.label), line);
        }
    }

    c.setStyle(w.style, flags);
    try c.pushClip(r);
    defer c.popClip();
    const text_color = c.color;
    c.color = c.background;
    c.fillRect(r);

    const height = i.lineHeight();
    const focused = w.isFocused();
    const cursor_line = try i.cursorLine();
    const cursor_x = try i.xOf(cursor_line, i.cursorSpot());
    try i.scrollTo(r, cursor_line, @intFromFloat(cursor_x + 0.5));

    const ascent = try baseline(c, height);
    const left = r.x + margin(r) - i.scroll_x;
    const x0: f32 = @floatFromInt(left);
    const shows_selection = focused or w.isPushed();
    const from_index = if (shows_selection) @min(i.cursor, i.mark) else 0;
    const to_index = if (shows_selection) @max(i.cursor, i.mark) else 0;
    const selection = w.style.get(.selection_color);
    const selected_text = w.style.get(.selection_text_color).contrast(selection);

    if (focused) {
        const spot: Spot = if (composed) |p| .{ .at = if (p.chosen[0] < p.chosen[1]) p.chosen[0] else p.all[0] } else i.cursorSpot();
        const spot_line = if (composed != null) try i.lineOf(spot) else cursor_line;
        const x: i32 = @intFromFloat(try i.xOf(spot_line, spot) + 0.5);
        app.setTextSpot(w, .init(left + x - 1, r.y - i.scroll_y + @as(i32, @intCast(spot_line.number)) * height, 2, height));
    }
    const caret: ?usize = i.drop_at orelse if (focused and i.cursor == i.mark) i.cursor else null;
    const caret_line = if (i.drop_at) |at| try i.lineOf(.{ .at = at }) else cursor_line;
    var line: ?Line = try i.lineFrom(0, 0);
    while (line) |l| : (line = try i.after(l)) {
        const y = r.y - i.scroll_y + @as(i32, @intCast(l.number)) * height;
        if (y >= r.bottom()) break;
        if (y + height <= r.y) continue;
        if (try i.rowOf(l)) |row| {
            defer row.deinit(app.gpa);
            const colors: RowColors = .{ .text = text_color, .selection = selection, .selected_text = selected_text };
            const selects_end = from_index < to_index and to_index > l.end and from_index < l.next orelse to_index;
            try i.drawRow(c, row, .{ from_index, to_index }, colors, x0, y, ascent);
            c.color = text_color;
            if (composed) |p| {
                var k: usize = 0;
                while (k < row.cells.len) {
                    const part = row.part(&k, p);
                    underline(c, x0 + part.x, x0 + part.x + part.w, y, ascent, p.thickness(part.at));
                }
            }
            if (selects_end) {
                const x: i32 = @intFromFloat(x0 + row.width);
                c.color = selection;
                c.fillRect(.init(x, y, r.right() - x, height));
            }
            if (caret) |at| if (l.number == caret_line.number) {
                const spot: Spot = .{ .at = at, .ends = i.drop_at == null and i.at_line_end };
                c.color = text_color;
                c.fillRect(.init(left + @as(i32, @intFromFloat(row.xOf(spot) + 0.5)) - 1, y, 2, height));
            };
            continue;
        }
        if (from_index < to_index and to_index > l.start and from_index < l.next orelse to_index) {
            const a = try i.xOf(l, .{ .at = @max(from_index, l.start) });
            const start: i32 = @intFromFloat(x0 + a);
            // Goes on to the edge if the line break is selected, too.
            const end: i32 = if (to_index > l.end) r.right() else @intFromFloat(x0 + try i.xOf(l, .{ .at = to_index }) + 0.5);
            c.color = selection;
            c.fillRect(.init(start, y, end - start, height));
        }
        const t = i.buffer.items;
        const base = @as(f32, @floatFromInt(y)) + ascent;
        var it = i.walk(l.start, l.end);
        // Characters with the same color are drawn together.
        var run: struct { at: usize, x: f32 } = .{ .at = l.start, .x = x0 };
        while (true) {
            const at = it.pos;
            const x = x0 + it.x;
            const is_past = x > @as(f32, @floatFromInt(r.right()));
            const shown = if (is_past) null else try it.next();
            const stands_for_itself = shown != null and i.kind != .secret and t[at] >= ' ' and t[at] != 127;
            if (stands_for_itself and at != from_index and at != to_index) continue;
            c.color = if (run.at >= from_index and run.at < to_index) selected_text else text_color;
            if (at > run.at) try c.drawPart(t, run.at, at, run.x, base, false);
            const letter = shown orelse break;
            run = .{ .at = at, .x = x };
            if (stands_for_itself) continue;
            c.color = if (at >= from_index and at < to_index) selected_text else text_color;
            try c.drawText(letter, x, base);
            run = .{ .at = it.pos, .x = x0 + it.x };
        }
        if (composed) |p| {
            c.color = text_color;
            for ([_][2]usize{ p.all, p.chosen }, 1..) |part, thickness| {
                const a = std.math.clamp(part[0], l.start, l.end);
                const b = std.math.clamp(part[1], l.start, l.end);
                if (a < b) underline(c, x0 + try i.xOf(l, .{ .at = a }), x0 + try i.xOf(l, .{ .at = b }), y, ascent, @intCast(thickness));
            }
        }
        if (caret) |at| if (l.number == caret_line.number) {
            c.color = text_color;
            c.fillRect(.init(left + @as(i32, @intFromFloat(try i.xOf(l, .{ .at = at }) + 0.5)) - 1, y, 2, height));
        };
    }
}

fn underline(c: *Canvas, x0: f32, x1: f32, y: i32, ascent: f32, thickness: i32) void {
    const left: i32 = @intFromFloat(x0);
    c.fillRect(.init(left, y + @as(i32, @intFromFloat(ascent)) + 1, @as(i32, @intFromFloat(x1)) - left, thickness));
}

const RowColors = struct { text: Color, selection: Color, selected_text: Color };

/// A line with Hebrew or Arabic in it. What is selected can be in several places.
fn drawRow(i: *Input, c: *Canvas, row: shape.Row, selection: [2]usize, colors: RowColors, x0: f32, y: i32, ascent: f32) Error!void {
    const Parts = struct {
        bytes: []const u8,
        selection: [2]usize,

        fn isSelected(p: @This(), at: usize) bool {
            return at >= p.selection[0] and at < p.selection[1];
        }
        pub fn same(p: @This(), a: usize, b: usize) bool {
            for ([_]usize{ a, b }) |at| if (p.bytes[at] < ' ' or p.bytes[at] == 127) return false;
            return p.isSelected(a) == p.isSelected(b);
        }
    };
    const t = i.buffer.items;
    const parts: Parts = .{ .bytes = t, .selection = selection };
    const base = @as(f32, @floatFromInt(y)) + ascent;
    // All that is behind the text first, as letters can reach into the next part.
    for ([_]bool{ true, false }) |behind| {
        var k: usize = 0;
        while (k < row.cells.len) {
            const p = row.part(&k, parts);
            const selected_now = parts.isSelected(p.at);
            if (behind) {
                if (!selected_now) continue;
                const start: i32 = @intFromFloat(x0 + p.x);
                c.color = colors.selection;
                c.fillRect(.init(start, y, @as(i32, @intFromFloat(x0 + p.x + p.w + 0.5)) - start, i.lineHeight()));
                continue;
            }
            c.color = if (selected_now) colors.selected_text else colors.text;
            if (t[p.at] == '\t' and i.isMultiline()) continue;
            if (t[p.at] < ' ' or t[p.at] == 127) {
                try c.drawText(&.{ '^', t[p.at] ^ 0x40 }, x0 + p.x, base);
            } else try c.drawPart(t, p.at, p.end, x0 + p.x, base, p.rtl);
        }
    }
}

/// Makes sure that the cursor can be seen.
fn scrollTo(i: *Input, r: Rectangle, line: Line, x: i32) Error!void {
    if (x > i.scroll_x + r.w - 20) {
        const end: i32 = @intFromFloat(try i.widthOf(line));
        i.scroll_x = @min(x + 20 - r.w, end + 8 - r.w);
    } else if (x < i.scroll_x + 20) i.scroll_x = x - 20;
    i.scroll_x = @max(0, i.scroll_x);

    const height = i.lineHeight();
    if (i.isMultiline()) {
        const y = @as(i32, @intCast(line.number)) * height;
        i.scroll_y = @max(-1, @max(@min(i.scroll_y, y), y - r.h + height));
    } else {
        i.scroll_y = -((r.h - height) >> 1);
    }
}

// Events

fn mousePosition(i: *const Input) Error!Spot {
    const r = i.textArea();
    var line = try i.lineFrom(0, 0);
    if (i.isMultiline()) {
        const y = app.current.y - r.y + i.scroll_y;
        if (y < 0) return .{ .at = 0 };
        const wanted: usize = @intCast(@divFloor(y, i.lineHeight()));
        while (line.number < wanted) line = try i.after(line) orelse break;
    }
    return i.nearest(line, @floatFromInt(app.current.x - r.x - margin(r) + i.scroll_x));
}

fn handle(w: *Widget, e: Event) bool {
    return from(w).handleEvent(e) catch |err| {
        app.fail(err);
        return true;
    };
}

fn handleEvent(i: *Input, e: Event) app.Error!bool {
    switch (e) {
        .enter, .move, .leave => return true,
        .focus => {
            // Got here with the tab key.
            if (app.current.key != .none) i.select(i.buffer.items.len, 0) else i.update();
            return true;
        },
        .unfocus => {
            i.update();
            return true;
        },
        .key => return i.handleKey(),
        .composing => {
            if (i.read_only) return false;
            i.update();
            return true;
        },
        .shortcut => {
            const w = &i.widget;
            if (!w.reallyVisible() or !w.testShortcut() or !w.takeFocus()) return false;
            i.select(i.buffer.items.len, 0);
            return true;
        },
        .mouse_wheel => {
            // Scrolling past it should not change it.
            if (!i.changes_digits or i.read_only or !i.widget.isFocused() or app.current.dy == 0) return false;
            const all = i.turned - app.current.dy;
            i.turned = all - @trunc(all);
            try i.changeDigit(@intFromFloat(std.math.clamp(@trunc(all), -10, 10)));
            return true;
        },
        .push, .drag => {
            if (e == .push) {
                i.drag_from = if (i.canDrag()) try i.selectedAtMouse() else null;
                if (i.drag_from != null) return true;
            } else if (i.drag_from != null) {
                if (app.current.is_click) return true;
                i.drag_from = null;
                try app.startDrag(&i.widget, i.selected());
                return true;
            }
            const m = app.current.modifiers;
            if (e == .push) i.digit_x = if (i.changes_digits and !i.read_only and (m.alt or m.meta)) app.current.x else null;
            if (i.digit_x) |x| {
                if (e == .push) {
                    const at = (try i.mousePosition()).at;
                    i.select(at, at);
                    return true;
                }
                // Five pixels for each step.
                const by = @divTrunc(app.current.x - x, 5);
                i.digit_x = x + by * 5;
                try i.changeDigit(std.math.clamp(by, -1000, 1000));
                return true;
            }
            try i.handleMouse(e);
            return true;
        },
        .release => {
            if (i.drag_from) |at| {
                i.drag_from = null;
                i.select(at, at);
                return true;
            }
            if (app.current.button == .middle) {
                app.current.is_click = false;
                i.paste(.primary);
            } else try i.copy(.primary);
            return true;
        },
        .paste => {
            try i.insert(i.withoutEnd(app.current.text));
            return true;
        },
        .dnd_drag => {
            if (i.read_only) return false;
            i.setDrop((try i.mousePosition()).at);
            return true;
        },
        .dnd_leave => {
            i.setDrop(null);
            return true;
        },
        .dnd_drop => {
            i.setDrop(null);
            if (i.read_only) return false;
            try i.drop((try i.mousePosition()).at);
            return true;
        },
        else => return false,
    }
}

fn canDrag(i: *const Input) bool {
    const m = app.current.modifiers;
    return app.current.button == .left and app.current.clicks == 0 and i.kind != .secret and
        i.widget.isFocused() and !m.shift and !m.ctrl and !m.alt and !m.meta;
}

/// Null if what is there is not selected.
fn selectedAtMouse(i: *const Input) Error!?usize {
    const at = (try i.mousePosition()).at;
    return if (at >= @min(i.cursor, i.mark) and at < @max(i.cursor, i.mark)) at else null;
}

fn setDrop(i: *Input, at: ?usize) void {
    if (at == i.drop_at) return;
    i.drop_at = at;
    i.update();
}

/// This may call back, so do nothing after it.
fn drop(i: *Input, at: usize) Error!void {
    const w = &i.widget;
    const text_dropped = app.current.text;
    const start = @min(i.cursor, i.mark);
    const end = @max(i.cursor, i.mark);
    const moves = app.current.dragged_from == w and !app.current.modifiers.ctrl and
        std.mem.eql(u8, i.selected(), text_dropped);
    if (!moves) {
        _ = w.takeFocus();
        // That may have called back, and then anything can have happened.
        if (!w.isFocused()) return;
        const new = i.withoutEnd(text_dropped);
        return i.replace(at, at, new);
    }
    if (at >= start and at <= end) return;
    // One change, so that it is undone at once.
    const between = if (at < start) i.buffer.items[at..start] else i.buffer.items[end..at];
    const parts: [2][]const u8 = if (at < start) .{ text_dropped, between } else .{ between, text_dropped };
    const new = try std.mem.concat(app.gpa, u8, &parts);
    defer app.gpa.free(new);
    if (!i.accepts.allows(new)) return;
    _ = try i.exchange(@min(at, start), @max(at, end), new);
    i.changed(if (at < start) at + text_dropped.len else at);
}

/// Line breaks at the end are left out if there can be only one line.
fn withoutEnd(i: *const Input, new: []const u8) []const u8 {
    return if (i.isMultiline()) new else std.mem.trimEnd(u8, new, &(std.ascii.whitespace ++ "\x00".*));
}

fn handleMouse(i: *Input, e: Event) Error!void {
    const spot = try i.mousePosition();
    const at = spot.at;
    var ends = spot.ends;
    var cursor = at;
    var mark = at;
    var mark_ends = ends;
    if (e == .drag or app.current.modifiers.shift) {
        mark = i.mark;
        mark_ends = i.mark > i.cursor;
    }
    if (app.current.clicks > 0) {
        // Whole words, or lines at the third click.
        const lines = app.current.clicks > 1;
        const backwards = cursor < mark;
        const cursor_line = try i.lineOf(spot);
        const mark_line = try i.lineOf(.{ .at = mark, .ends = mark_ends });
        const low = if (!lines) i.wordStart(@min(cursor, mark)) else if (backwards) cursor_line.start else mark_line.start;
        const high = if (!lines) i.wordEnd(@max(cursor, mark)) else if (backwards) mark_line.end else cursor_line.end;
        ends = lines and !backwards;
        cursor = if (backwards) low else high;
        mark = if (backwards) high else low;
        // Clicking on after that starts over.
        if (e == .push and i.cursor != i.mark and low >= @min(i.cursor, i.mark) and high <= @max(i.cursor, i.mark)) {
            app.current.clicks = 0;
            cursor = at;
            mark = at;
            ends = spot.ends;
        }
    }
    i.select(cursor, mark);
    i.at_line_end = ends;
}

fn move(i: *Input, to: usize) void {
    i.select(to, if (app.current.modifiers.shift) i.mark else to);
}

fn moveToEnd(i: *Input) Error!void {
    i.move((try i.cursorLine()).end);
    i.at_line_end = true;
}

/// Up and down.
fn moveToLine(i: *Input, line: Line) Error!void {
    const x = i.wanted_x orelse try i.xOf(try i.cursorLine(), i.cursorSpot());
    const spot = try i.nearest(line, x);
    i.move(spot.at);
    i.at_line_end = spot.ends;
    i.wanted_x = x;
}

fn moveLines(i: *Input, count: i32) Error!void {
    const extend = app.current.modifiers.shift;
    const down = count > 0;
    const edge = if (extend) i.cursor else if (down) @max(i.cursor, i.mark) else @min(i.cursor, i.mark);
    const line = try i.lineOf(.{ .at = edge, .ends = edge == i.cursor and i.at_line_end });
    const wanted = @as(i64, @intCast(line.number)) + count;
    if (wanted < 0) return i.move(0);
    var target = if (down) line else try i.lineFrom(0, 0);
    while (target.number < wanted) target = try i.after(target) orelse return i.move(i.buffer.items.len);
    try i.moveToLine(target);
}

fn remove(i: *Input, to: usize) Error!void {
    if (i.cursor != i.mark) return i.insert("");
    if (to != i.cursor) try i.replace(i.cursor, to, "");
}

fn handleKey(i: *Input) app.Error!bool {
    const m = app.current.modifiers;
    const typed = app.current.text;
    const plain = !m.meta and m.ctrl == m.alt;
    // Control and alt together are how some keyboards type characters.
    if (plain and typed.len > 0 and typed[0] >= ' ' and typed[0] != 127) {
        if (i.read_only) return false;
        try i.insert(typed);
        return true;
    }
    const command = if (@import("builtin").os.tag.isDarwin()) m.meta else m.ctrl;
    const len = i.buffer.items.len;
    const low = @min(i.cursor, i.mark);
    const high = @max(i.cursor, i.mark);

    if (app.current.key.character()) |c| {
        if (plain or c >= 128) return false;
        // Menus get most of them first. With alt they act like the arrow and
        // other keys do with control.
        const usual = command and std.mem.indexOfScalar(u8, "acvxz", @intCast(c)) != null;
        if (!usual and app.tryShortcut()) return true;
        switch (c) {
            'b' => try i.moveLeft(m.alt),
            'f' => try i.moveRight(m.alt),
            'p' => if (i.isMultiline()) try i.moveLines(-1) else return false,
            'n' => if (i.isMultiline()) try i.moveLines(1) else return false,
            'a' => {
                if (m.alt) {
                    i.move(0);
                    return true;
                }
                const start = (try i.cursorLine()).start;
                if (start == i.cursor and start == i.mark) i.select(0, len) else i.move(start);
            },
            'e' => if (m.alt) i.move(len) else try i.moveToEnd(),
            'd' => try i.remove(if (m.alt) i.wordEnd(i.next(i.cursor)) else i.next(i.cursor)),
            'h' => try i.remove(if (m.alt) i.wordStart(i.previous(i.cursor)) else i.previous(i.cursor)),
            'k' => {
                const end = (try i.cursorLine()).end;
                i.select(if (end == i.cursor) i.next(end) else end, i.cursor);
                try i.cut();
            },
            'o' => {
                if (!i.isMultiline()) return true;
                try i.insert("\n");
                i.select(i.cursor - 1, i.cursor - 1);
            },
            't' => {
                // Swaps the characters around the cursor.
                const line = try i.cursorLine();
                var middle = i.cursor;
                if (middle == line.end) middle = i.previous(middle);
                if (middle <= line.start) return true;
                const first = i.previous(middle);
                const last = i.next(middle);
                var swapped: [8]u8 = undefined;
                const n = last - middle;
                @memcpy(swapped[0..n], i.buffer.items[middle..last]);
                @memcpy(swapped[n..][0 .. middle - first], i.buffer.items[first..middle]);
                try i.replace(first, last, swapped[0 .. last - first]);
            },
            'u' => try i.replace(0, len, ""),
            'c' => try i.copy(.clipboard),
            'v' => i.paste(.clipboard),
            'w', 'x' => try i.cut(),
            'y' => if (i.undo_state.is_redo) try i.undo(),
            'z', '/' => if (m.shift == i.undo_state.is_redo) try i.undo(),
            else => return false,
        }
        return true;
    }

    switch (app.current.key) {
        .left => if (low != high and !m.shift and !m.ctrl and !try i.moveBeside(false, false)) i.move(low) else if (low == high or m.shift or m.ctrl) try i.moveLeft(m.ctrl),
        .right => if (low != high and !m.shift and !m.ctrl and !try i.moveBeside(true, false)) i.move(high) else if (low == high or m.shift or m.ctrl) try i.moveRight(m.ctrl),
        .up, .down => |key| {
            const by: i32 = if (key == .up) -1 else 1;
            if (i.changes_digits and !i.read_only) try i.changeDigit(-by) else if (i.isMultiline()) try i.moveLines(by) else return false;
        },
        .page_up, .page_down => |key| {
            if (!i.isMultiline()) return false;
            const page: i32 = @max(1, @divFloor(i.textArea().h, i.lineHeight()) - 1);
            try i.moveLines(if (key == .page_up) -page else page);
        },
        .home => i.move(if (m.ctrl) 0 else (try i.cursorLine()).start),
        .end => if (m.ctrl) i.move(len) else try i.moveToEnd(),
        .insert => if (m.ctrl) try i.copy(.clipboard) else if (m.shift) i.paste(.clipboard) else return false,
        .delete => if (m.shift) try i.cut() else try i.remove(if (m.ctrl) i.wordEnd(i.next(i.cursor)) else i.next(i.cursor)),
        .backspace => try i.remove(if (m.ctrl) i.wordStart(i.previous(i.cursor)) else i.previous(i.cursor)),
        .enter, .keypad_enter => {
            if (command or m.shift) return false;
            const w = &i.widget;
            if (w.when.enter_key) {
                i.select(len, 0);
                if (app.cancelPendingCallback(w) or w.when.not_changed) w.doCallback();
            } else if (i.isMultiline()) {
                try i.insert("\n");
            } else return false;
        },
        .escape => {
            const u = i.undo_state;
            if (u.is_redo or u.at == null or (u.inserted == 0 and u.removed.items.len == 0)) return false;
            try i.undo();
        },
        .left_shift, .right_shift, .left_ctrl, .right_ctrl => {},
        else => return false,
    }
    return true;
}

fn moveLeft(i: *Input, word: bool) Error!void {
    if (try i.moveBeside(false, word)) return;
    const p = i.previous(i.cursor);
    i.move(if (word) i.wordStart(p) else p);
}
fn moveRight(i: *Input, word: bool) Error!void {
    if (try i.moveBeside(true, word)) return;
    const p = i.next(i.cursor);
    i.move(if (word) i.wordEnd(p) else p);
}

/// To what is there on the screen. False if the line is in the order of the text.
fn moveBeside(i: *Input, right: bool, word: bool) Error!bool {
    const line = try i.cursorLine();
    const row = try i.rowOf(line) orelse return false;
    defer row.deinit(app.gpa);
    const forward = right != (row.level & 1 != 0);
    if (word) {
        i.move(if (forward) i.wordEnd(i.next(i.cursor)) else i.wordStart(i.previous(i.cursor)));
    } else if (i.cursor != i.mark and !app.current.modifiers.shift) {
        i.move(if (forward) @max(i.cursor, i.mark) else @min(i.cursor, i.mark));
    } else if (row.beside(i.cursorSpot(), right)) |spot| {
        i.move(spot.at);
        i.at_line_end = spot.ends;
    } else if (forward) {
        i.move(line.next orelse line.end);
        i.at_line_end = line.next == null;
    } else if (line.start == 0) {
        i.move(0);
    } else {
        const before = i.buffer.items[line.start - 1];
        i.move(if (before == ' ' or before == '\n') line.start - 1 else line.start);
        i.at_line_end = true;
    }
    return true;
}
