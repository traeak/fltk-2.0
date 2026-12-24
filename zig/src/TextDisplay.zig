// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows a text of any length, and lets the user edit it if it was made with
//! createEditor(). The text is in a TextBuffer, which several of these can share.
//!
//! Only what can be seen is measured and drawn, except that wrapping has to know
//! how many rows each line takes.

const std = @import("std");
const bidi = @import("bidi.zig");
const line_break = @import("line_break.zig");
const shape = @import("shape.zig");
const Spot = shape.Spot;
const app = @import("app.zig");
const event = @import("event.zig");
const Event = event.Event;
const Canvas = @import("Canvas.zig");
const Codepoints = @import("fonts.zig").Codepoints;
const Color = @import("color.zig").Color;
const Font = @import("fonts.zig").Font;
const Group = @import("Group.zig");
const ScrollArea = @import("ScrollArea.zig");
const Scrollbar = @import("Scrollbar.zig");
const Style = @import("Style.zig");
const TextBuffer = @import("TextBuffer.zig");
const Widget = @import("Widget.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const TextDisplay = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default, .text_font = .courier };

/// How a part of the text looks. What is null is as in the rest.
pub const TextStyle = struct {
    color: ?Color = null,
    background: ?Color = null,
    font: ?Font = null,
    size: ?f32 = null,
    underline: bool = false,
};

/// Finds out how the text looks, such as for the syntax of a language.
pub const Highlighter = struct {
    context: ?*anyopaque = null,
    /// Gets one line and sets for each byte which of the styles it has: zero for
    /// none, or one more than the index. All are zero before.
    ///
    /// The state says what goes on from the line before, such as a long comment.
    /// It is zero for the first line. Returns the one for the next line. The
    /// result must depend on nothing else.
    function: *const fn (context: ?*anyopaque, state: u32, line: []const u8, styles: []u8) u32,
};

pub const Cursor = enum { bar, block };

const margin = 3;

/// Widths of common characters in one of the styles, as there may be a lot to
/// measure.
const Look = struct {
    font: Font,
    size: f32,
    ascii: [128]f32,
    widest: f32,
    /// If the width of a character depends on the next one.
    is_spaced: bool,

    fn init(font: Font, size: f32) Error!Look {
        var l: Look = .{ .font = font, .size = size, .ascii = undefined, .widest = 0, .is_spaced = @TypeOf(app.fonts).isSpaced(font) };
        for (&l.ascii, 0..) |*w, c| {
            w.* = try app.fonts.advance(font, size, @intCast(c));
            l.widest = @max(l.widest, w.*);
        }
        return l;
    }

    fn width(l: *const Look, shown: []const u8) Error!f32 {
        if (shown.len == 1 and shown[0] < 128) return l.ascii[shown[0]];
        return app.fonts.width(l.font, l.size, shown);
    }
};

group: Group,
area: ScrollArea,
buffer: *TextBuffer,
/// What the buffer is unless it was changed with setBuffer().
own_buffer: TextBuffer,
/// If the user can change the text.
editable: bool = false,
/// Typing replaces what is after the cursor. The insert key changes this.
overstrike: bool = false,
cursor_shape: Cursor = .bar,
/// How much text it should have room for, see Widget.measure.
columns: u16 = 60,
rows: u16 = 15,

/// Change these with setWrap().
wraps: bool = false,
wrap_columns: u16 = 0,
line_numbers: bool = false,

/// Byte offsets into the text. What is between them is selected.
cursor: usize = 0,
mark: usize = 0,
/// A row can be divided without a space. Then the cursor can be in the same place at the end of
/// a row, if this is set, and at the start of the next one. Where Hebrew or Arabic begins or
/// ends, it is beside the character before it if this is set.
at_row_end: bool = false,
/// The line with the cursor, together with what is being composed there with an input method.
composed_line: std.ArrayList(u8) = .empty,
/// What was composed when the rows were counted, and in which line.
counted_with: ?struct { line: usize, cursor: usize, text_id: u32 } = null,
/// Of the line that was prepared last.
paragraph: ?bidi.Paragraph = null,
/// This part is marked, such as what was found. See highlight().
highlighted: [2]usize = .{ 0, 0 },

/// Is asked about keys first. True if it has used the key.
key_hook: ?*const fn (*TextDisplay, ?*anyopaque) bool = null,
key_hook_data: ?*anyopaque = null,
/// For showing where the cursor is. Is called when the user has moved it, and
/// must not destroy the widget.
cursor_callback: ?Widget.Callback = null,

styles: []const TextStyle = &.{},
highlighter: ?Highlighter = null,
/// One for each of the styles, after the one for the rest.
looks: []Look = &.{},
/// Some of the styles make the text wider.
looks_differ: bool = false,
line_height: i32 = 1,
baseline: f32 = 0,

/// The states of the highlighter at the start of the lines.
states: std.ArrayList(u32) = .empty,
/// How many of them are right.
known: usize = 0,
/// These are right as well if the first one of them turns out to be.
maybe: [2]usize = .{ 0, 0 },

/// How many rows each line takes if it wraps. Zero if that is not known.
row_counts: std.ArrayList(u32) = .empty,
/// The first row of each line, and the number of all rows.
first_rows: std.ArrayList(u32) = .empty,
rows_changed: bool = true,
/// The width that the rows were counted for.
counted_for: f32 = 0,
/// The widest line that was seen.
widest: f32 = 0,

/// What to show after the next layout.
wanted: enum { nothing, top, cursor, end } = .nothing,
/// What was at the top before the text changed.
top: ?struct { line: usize, offset: i32 } = null,

/// Where the up and down keys try to stay.
wanted_x: ?f32 = null,
/// What was selected at the start of dragging.
drag_start: [2]usize = .{ 0, 0 },
drag_unit: enum { character, word, line } = .character,
/// The button went down here, on the selected text. If the mouse moves then that is
/// dragged, or else the cursor goes here.
drag_from: ?usize = null,
/// Where the text would go that is dragged over this.
drop_at: ?usize = null,
/// A timeout is set that scrolls while something is held at the edge.
drop_scrolls: bool = false,
changed: bool = false,
/// Is asked for at the end of handling an event, as the text may arrive at once.
paste_from: ?event.Clipboard = null,

style_scratch: std.ArrayList(u8) = .empty,

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .layout = layout, .destroy = destroy };
const editor_vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .layout = layout, .destroy = destroy, .prefers_focus = true };

/// The user can select and copy the text, but not change it.
pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*TextDisplay {
    const d = try app.gpa.create(TextDisplay);
    d.* = .{
        .group = .init(&vtable, rect, label),
        .area = undefined,
        .buffer = &d.own_buffer,
        .own_buffer = .init(app.gpa),
    };
    const w = &d.group.widget;
    d.group.resizable = .none;
    w.style = &default_style;
    w.cursor = .insert;
    w.flags = .{ .align_top = true, .tab_to_focus = true, .click_to_focus = true };
    errdefer w.destroy();
    try d.own_buffer.listen(.{ .context = d, .function = textChanged });
    try d.area.init(&d.group);
    for (d.group.children.items) |bar| bar.cursor = .arrow;
    try parent.add(w);
    return d;
}

/// Calls back like an Input does.
pub fn createEditor(parent: *Group, rect: Rectangle, label: []const u8) Error!*TextDisplay {
    const d = try create(parent, rect, label);
    d.editable = true;
    d.group.widget.vtable = &editor_vtable;
    return d;
}

fn from(w: *Widget) *TextDisplay {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const d = from(w);
    d.buffer.ignore(d);
    d.own_buffer.ignore(d);
    d.group.deinit();
    d.own_buffer.deinit();
    app.gpa.free(d.looks);
    d.states.deinit(app.gpa);
    d.row_counts.deinit(app.gpa);
    d.first_rows.deinit(app.gpa);
    d.style_scratch.deinit(app.gpa);
    d.composed_line.deinit(app.gpa);
    if (d.paragraph) |p| p.deinit(app.gpa);
    app.gpa.destroy(d);
}

// The text

/// Shows this one, or its own with null. The other must stay until this widget
/// is destroyed or shows something else.
pub fn setBuffer(d: *TextDisplay, new: ?*TextBuffer) Error!void {
    const b = new orelse &d.own_buffer;
    if (b == d.buffer) return;
    try b.listen(.{ .context = d, .function = textChanged });
    d.buffer.ignore(d);
    d.buffer = b;
    d.cursor = 0;
    d.mark = 0;
    d.at_row_end = false;
    d.highlighted = .{ 0, 0 };
    d.forgetLines();
    d.wanted = .top;
    d.top = null;
    d.refresh();
}

/// Valid until the next change.
pub fn text(d: *TextDisplay) []const u8 {
    return d.buffer.text();
}

/// Does not call back, and cannot be undone.
pub fn setText(d: *TextDisplay, new: []const u8) Error!void {
    try d.buffer.setText(new);
    d.widest = 0;
    d.wanted = .top;
    d.select(0, 0);
    d.wanted = .top;
    d.group.widget.flags.changed = false;
    _ = app.cancelPendingCallback(&d.group.widget);
}

/// Adds to the end, as for a log. If the end could be seen then it still can
/// be. Does not call back.
pub fn append(d: *TextDisplay, new: []const u8) Error!void {
    const at_end = d.area.y + d.area.view.h >= d.area.content.h;
    try d.buffer.insert(d.buffer.len(), new);
    if (at_end and d.wanted == .nothing) d.wanted = .end;
}

pub fn selected(d: *TextDisplay) []const u8 {
    return d.buffer.slice(@min(d.cursor, d.mark), @max(d.cursor, d.mark));
}

/// Moves the cursor, and shows it.
pub fn select(d: *TextDisplay, cursor: usize, mark: usize) void {
    d.wanted_x = null;
    d.cursor = @min(cursor, d.buffer.len());
    d.mark = @min(mark, d.buffer.len());
    d.at_row_end = false;
    d.buffer.endStep();
    d.wanted = .cursor;
    d.refresh();
}

/// Marks a part of the text, without selecting it. Equal places for nothing.
pub fn highlight(d: *TextDisplay, start: usize, end: usize) void {
    d.highlighted = .{ start, end };
    d.group.widget.redraw();
}

/// Selects the next one after the cursor, or before it. False if there is none.
pub fn findNext(d: *TextDisplay, needle: []const u8, options: TextBuffer.Search) bool {
    const at = d.buffer.find(needle, if (options.backwards) @min(d.cursor, d.mark) else @max(d.cursor, d.mark), options) orelse return false;
    d.select(at + needle.len, at);
    return true;
}

/// Replaces the part between two offsets and puts the cursor after it, as if
/// the user had done it. The new text must not be part of the buffer.
pub fn replace(d: *TextDisplay, a: usize, b: usize, new: []const u8) Error!void {
    try d.edit(a, b, new);
    d.tellChanged();
}

/// Replaces what is selected.
pub fn insert(d: *TextDisplay, new: []const u8) Error!void {
    try d.replace(d.cursor, d.mark, new);
}

/// Without calling back yet.
fn edit(d: *TextDisplay, a: usize, b: usize, new: []const u8) Error!void {
    const start = @min(a, b, d.buffer.len());
    const end = @min(@max(a, b), d.buffer.len());
    if (start == end and new.len == 0) return;
    try d.buffer.replace(start, end, new);
    d.edited(start + new.len);
}

fn edited(d: *TextDisplay, at: usize) void {
    d.wanted_x = null;
    d.cursor = at;
    d.mark = at;
    d.at_row_end = false;
    // Beside what was typed, also where the direction changes. Not after the space that a row
    // is divided at.
    const line = d.buffer.lineAt(at);
    if (at > d.buffer.lineStart(line) and shape.isNeeded(d.buffer.lineText(line))) {
        const last = d.buffer.byte(at - 1);
        d.at_row_end = last != ' ' and last != '\t';
    }
    d.wanted = .cursor;
    d.changed = true;
    d.refresh();
}

/// This may call back, so do nothing after it.
fn tellChanged(d: *TextDisplay) void {
    if (!d.changed) return;
    d.changed = false;
    const w = &d.group.widget;
    w.flags.changed = true;
    if (w.when.changed) return w.doCallback();
    if (w.when.release or w.when.enter_key) app.setPendingCallback(w);
}

pub fn copy(d: *TextDisplay, to: event.Clipboard) app.Error!void {
    if (d.cursor != d.mark) try app.copy(d.selected(), to);
}

fn undo(d: *TextDisplay, again: bool) Error!void {
    const at = try if (again) d.buffer.redo() else d.buffer.undo();
    if (at) |v| d.edited(v);
}

/// The buffer calls this for all changes, also those of others.
fn textChanged(context: *anyopaque, c: TextBuffer.Change) void {
    const d: *TextDisplay = @ptrCast(@alignCast(context));
    d.cursor = c.moved(d.cursor);
    d.mark = c.moved(d.mark);
    d.at_row_end = false;
    d.highlighted = .{ c.moved(d.highlighted[0]), c.moved(d.highlighted[1]) };
    d.keepTop();
    if (d.top) |*t| {
        if (t.line > c.line + c.lines_removed) {
            t.line = t.line - c.lines_removed + c.lines_inserted;
        } else if (t.line > c.line) t.* = .{ .line = c.line, .offset = 0 };
    }
    d.moveStates(c);
    if (d.counted_with) |*k| {
        if (c.line + c.lines_removed < k.line) k.line = k.line - c.lines_removed + c.lines_inserted else k.line = @min(k.line, c.line);
    }
    if (d.wraps) {
        const all = &d.row_counts;
        const ok = all.items.len > c.line + c.lines_removed and !d.looks_differ;
        if (ok) {
            all.items[c.line] = 0;
            if (all.addManyAt(app.gpa, c.line + 1, c.lines_inserted)) |new| {
                @memset(new, 0);
                all.replaceRangeAssumeCapacity(c.line + 1 + c.lines_inserted, c.lines_removed, &.{});
            } else |_| all.clearRetainingCapacity();
        } else all.clearRetainingCapacity();
        d.rows_changed = true;
    }
    d.refresh();
}

fn refresh(d: *TextDisplay) void {
    d.group.widget.relayout();
    d.group.widget.redraw();
}

fn forgetLines(d: *TextDisplay) void {
    d.known = 0;
    d.maybe = .{ 0, 0 };
    d.row_counts.clearRetainingCapacity();
    d.rows_changed = true;
    d.widest = 0;
}

// Appearance

/// The styles must stay valid. Call this again when they change, or when the
/// highlighter would give other results.
pub fn setHighlighter(d: *TextDisplay, new: ?Highlighter, styles: []const TextStyle) void {
    d.highlighter = new;
    d.styles = styles[0..@min(styles.len, 255)];
    app.gpa.free(d.looks);
    d.looks = &.{};
    d.keepTop();
    d.forgetLines();
    d.refresh();
}

/// Breaks long lines between words. They get as wide as the widget, or have
/// this many columns if that is not zero.
pub fn setWrap(d: *TextDisplay, on: bool, columns: u16) void {
    d.keepTop();
    d.wraps = on;
    d.wrap_columns = columns;
    d.area.horizontal = if (on and columns == 0) .never else .automatic;
    // Whether there is one would depend on the width, and that on the bar.
    d.area.vertical = if (on) .always else .automatic;
    d.forgetLines();
    d.refresh();
}

pub fn showLineNumbers(d: *TextDisplay, on: bool) void {
    d.line_numbers = on;
    d.refresh();
}

fn digitWidth(w: *const Widget) Error!f32 {
    return app.fonts.advance(w.style.get(.text_font), w.style.get(.text_size), '0');
}

fn gutterWidth(d: *const TextDisplay, lines: usize) Error!i32 {
    if (!d.line_numbers) return 0;
    var digits: f32 = 3;
    var n = lines;
    while (n >= 1000) : (n /= 10) digits += 1;
    return @as(i32, @intFromFloat(@ceil(digits * try digitWidth(&d.group.widget)))) + 8;
}

fn rowHeight(d: *const TextDisplay) i32 {
    const s = d.group.widget.style;
    var size = s.get(.text_size);
    for (d.styles) |v| size = @max(size, v.size orelse 0);
    return @max(1, @as(i32, @intFromFloat(size + s.get(.leading) + 0.5)));
}

/// Does not depend on the text, or the window would grow with it.
fn measure(w: *const Widget) Error!Widget.Size {
    const d = from(@constCast(w));
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    const text_width: i32 = @intFromFloat(@ceil(try digitWidth(w) * @as(f32, @floatFromInt(d.columns))));
    return .{
        .w = text_width + 2 * margin + try d.gutterWidth(1) + Scrollbar.thickness + 1000 - inside.w,
        .h = d.rowHeight() * d.rows + 1000 - inside.h,
    };
}

/// Does nothing if the style is still the same.
fn updateLooks(d: *TextDisplay) Error!void {
    const s = d.group.widget.style;
    const font = s.get(.text_font);
    const size = s.get(.text_size);
    d.line_height = d.rowHeight();
    if (d.looks.len > 0 and d.looks[0].font == font and d.looks[0].size == size) return;
    d.keepTop();
    const new = try app.gpa.alloc(Look, d.styles.len + 1);
    errdefer app.gpa.free(new);
    new[0] = try .init(font, size);
    var m = try app.fonts.metrics(font, size);
    d.looks_differ = false;
    for (d.styles, new[1..]) |v, *look| {
        look.* = try .init(v.font orelse font, v.size orelse size);
        if (!std.mem.eql(f32, look.ascii[32..127], new[0].ascii[32..127])) d.looks_differ = true;
        const other = try app.fonts.metrics(look.font, look.size);
        m.ascent = @max(m.ascent, other.ascent);
        m.descent = @max(m.descent, other.descent);
    }
    app.gpa.free(d.looks);
    d.looks = new;
    d.baseline = @floor((@as(f32, @floatFromInt(d.line_height)) + m.ascent - m.descent + 1) / 2);
    d.row_counts.clearRetainingCapacity();
    d.rows_changed = true;
    d.widest = 0;
}

// Highlighting

/// Keeps what is still known about the states after a change.
fn moveStates(d: *TextDisplay, c: TextBuffer.Change) void {
    if (d.known <= c.line + 1 and d.maybe[1] == 0) return;
    if (d.known >= d.maybe[1]) d.maybe = .{ 0, d.known };
    const Moved = struct {
        fn of(change: TextBuffer.Change, i: usize) usize {
            const next = change.line + 1 + change.lines_inserted;
            return if (i > change.line + change.lines_removed) i - change.lines_removed + change.lines_inserted else next;
        }
    };
    d.known = @min(d.known, c.line + 1);
    const count = d.states.items.len;
    if (count > c.line + 1) splice: {
        const gone = @min(c.lines_removed, count - c.line - 1);
        const new = d.states.addManyAt(app.gpa, c.line + 1, c.lines_inserted) catch {
            d.known = 0;
            d.maybe = .{ 0, 0 };
            break :splice;
        };
        @memset(new, 0);
        d.states.replaceRangeAssumeCapacity(c.line + 1 + c.lines_inserted, gone, &.{});
    }
    if (d.maybe[1] <= c.line + 1 + c.lines_removed) {
        d.maybe = .{ 0, 0 };
    } else {
        d.maybe = .{
            @max(c.line + 1 + c.lines_inserted, Moved.of(c, d.maybe[0])),
            Moved.of(c, d.maybe[1]),
        };
    }
}

/// Goes on until the state of this line is known.
fn stateOf(d: *TextDisplay, line: usize) Error!u32 {
    const h = d.highlighter orelse return 0;
    if (d.states.items.len < line + 1) try d.states.appendNTimes(app.gpa, 0, line + 1 - d.states.items.len);
    if (d.known == 0) {
        d.states.items[0] = 0;
        d.known = 1;
    }
    while (d.known <= line) {
        const i = d.known;
        const state = try d.style(h, i - 1, d.buffer.lineText(i - 1));
        if (i >= d.maybe[0] and i < d.maybe[1] and d.states.items[i] == state) {
            d.known = d.maybe[1];
            d.maybe = .{ 0, 0 };
        } else {
            d.states.items[i] = state;
            d.known = i + 1;
        }
    }
    return d.states.items[line];
}

/// Fills style_scratch. The state of the line has to be known.
fn style(d: *TextDisplay, h: Highlighter, line: usize, bytes: []const u8) Error!u32 {
    try d.style_scratch.resize(app.gpa, bytes.len);
    @memset(d.style_scratch.items, 0);
    return h.function(h.context, d.states.items[line], bytes, d.style_scratch.items);
}

/// One line, ready to be measured or drawn. Valid until the next one.
const Line = struct {
    d: *const TextDisplay,
    bytes: []const u8,
    styles: []const u8,
    /// If some of it is written from right to left.
    paragraph: ?bidi.Paragraph = null,
    /// This is not in the buffer: the user is composing it.
    composed: [2]usize = .{ 0, 0 },
    chosen: [2]usize = .{ 0, 0 },

    /// Where a place in the line of the buffer is in this one. The cursor is after what is
    /// composed there.
    fn shown(l: *const Line, column: usize) usize {
        return if (column < l.composed[0]) column else column + l.composed[1] - l.composed[0];
    }

    /// The other way around.
    fn real(l: *const Line, column: usize) usize {
        return if (column < l.composed[1]) @min(column, l.composed[0]) else column - (l.composed[1] - l.composed[0]);
    }

    fn kindAt(l: *const Line, base: usize, at: usize) Kind {
        if (l.composed[0] <= at and at < l.composed[1]) return if (l.chosen[0] <= at and at < l.chosen[1]) .chosen else .composed;
        return l.d.kindAt(base + l.real(at));
    }

    /// Where the characters between two places are. Null if they are in the order of the text,
    /// one after the other.
    fn rowOf(l: *const Line, start: usize, end: usize) Error!?shape.Row {
        const p = l.paragraph orelse return null;
        var cells: std.ArrayList(shape.Cell) = .empty;
        errdefer cells.deinit(app.gpa);
        var w = l.walk(start);
        while (w.pos < end) {
            const c = (try w.next()).?;
            try cells.append(app.gpa, .{ .at = c.at, .end = w.pos, .w = w.x - c.x, .is_space = l.bytes[c.at] == ' ' });
        }
        var row: shape.Row = try .init(app.gpa, p, try cells.toOwnedSlice(app.gpa), start, 0);
        // Without wrapping there is no right edge.
        if (l.d.wraps) row.alignIn(l.d.counted_for);
        return row;
    }

    fn styleAt(l: *const Line, at: usize) u8 {
        if (at >= l.styles.len) return 0;
        const s = l.styles[at];
        return if (s < l.d.looks.len) s else 0;
    }

    /// What is around this byte in the same font. Letters that join do so between fonts, too.
    fn fontRun(l: *const Line, at: usize) [2]usize {
        if (l.styles.len == 0) return .{ 0, l.bytes.len };
        const look = &l.d.looks[l.styleAt(at)];
        var start = at;
        while (start > 0 and !l.isFontEdge(start, look, &l.d.looks[l.styleAt(start - 1)])) start -= 1;
        var end = at + 1;
        while (end < l.bytes.len and !l.isFontEdge(end, look, &l.d.looks[l.styleAt(end)])) end += 1;
        return .{ start, end };
    }

    fn isFontEdge(l: *const Line, at: usize, a: *const Look, b: *const Look) bool {
        if (a.font == b.font and a.size == b.size) return false;
        if (l.bytes[at] & 0xc0 == 0x80) return false;
        // Hebrew, and all that comes after it.
        return l.bytes[at] < 0xd6 or l.bytes[at - 1] < 0x80;
    }

    fn walk(l: *const Line, start: usize) Walker {
        return .{ .line = l, .pos = start };
    }

    /// Where the row that begins here ends.
    fn rowEnd(l: *const Line, start: usize, limit: f32) Error!usize {
        var w = l.walk(start);
        // Where a word ends, or a line may be divided in Chinese and Japanese.
        var last: ?usize = null;
        while (try w.next()) |c| {
            const space = l.bytes[c.at] == ' ' or l.bytes[c.at] == '\t';
            // Spaces may go over the edge.
            if (space) {
                last = w.pos;
                continue;
            }
            if (c.at > start and line_break.allowed(l.bytes, c.at)) last = c.at;
            if (w.x > limit and c.at > start) return last orelse c.at;
        }
        return l.bytes.len;
    }
};

const Character = struct {
    at: usize,
    x: f32,
    shown: enum { itself, tab, control },
};

/// Goes through the characters of a row.
const Walker = struct {
    line: *const Line,
    pos: usize,
    /// The end of the last one.
    x: f32 = 0,
    /// Has the same font.
    run: [2]usize = .{ 0, 0 },

    fn next(w: *Walker) Error!?Character {
        const bytes = w.line.bytes;
        if (w.pos >= bytes.len) return null;
        const first = bytes[w.pos];
        const look = &w.line.d.looks[w.line.styleAt(w.pos)];
        var c: Character = .{ .at = w.pos, .x = w.x, .shown = .itself };
        if (first == '\t') {
            const stop = @max(1, w.line.d.looks[0].ascii['0'] * @as(f32, @floatFromInt(@max(1, w.line.d.buffer.tab_width))));
            // Not one that is only there because of rounding.
            w.x = (@floor(w.x / stop + 0.01) + 1) * stop;
            c.shown = .tab;
            w.pos += 1;
        } else if (first < ' ' or first == 127) {
            w.x += try look.width("^") + look.ascii[first ^ 0x40];
            c.shown = .control;
            w.pos += 1;
        } else if (first < 128 and !look.is_spaced) {
            w.x += look.ascii[first];
            w.pos += 1;
        } else {
            if (w.pos >= w.run[1]) w.run = w.line.fontRun(w.pos);
            var at = w.pos - w.run[0];
            w.x += try app.fonts.widthAt(look.font, look.size, bytes[w.run[0]..w.run[1]], &at);
            w.pos = w.run[0] + at;
        }
        return c;
    }
};

fn prepare(d: *TextDisplay, line: usize) Error!Line {
    var l = try d.prepareStyles(line);
    if (d.paragraph) |old| old.deinit(app.gpa);
    d.paragraph = null;
    if (shape.isNeeded(l.bytes)) d.paragraph = try .init(app.gpa, l.bytes, .automatic);
    l.paragraph = d.paragraph;
    return l;
}

fn prepareStyles(d: *TextDisplay, line: usize) Error!Line {
    var l = try d.prepareBytes(line);
    if (d.highlighter) |h| {
        _ = try d.stateOf(line);
        _ = try d.style(h, line, d.buffer.lineText(line));
        @memset(try d.style_scratch.addManyAt(app.gpa, l.composed[0], l.composed[1] - l.composed[0]), 0);
        l.styles = d.style_scratch.items;
    }
    return l;
}

/// With what is being composed, which is only there for as long as it is shown.
fn prepareBytes(d: *TextDisplay, line: usize) Error!Line {
    const bytes = d.buffer.lineText(line);
    const p = app.composedIn(&d.group.widget) orelse return .{ .d = d, .bytes = bytes, .styles = &.{} };
    if (d.buffer.lineAt(d.cursor) != line) return .{ .d = d, .bytes = bytes, .styles = &.{} };
    const at = d.cursor - d.buffer.lineStart(line);
    const all = &d.composed_line;
    all.clearRetainingCapacity();
    try all.ensureTotalCapacity(app.gpa, bytes.len + p.text.len);
    for ([_][]const u8{ bytes[0..at], p.text, bytes[at..] }) |part| all.appendSliceAssumeCapacity(part);
    return .{
        .d = d,
        .bytes = all.items,
        .styles = &.{},
        .composed = .{ at, at + p.text.len },
        .chosen = .{ at + p.chosen[0], at + p.chosen[1] },
    };
}

// Rows

fn wrapLimit(d: *const TextDisplay) f32 {
    if (d.wrap_columns > 0) return d.looks[0].ascii['0'] * @as(f32, @floatFromInt(d.wrap_columns)) + 0.5;
    return @floatFromInt(@max(1, d.area.view.w - 2 * margin));
}

fn countRows(d: *TextDisplay, line: usize, limit: f32) Error!u32 {
    // Most lines are short enough in any case.
    if (!d.looks_differ) {
        const bytes = (try d.prepareBytes(line)).bytes;
        if (@as(f32, @floatFromInt(bytes.len)) * d.looks[0].widest <= limit) {
            const plain = for (bytes) |c| {
                if (c < ' ' or c >= 127) break false;
            } else true;
            if (plain) return 1;
        }
    }
    const l = if (d.looks_differ) try d.prepare(line) else try d.prepareBytes(line);
    var n: u32 = 1;
    var at = try l.rowEnd(0, limit);
    while (at < l.bytes.len) : (n += 1) at = try l.rowEnd(at, limit);
    return n;
}

fn updateRows(d: *TextDisplay) Error!void {
    if (!d.wraps) return;
    const limit = d.wrapLimit();
    if (limit != d.counted_for) {
        d.row_counts.clearRetainingCapacity();
        d.counted_for = limit;
        d.rows_changed = true;
    }
    d.countComposed();
    if (!d.rows_changed) return;
    const n = d.buffer.lineCount();
    if (d.row_counts.items.len != n) {
        d.row_counts.clearRetainingCapacity();
        try d.row_counts.appendNTimes(app.gpa, 0, n);
    }
    try d.first_rows.resize(app.gpa, n + 1);
    var sum: u32 = 0;
    for (d.row_counts.items, 0..) |*count, i| {
        if (count.* == 0) count.* = try d.countRows(i, limit);
        d.first_rows.items[i] = sum;
        sum +|= count.*;
    }
    d.first_rows.items[n] = sum;
    d.rows_changed = false;
}

/// What is composed can take another row, and not any more when that is over.
fn countComposed(d: *TextDisplay) void {
    const old = d.counted_with;
    d.counted_with = if (app.composedIn(&d.group.widget) == null) null else .{
        .line = d.buffer.lineAt(d.cursor),
        .cursor = d.cursor,
        .text_id = app.composed_id,
    };
    const new = d.counted_with;
    if (std.meta.eql(old, new)) return;
    for ([_]@TypeOf(old){ old, new }) |v| if (v) |k| if (k.line < d.row_counts.items.len) {
        d.row_counts.items[k.line] = 0;
    };
    d.rows_changed = true;
}

/// Lines take several rows if they wrap.
pub fn rowCount(d: *const TextDisplay) usize {
    if (!d.wraps) return d.buffer.lineCount();
    return if (d.first_rows.getLastOrNull()) |n| n else 1;
}

/// The first row of a line.
fn firstRow(d: *const TextDisplay, line: usize) usize {
    if (!d.wraps) return line;
    return if (line < d.first_rows.items.len) d.first_rows.items[line] else 0;
}

pub const Row = struct { line: usize, index: usize };

pub fn lineOfRow(d: *const TextDisplay, row: usize) Row {
    if (!d.wraps) return .{ .line = @min(row, d.buffer.lineCount() - 1), .index = 0 };
    const all = d.first_rows.items;
    if (all.len < 2) return .{ .line = 0, .index = 0 };
    var low: usize = 0;
    var high = all.len - 1;
    while (high - low > 1) {
        const middle = low + (high - low) / 2;
        if (all[middle] <= row) low = middle else high = middle;
    }
    return .{ .line = low, .index = @min(row - all[low], all[low + 1] - all[low] - 1) };
}

/// Remembers what is at the top, before the rows change.
fn keepTop(d: *TextDisplay) void {
    if (d.top != null) return;
    const row: usize = @intCast(@divTrunc(d.area.y, d.line_height));
    const at = d.lineOfRow(row);
    d.top = .{ .line = at.line, .offset = d.area.y - d.pixels(d.firstRow(at.line)) };
}

fn pixels(d: *const TextDisplay, row: usize) i32 {
    return std.math.cast(i32, row * @as(usize, @intCast(d.line_height))) orelse std.math.maxInt(i32) / 2;
}

pub const Place = struct {
    row: usize,
    x: f32,
    /// If what comes after it is written from right to left.
    rtl: bool = false,
};

/// Several events can come before the next layout.
fn catchUp(d: *TextDisplay) Error!void {
    try d.updateLooks();
    try d.updateRows();
}

/// Where a byte is. A place between two rows is at the start of the second.
pub fn placeOf(d: *TextDisplay, at: usize) Error!Place {
    return d.placeOfSpot(.{ .at = at });
}

fn placeOfCursor(d: *TextDisplay) Error!Place {
    const p = app.composedIn(&d.group.widget) orelse return d.placeOfSpot(.{ .at = d.cursor, .ends = d.at_row_end });
    return d.placeOfComposed(p.caret);
}

/// Of a byte in what is being composed.
fn placeOfComposed(d: *TextDisplay, at: usize) Error!Place {
    try d.catchUp();
    const line = d.buffer.lineAt(d.cursor);
    const l = try d.prepare(line);
    return d.placeInLine(line, &l, .{ .at = l.composed[0] + at, .ends = 0 < at or d.at_row_end });
}

fn placeOfSpot(d: *TextDisplay, spot: Spot) Error!Place {
    try d.catchUp();
    const line = d.buffer.lineAt(spot.at);
    const l = try d.prepare(line);
    return d.placeInLine(line, &l, .{ .at = l.shown(spot.at - d.buffer.lineStart(line)), .ends = spot.ends });
}

fn placeInLine(d: *TextDisplay, line: usize, l: *const Line, spot: Spot) Error!Place {
    const column = spot.at;
    var row = d.firstRow(line);
    var start: usize = 0;
    var end = l.bytes.len;
    if (d.wraps) while (true) {
        end = try l.rowEnd(start, d.counted_for);
        if (end >= l.bytes.len or column < end or (spot.ends and column == end)) break;
        start = end;
        row += 1;
    };
    if (try l.rowOf(start, end)) |shown| {
        defer shown.deinit(app.gpa);
        return .{ .row = row, .x = shown.xOf(.{ .at = column, .ends = spot.ends }), .rtl = shown.isRtlAt(column) };
    }
    var w = l.walk(start);
    while (w.pos < column) _ = try w.next() orelse break;
    return .{ .row = row, .x = w.x };
}

/// The nearest place between two characters.
pub fn placeIn(d: *TextDisplay, row: usize, x: f32) Error!usize {
    return (try d.spotIn(row, x)).at;
}

fn spotIn(d: *TextDisplay, row: usize, x: f32) Error!Spot {
    try d.catchUp();
    const r = d.lineOfRow(@min(row, d.rowCount() - 1));
    const l = try d.prepare(r.line);
    var start: usize = 0;
    var end = l.bytes.len;
    if (d.wraps) for (0..r.index + 1) |i| {
        end = try l.rowEnd(start, d.counted_for);
        if (i < r.index) start = end;
    };
    const base = d.buffer.lineStart(r.line);
    if (try l.rowOf(start, end)) |shown| {
        defer shown.deinit(app.gpa);
        const spot = shown.nearest(x);
        // Before the space that the row is divided at.
        const over = end < l.bytes.len and spot.at == end and (l.bytes[end - 1] == ' ' or l.bytes[end - 1] == '\t');
        return if (over) .{ .at = base + l.real(end - 1) } else .{ .at = base + l.real(spot.at), .ends = spot.ends };
    }
    var w = l.walk(start);
    var last = start;
    while (w.pos < end) {
        const c = (try w.next()).?;
        if (x < (c.x + w.x) / 2) return .{ .at = base + l.real(c.at) };
        last = c.at;
    }
    // Before the space that the row is divided at.
    if (end < l.bytes.len and (l.bytes[last] == ' ' or l.bytes[last] == '\t')) return .{ .at = base + l.real(last) };
    return .{ .at = base + l.real(end), .ends = true };
}

fn placeAtMouse(d: *TextDisplay) Error!Spot {
    try d.catchUp();
    const y = app.current.y - d.area.view.y + d.area.y;
    if (y < 0) return .{ .at = 0 };
    const row: usize = @intCast(@divTrunc(y, d.line_height));
    if (row >= d.rowCount()) return .{ .at = d.buffer.len() };
    return d.spotIn(row, @floatFromInt(app.current.x - d.area.view.x - margin + d.area.x));
}

// Layout

fn textRect(d: *TextDisplay) Error!Rectangle {
    const w = &d.group.widget;
    var r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    r.setLeft(@min(r.right(), r.x + try d.gutterWidth(d.buffer.lineCount())));
    r.w = @max(0, r.w);
    r.h = @max(0, r.h);
    return r;
}

fn contentSize(d: *const TextDisplay) Widget.Size {
    var width = d.widest;
    if (d.wraps) width = if (d.wrap_columns > 0) d.counted_for else 0;
    return .{
        // One more for the cursor at the end.
        .w = @as(i32, @intFromFloat(@min(width, 1e9))) + 2 * margin + 1,
        .h = d.pixels(d.rowCount()),
    };
}

fn layout(w: *Widget) Error!void {
    const d = from(w);
    try Widget.layoutDefault(w);
    try d.updateLooks();
    for (d.group.children.items) |bar| {
        const s: *Scrollbar = @alignCast(@fieldParentPtr("slider", @as(*@import("Slider.zig"), @alignCast(@fieldParentPtr("widget", bar)))));
        s.slider.number.line_size = @floatFromInt(d.line_height);
    }
    const r = try d.textRect();
    const old_width = d.area.view.w;
    d.area.arrange(r, d.contentSize());
    if (d.wraps) {
        if (d.area.view.w != old_width) d.keepTop();
        try d.updateRows();
    }
    var target: ?[2]i32 = null;
    if (d.top) |t| target = .{ d.area.x, d.pixels(d.firstRow(@min(t.line, d.buffer.lineCount() - 1))) +| t.offset };
    d.top = null;
    if (d.area.view.isEmpty()) {
        // Shown when there is room for it.
    } else {
        // The second time the bars may have changed what can be seen.
        const wanted = d.wanted;
        d.wanted = .nothing;
        for (0..3) |_| {
            if (target) |t| {
                d.area.x = t[0];
                d.area.y = t[1];
            }
            d.area.arrange(r, d.contentSize());
            target = .{ d.area.x, d.area.y };
            const v = d.area.view;
            switch (wanted) {
                .nothing => {},
                .top => target = .{ 0, 0 },
                .end => target = .{ d.area.x, d.area.content.h },
                .cursor => {
                    const p = try d.placeOfCursor();
                    const x: i32 = @intFromFloat(@min(p.x, 1e9));
                    const y = d.pixels(p.row);
                    d.widest = @max(d.widest, p.x);
                    // Shows some more beside it.
                    const beside = @min(20, @divTrunc(v.w, 4));
                    if (x - beside < d.area.x) target.?[0] = @max(0, x - beside);
                    if (x + 2 * margin + beside > d.area.x + v.w) target.?[0] = x + 2 * margin + beside - v.w;
                    target.?[1] = @min(@max(d.area.y, y + d.line_height - v.h), y);
                },
            }
            const seen = d.widest;
            d.area.y = std.math.clamp(target.?[1], 0, @max(0, d.area.content.h - v.h));
            try d.measureVisible();
            if (seen == d.widest and d.area.x == target.?[0] and d.area.y == target.?[1]) break;
        }
        d.area.x = target.?[0];
        d.area.y = target.?[1];
        d.area.arrange(r, d.contentSize());
    }
    try d.group.layoutChildren();
}

/// For the horizontal scrollbar.
fn measureVisible(d: *TextDisplay) Error!void {
    if (d.wraps) return;
    var line: usize = @intCast(@divTrunc(@max(0, d.area.y), d.line_height));
    const n = d.buffer.lineCount();
    const count: usize = @intCast(@divTrunc(d.area.view.h, d.line_height) + 2);
    const end = @min(n, line + count);
    while (line < end) : (line += 1) {
        const l = try d.prepare(line);
        var w = l.walk(0);
        while (try w.next()) |_| {}
        d.widest = @max(d.widest, w.x);
    }
}

// Drawing

fn draw(w: *Widget, c: *Canvas) Error!void {
    const d = from(w);
    const own = w.damage.own();
    const all = w.damage.all or w.damage.expose;
    w.flags.highlight = false;
    if (own) {
        if (all) try w.drawBox(c);
        try d.drawText(c);
    }
    try d.area.draw(c, all);
}

const Colors = struct {
    text: Color,
    background: Color,
    selection: Color,
    selected_text: Color,
    marked: Color,
};

fn drawText(d: *TextDisplay, c: *Canvas) Error!void {
    const w = &d.group.widget;
    const v = d.area.view;
    if (v.isEmpty() or d.looks.len == 0) return;
    c.setStyle(w.style, w.flags);
    const focused = w.isFocused();
    var colors: Colors = .{
        .text = c.color,
        .background = c.background,
        .selection = w.style.get(.selection_color),
        .selected_text = undefined,
        .marked = .rgb(255, 230, 120),
    };
    // Where typing goes is somewhere else.
    if (!focused) colors.selection = colors.selection.lerp(colors.background, 0.6);
    colors.selected_text = w.style.get(.selection_text_color).contrast(colors.selection);

    const gutter = try d.gutterWidth(d.buffer.lineCount());
    const whole: Rectangle = .init(v.x - gutter, v.y, v.w + gutter, v.h);
    try c.pushClip(whole);
    defer c.popClip();
    c.color = colors.background;
    c.fillRect(v);
    if (gutter > 0) {
        c.color = w.style.get(.button_color);
        c.fillRect(.init(whole.x, v.y, gutter, v.h));
    }

    const cursor: ?Place = if (d.drop_at) |at| try d.placeOf(at) else if (d.editable and focused) try d.placeOfCursor() else null;
    if (d.drop_at == null) if (cursor) |p| {
        const typed = if (app.composedIn(w)) |t| try d.placeOfComposed(if (t.chosen[0] < t.chosen[1]) t.chosen[0] else 0) else p;
        const spot = d.cursorRect(typed.x, v.y + d.pixels(typed.row) - d.area.y, false);
        if (!spot.intersect(v).isEmpty()) app.setTextSpot(w, spot);
    };
    const block = d.drop_at == null and (d.cursor_shape == .block or d.overstrike);
    var at = d.lineOfRow(@intCast(@divTrunc(d.area.y, d.line_height)));
    var row = d.firstRow(at.line);
    var y = v.y + d.pixels(row) - d.area.y;
    const lines = d.buffer.lineCount();
    while (at.line < lines and y < v.bottom()) : (at.line += 1) {
        if (gutter > 0 and y + d.line_height > v.y) {
            var buffer: [24]u8 = undefined;
            const number = std.fmt.bufPrint(&buffer, "{d}", .{at.line + 1}) catch unreachable;
            c.color = w.style.get(.label_color).lerp(w.style.get(.button_color), 0.3);
            c.font = d.looks[0].font;
            c.size = d.looks[0].size;
            const right: f32 = @floatFromInt(v.x - 4);
            try c.drawText(number, right - try c.textWidth(number), @as(f32, @floatFromInt(y)) + d.baseline);
        }
        const l = try d.prepare(at.line);
        const base = d.buffer.lineStart(at.line);
        try c.pushClip(v);
        defer c.popClip();
        var start: usize = 0;
        while (true) {
            const end = if (d.wraps) try l.rowEnd(start, d.counted_for) else l.bytes.len;
            if (y + d.line_height > v.y) {
                try d.drawRow(c, &l, start, end, base, y, colors, .behind);
                if (block) if (cursor) |p| if (p.row == row) d.drawCursor(c, p, y, true, colors.text.lerp(colors.background, 0.6));
                try d.drawRow(c, &l, start, end, base, y, colors, .text);
                if (!block) if (cursor) |p| if (p.row == row) d.drawCursor(c, p, y, false, colors.text);
            }
            y += d.line_height;
            row += 1;
            if (end >= l.bytes.len or y >= v.bottom()) break;
            start = end;
        }
    }
}

fn drawCursor(d: *const TextDisplay, c: *Canvas, p: Place, y: i32, block: bool, color: Color) void {
    c.color = color;
    var r = d.cursorRect(p.x, y, block);
    if (block and p.rtl) r.x -= r.w;
    c.fillRect(r);
}

fn cursorRect(d: *const TextDisplay, x: f32, y: i32, block: bool) Rectangle {
    const left = d.area.view.x + margin - d.area.x + @as(i32, @intFromFloat(@min(x, 1e9) + 0.5));
    const width: i32 = if (block) @intFromFloat(@ceil(d.looks[0].ascii['0'])) else 2;
    return .init(if (block) left else left - 1, y, width, d.line_height);
}

const Kind = enum { normal, marked, selected, composed, chosen };

fn kindAt(d: *const TextDisplay, at: usize) Kind {
    if (at >= @min(d.cursor, d.mark) and at < @max(d.cursor, d.mark)) return .selected;
    if (at >= d.highlighted[0] and at < d.highlighted[1]) return .marked;
    return .normal;
}

/// Characters that look the same are drawn together.
fn drawRow(d: *TextDisplay, c: *Canvas, l: *const Line, start: usize, end: usize, base: usize, y: i32, colors: Colors, what: Paint) Error!void {
    const v = d.area.view;
    const left: f32 = @floatFromInt(v.x + margin - d.area.x);
    if (try l.rowOf(start, end)) |row| {
        defer row.deinit(app.gpa);
        const parts: Parts = .{ .l = l, .base = base };
        var k: usize = 0;
        while (k < row.cells.len) {
            const p = row.part(&k, parts);
            try d.drawPart(c, l, p, base, left, y, colors, what);
        }
        return d.drawLineBreak(c, l, end, base, left + row.width, y, colors, what);
    }
    const first: f32 = @floatFromInt(d.area.x - margin);
    const last: f32 = @floatFromInt(d.area.x + v.w);
    var w = l.walk(start);
    var next = if (start < end) try w.next() else null;
    while (next) |run| {
        if (run.x > last) return;
        const number = l.styleAt(run.at);
        const kind = l.kindAt(base, run.at);
        var run_end = w.pos;
        var x_end = w.x;
        next = null;
        while (w.pos < end) {
            const n = (try w.next()).?;
            if (run.shown != .itself or n.shown != .itself or last < n.x or l.styleAt(n.at) != number or l.kindAt(base, n.at) != kind) {
                next = n;
                break;
            }
            // What is too far to the left does not have to be drawn.
            run_end = w.pos;
            x_end = w.x;
        }
        if (x_end < first) continue;
        try d.drawPart(c, l, .{ .at = run.at, .end = run_end, .x = run.x, .w = x_end - run.x, .rtl = false }, base, left, y, colors, what);
    }
    try d.drawLineBreak(c, l, end, base, left + w.x, y, colors, what);
}

const Paint = enum { behind, text };

/// What tells if two characters are drawn together.
const Parts = struct {
    l: *const Line,
    base: usize,

    pub fn same(p: Parts, a: usize, b: usize) bool {
        const bytes = p.l.bytes;
        for ([_]usize{ a, b }) |at| if (bytes[at] < ' ' or bytes[at] == 127) return false;
        return p.l.styleAt(a) == p.l.styleAt(b) and p.l.kindAt(p.base, a) == p.l.kindAt(p.base, b);
    }
};

/// Characters with the same looks and direction.
fn drawPart(d: *TextDisplay, c: *Canvas, l: *const Line, p: shape.Row.Part, base: usize, left: f32, y: i32, colors: Colors, what: Paint) Error!void {
    const number = l.styleAt(p.at);
    const kind = l.kindAt(base, p.at);
    const s: TextStyle = if (number > 0) d.styles[number - 1] else .{};
    const x0: i32 = @intFromFloat(@min(left + p.x, 1e9));
    const width = @as(i32, @intFromFloat(@min(left + p.x + p.w, 1e9))) - x0;
    if (what == .behind) {
        c.color = switch (kind) {
            .selected => colors.selection,
            .marked => colors.marked,
            .normal, .composed, .chosen => s.background orelse return,
        };
        return c.fillRect(.init(x0, y, width, d.line_height));
    }
    const first = l.bytes[p.at];
    if (first == '\t') return;
    const look = &d.looks[number];
    c.font = look.font;
    c.size = look.size;
    c.color = switch (kind) {
        .selected => colors.selected_text,
        .marked => colors.text.contrast(colors.marked),
        .normal, .composed, .chosen => s.color orelse colors.text,
    };
    const line = @as(f32, @floatFromInt(y)) + d.baseline;
    if (first < ' ' or first == 127) {
        try c.drawText(&.{ '^', first ^ 0x40 }, left + p.x, line);
    } else {
        const run = l.fontRun(p.at);
        try c.drawPart(l.bytes[run[0]..run[1]], p.at - run[0], p.end - run[0], left + p.x, line, p.rtl);
    }
    const thickness: i32 = switch (kind) {
        .chosen => 2,
        .composed => 1,
        else => @intFromBool(s.underline),
    };
    if (0 < thickness) c.fillRect(.init(x0, @as(i32, @intFromFloat(line)) + 1, width, thickness));
}

/// A selected line break goes on to the edge.
fn drawLineBreak(d: *TextDisplay, c: *Canvas, l: *const Line, end: usize, base: usize, x_end: f32, y: i32, colors: Colors, what: Paint) Error!void {
    if (what != .behind or end != l.bytes.len or d.buffer.len() <= base + l.real(end) or l.kindAt(base, end) != .selected) return;
    c.color = colors.selection;
    const x: i32 = @intFromFloat(@min(x_end, 1e9));
    c.fillRect(.init(x, y, d.area.view.right() - x, d.line_height));
}

// Events

fn handle(w: *Widget, e: Event) bool {
    const d = from(w);
    if (e == .dnd_drop) {
        d.setDrop(null);
        if (!d.editable) return false;
        _ = w.takeFocus();
        // That may have called back, and then anything can have happened.
        if (!w.isFocused()) return true;
    }
    const old = .{ d.cursor, d.mark };
    const used = d.handleEvent(e) catch |err| used: {
        app.fail(err);
        break :used true;
    };
    // These are the only ones that can have moved it. After others the widget
    // may be gone.
    switch (e) {
        .key, .push, .drag, .release, .timeout, .paste, .composing, .dnd_drop => {},
        else => return used,
    }
    if (d.cursor != old[0] or d.mark != old[1] or d.changed) if (d.cursor_callback) |call| call.function(w, call.data);
    if (d.paste_from) |source| {
        d.paste_from = null;
        app.paste(w, source);
    } else d.tellChanged();
    return used;
}

/// Changes are only told about after this, so that nothing in here has to care
/// if the widget is still there.
fn handleEvent(d: *TextDisplay, e: Event) app.Error!bool {
    const w = &d.group.widget;
    switch (e) {
        .focus, .unfocus => {
            w.redraw();
            return true;
        },
        .focus_change => return true,
        .enter, .move => return d.area.send(e) or Widget.handleDefault(w, e),
        .mouse_wheel => return d.area.send(e) or d.area.turn(app.current.dx, app.current.dy),
        .push => {
            if (w.isPushed()) return true;
            if (d.area.send(e)) return true;
            if (app.current.button == .left) try d.pushed();
            return true;
        },
        .drag => {
            if (d.drag_from != null) {
                if (app.current.is_click) return true;
                d.drag_from = null;
                try app.startDrag(w, d.selected());
            } else if (app.current.button == .left) try d.dragged();
            return true;
        },
        .release => {
            if (w.isPushed()) return true;
            w.removeTimeout();
            if (d.drag_from) |at| {
                d.drag_from = null;
                d.select(at, at);
                return true;
            }
            if (app.current.button == .middle) {
                app.current.is_click = false;
                if (!d.editable) return true;
                const at = (try d.placeAtMouse()).at;
                d.select(at, at);
                d.paste_from = .primary;
            } else if (app.current.button == .left) try d.copy(.primary);
            return true;
        },
        .timeout => {
            if (d.drop_at != null) try d.scrollForDrop() else if (w.isPushed() and d.drag_from == null) try d.dragged();
            return true;
        },
        .dnd_drag => {
            if (!d.editable) return false;
            d.setDrop((try d.placeAtMouse()).at);
            if (!d.drop_scrolls and d.edgeAtMouse() != 0) {
                try w.addTimeout(0.3);
                d.drop_scrolls = true;
            }
            return true;
        },
        .dnd_leave => {
            d.setDrop(null);
            return true;
        },
        .dnd_drop => {
            try d.drop((try d.placeAtMouse()).at);
            return true;
        },
        .paste => {
            if (!d.editable) return false;
            try d.edit(d.cursor, d.mark, app.current.text);
            d.buffer.endStep();
            return true;
        },
        .shortcut => {
            if (!w.reallyVisible() or !w.testShortcut()) return false;
            return w.takeFocus();
        },
        .key => return d.handleKey(),
        .composing => {
            if (!d.editable) return false;
            // There may be many lines of it, so it is not only hidden.
            if (app.composedIn(w) != null and d.cursor != d.mark) try d.edit(d.cursor, d.mark, "");
            d.keepTop();
            d.wanted = .cursor;
            d.refresh();
            return true;
        },
        .show, .hide, .activate, .deactivate => {
            if (e == .hide) w.removeTimeout();
            return Group.handleWidget(w, e);
        },
        else => return Widget.handleDefault(w, e),
    }
}

fn unitAround(d: *const TextDisplay, at: usize) [2]usize {
    switch (d.drag_unit) {
        .character => return .{ at, at },
        .word => return d.buffer.wordAround(at),
        .line => {
            const line = d.buffer.lineAt(at);
            // With the line break.
            return .{ d.buffer.lineStart(line), @min(d.buffer.len(), d.buffer.lineEnd(line) + 1) };
        },
    }
}

fn setDrop(d: *TextDisplay, at: ?usize) void {
    if (at == null and d.drop_scrolls) {
        d.drop_scrolls = false;
        d.group.widget.removeTimeout();
    }
    if (at == d.drop_at) return;
    d.drop_at = at;
    d.group.widget.redraw();
}

/// Where to scroll while something is dragged: -1 is up, 1 is down.
fn edgeAtMouse(d: *const TextDisplay) f64 {
    const v = d.area.view;
    const y = app.current.y;
    const edge = @min(d.line_height, @divTrunc(v.h, 4));
    return if (y < v.y + edge) -1 else if (y >= v.bottom() - edge) 1 else 0;
}

fn scrollForDrop(d: *TextDisplay) Error!void {
    d.drop_scrolls = false;
    const by = d.edgeAtMouse();
    if (by == 0) return;
    d.wanted = .nothing;
    d.area.scrollBy(0, by * @as(f64, @floatFromInt(d.line_height)));
    d.setDrop((try d.placeAtMouse()).at);
    try d.group.widget.addTimeout(0.05);
    d.drop_scrolls = true;
}

fn drop(d: *TextDisplay, at: usize) Error!void {
    const w = &d.group.widget;
    const new = app.current.text;
    const start = @min(d.cursor, d.mark);
    const end = @max(d.cursor, d.mark);
    const moves = app.current.dragged_from == w and !app.current.modifiers.ctrl and std.mem.eql(u8, d.selected(), new);
    if (!moves) {
        d.buffer.endStep();
        try d.edit(at, at, new);
    } else if (at < start or at > end) {
        // One change, so that it is undone at once.
        const between = if (at < start) d.buffer.slice(at, start) else d.buffer.slice(end, at);
        const parts: [2][]const u8 = if (at < start) .{ new, between } else .{ between, new };
        const all = try std.mem.concat(app.gpa, u8, &parts);
        defer app.gpa.free(all);
        d.buffer.endStep();
        try d.edit(@min(at, start), @max(at, end), all);
        const cursor = if (at < start) at + new.len else at;
        d.select(cursor, cursor);
    }
    d.buffer.endStep();
}

fn pushed(d: *TextDisplay) Error!void {
    const spot = try d.placeAtMouse();
    const at = spot.at;
    const m = app.current.modifiers;
    const on_selected = at >= @min(d.cursor, d.mark) and at < @max(d.cursor, d.mark);
    d.drag_from = if (on_selected and app.current.clicks == 0 and !m.shift and !m.ctrl and !m.alt and !m.meta) at else null;
    if (d.drag_from != null) return;
    if (m.shift) {
        d.drag_unit = .character;
        d.drag_start = .{ d.mark, d.mark };
    } else {
        d.drag_unit = switch (app.current.clicks % 3) {
            0 => .character,
            1 => .word,
            else => .line,
        };
        d.drag_start = d.unitAround(at);
    }
    d.dragTo(spot);
}

fn dragged(d: *TextDisplay) Error!void {
    const w = &d.group.widget;
    d.dragTo(try d.placeAtMouse());
    w.removeTimeout();
    // Goes on scrolling while the mouse is outside and does not move.
    const v = d.area.view;
    const y = app.current.y;
    const x = app.current.x;
    if (y < v.y or y >= v.bottom()) {
        d.wanted = .nothing;
        const past: f64 = @floatFromInt(if (y < v.y) y - v.y else y - v.bottom() + 1);
        d.area.scrollBy(0, past);
        try w.addTimeout(0.05);
    } else if (x < v.x or x >= v.right()) try w.addTimeout(0.05);
}

/// Keeps what was selected first.
fn dragTo(d: *TextDisplay, spot: Spot) void {
    const here = d.unitAround(spot.at);
    const start = d.drag_start;
    if (here[0] < start[0]) d.select(here[0], start[1]) else d.select(@max(here[1], start[1]), start[0]);
    d.at_row_end = spot.ends and d.cursor == spot.at;
}

fn move(d: *TextDisplay, to: usize) void {
    d.select(to, if (app.current.modifiers.shift) d.mark else to);
}

/// To what is there on the screen. False if the line is in the order of the text.
fn moveBeside(d: *TextDisplay, right: bool) Error!bool {
    try d.catchUp();
    const b = d.buffer;
    const line = b.lineAt(d.cursor);
    if (!shape.isNeeded(b.lineText(line))) return false;
    const base = b.lineStart(line);
    const l = try d.prepare(line);
    const column = l.shown(d.cursor - base);
    var start: usize = 0;
    var end = l.bytes.len;
    if (d.wraps) while (true) {
        end = try l.rowEnd(start, d.counted_for);
        if (end >= l.bytes.len or column < end or (d.at_row_end and column == end)) break;
        start = end;
    };
    const row = (try l.rowOf(start, end)).?;
    defer row.deinit(app.gpa);
    const m = app.current.modifiers;
    const forward = right != (row.level & 1 != 0);
    var spot: Spot = .{ .at = d.cursor };
    if (m.ctrl) {
        spot.at = if (forward) b.wordEnd(d.cursor) else b.wordStart(d.cursor);
    } else if (d.cursor != d.mark and !m.shift) {
        spot.at = if (forward) @max(d.cursor, d.mark) else @min(d.cursor, d.mark);
    } else if (row.beside(.{ .at = column, .ends = d.at_row_end }, right)) |found| {
        // The end of the space that the row is divided at is the start of the next one.
        const over = found.at == end and end < l.bytes.len and (l.bytes[end - 1] == ' ' or l.bytes[end - 1] == '\t');
        spot = .{ .at = base + l.real(found.at), .ends = found.ends and !over };
    } else if (forward) {
        spot.at = if (end < l.bytes.len) base + l.real(end) else @min(b.len(), base + l.real(end) + 1);
    } else if (start > 0) {
        const space = l.bytes[start - 1] == ' ' or l.bytes[start - 1] == '\t';
        spot = if (space) .{ .at = base + l.real(start - 1) } else .{ .at = base + l.real(start), .ends = true };
    } else spot.at = base -| 1;
    d.move(spot.at);
    d.at_row_end = spot.ends;
    return true;
}

/// Up and down by a number of rows.
fn moveRows(d: *TextDisplay, by: i64) Error!void {
    const here = try d.placeOfCursor();
    const x = d.wanted_x orelse here.x;
    const row = @as(i64, @intCast(here.row)) + by;
    const last: i64 = @intCast(d.rowCount() - 1);
    const spot: Spot = if (row < 0) .{ .at = 0 } else if (row > last) .{ .at = d.buffer.len() } else try d.spotIn(@intCast(row), x);
    d.move(spot.at);
    d.at_row_end = spot.ends;
    d.wanted_x = x;
}

fn removeTo(d: *TextDisplay, to: usize) Error!void {
    if (d.cursor != d.mark) return d.edit(d.cursor, d.mark, "");
    try d.edit(d.cursor, to, "");
}

fn typeText(d: *TextDisplay, new: []const u8) Error!void {
    var end = d.mark;
    if (d.overstrike and d.cursor == d.mark) {
        // As many characters, but not the line break.
        var it: Codepoints = .{ .bytes = new };
        while (it.next()) |_| if (end < d.buffer.len() and d.buffer.byte(end) != '\n') {
            end = d.buffer.next(end);
        };
    }
    try d.edit(d.cursor, end, new);
}

fn handleKey(d: *TextDisplay) app.Error!bool {
    if (d.key_hook) |hook| if (hook(d, d.key_hook_data)) return true;
    const m = app.current.modifiers;
    const typed = app.current.text;
    const plain = !m.meta and m.ctrl == m.alt;
    const b = d.buffer;
    // Control and alt together are how some keyboards type characters.
    if (plain and typed.len > 0 and typed[0] >= ' ' and typed[0] != 127) {
        if (d.editable) try d.typeText(typed);
        return d.editable;
    }
    const command = if (@import("builtin").os.tag.isDarwin()) m.meta else m.ctrl;
    if (app.current.key.character()) |c| {
        if (!command or m.alt or c >= 128) return false;
        switch (c) {
            'a' => d.select(b.len(), 0),
            'c' => try d.copy(.clipboard),
            else => {
                if (!d.editable) return false;
                switch (c) {
                    'x' => {
                        try d.copy(.clipboard);
                        try d.edit(d.cursor, d.mark, "");
                    },
                    'v' => d.paste_from = .clipboard,
                    'z', '/' => try d.undo(m.shift),
                    'y' => try d.undo(true),
                    else => return false,
                }
            },
        }
        return true;
    }
    if (m.alt or m.meta and !command) return false;
    const low = @min(d.cursor, d.mark);
    const high = @max(d.cursor, d.mark);
    const page: i64 = @max(1, @divTrunc(d.area.view.h, d.line_height) - 1);
    const line = b.lineAt(d.cursor);
    if (!d.editable and !m.shift) {
        // There is no cursor to be moved.
        const step: f64 = @floatFromInt(d.line_height);
        const pages: f64 = @floatFromInt(page);
        const all: f64 = @floatFromInt(d.area.content.h);
        switch (app.current.key) {
            .up => d.area.scrollBy(0, -step),
            .down => d.area.scrollBy(0, step),
            .left => d.area.scrollBy(-step, 0),
            .right => d.area.scrollBy(step, 0),
            .page_up => d.area.scrollBy(0, -step * pages),
            .page_down => d.area.scrollBy(0, step * pages),
            .home => d.area.scrollBy(0, -all),
            .end => d.area.scrollBy(0, all),
            .insert => if (m.ctrl) try d.copy(.clipboard) else return false,
            else => return false,
        }
        return true;
    }
    switch (app.current.key) {
        .left, .right => |key| if (!try d.moveBeside(key == .right)) d.move(if (key == .right) (if (m.ctrl) b.wordEnd(d.cursor) else if (low != high and !m.shift) high else b.next(d.cursor)) else if (m.ctrl) b.wordStart(d.cursor) else if (low != high and !m.shift) low else b.previous(d.cursor)),
        .up => if (m.ctrl) d.area.scrollBy(0, @floatFromInt(-d.line_height)) else try d.moveRows(-1),
        .down => if (m.ctrl) d.area.scrollBy(0, @floatFromInt(d.line_height)) else try d.moveRows(1),
        .page_up => try d.moveRows(-page),
        .page_down => try d.moveRows(page),
        .home => d.move(if (m.ctrl) 0 else b.lineStart(line)),
        .end => d.move(if (m.ctrl) b.len() else b.lineEnd(line)),
        .insert => if (m.ctrl) {
            try d.copy(.clipboard);
        } else if (!d.editable) {
            return false;
        } else if (m.shift) {
            d.paste_from = .clipboard;
        } else {
            d.overstrike = !d.overstrike;
            d.group.widget.redraw();
        },
        else => |key| {
            if (!d.editable) return false;
            switch (key) {
                .delete => if (m.shift) {
                    try d.copy(.clipboard);
                    try d.edit(d.cursor, d.mark, "");
                } else try d.removeTo(if (m.ctrl) b.wordEnd(d.cursor) else b.next(d.cursor)),
                .backspace => try d.removeTo(if (m.ctrl) b.wordStart(d.cursor) else b.previous(d.cursor)),
                .enter, .keypad_enter => {
                    if (command) return false;
                    try d.edit(d.cursor, d.mark, "\n");
                },
                // With shift or control it goes to another widget.
                .tab => if (m.shift or m.ctrl) return false else try d.typeText("\t"),
                else => return false,
            }
        },
    }
    return true;
}

/// For tests: compares what is kept with what comes out from the beginning.
pub fn expectConsistent(d: *TextDisplay, random: std.Random) !void {
    const n = d.buffer.lineCount();
    if (d.highlighter) |h| {
        _ = try d.stateOf(random.uintLessThan(usize, n));
        var state: u32 = 0;
        var styles: [4000]u8 = undefined;
        for (0..d.known) |i| {
            if (i < d.states.items.len) try std.testing.expectEqual(state, d.states.items[i]);
            if (i == n) break;
            const line = d.buffer.lineText(i);
            @memset(styles[0..line.len], 0);
            state = h.function(h.context, state, line, styles[0..line.len]);
        }
    }
    if (d.wraps) {
        try std.testing.expectEqual(n, d.row_counts.items.len);
        var sum: usize = 0;
        for (0..n) |i| {
            try std.testing.expectEqual(sum, d.firstRow(i));
            const count = d.row_counts.items[i];
            try std.testing.expectEqual(try d.countRows(i, d.counted_for), count);
            for ([_]u32{ 0, count - 1 }) |index| {
                const r = d.lineOfRow(sum + index);
                try std.testing.expectEqual(i, r.line);
                try std.testing.expectEqual(index, r.index);
            }
            sum += count;
        }
        try std.testing.expectEqual(sum, d.rowCount());
    }
    // There and back, except inside of a character.
    const t = d.buffer.len();
    const wanted = random.uintAtMost(usize, t);
    var at = d.buffer.lineStart(d.buffer.lineAt(wanted));
    while (at < wanted and d.buffer.next(at) <= wanted) at = d.buffer.next(at);
    const p = try d.placeOf(at);
    try std.testing.expectEqual(at, try d.placeIn(p.row, p.x + 0.01));
}
