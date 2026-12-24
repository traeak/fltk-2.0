// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Formats labels: line breaks, tabs, wrapping, & before the shortcut letter
//! and @ commands.
//!
//! Commands end at a space, another @, or a semicolon that is swallowed:
//!   @b @i @f @n      bold, italic, fixed width, back to normal
//!   @s18 @s+4        font size
//!   @Cred @C#f00     text color
//!   @Bred            background color
//!   @l @c @r         alignment of this line
//!   @x+5 @y+5        move right or up
//!   @.               the rest is plain text
//!   @-> @> @circle   shapes, see Symbol.shapes. Digits before the name turn
//!                    it, like the keys of a keypad or in degrees.

const std = @import("std");
const bidi = @import("bidi.zig");
const line_break = @import("line_break.zig");
const Canvas = @import("Canvas.zig");
const Symbol = @import("Symbol.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Color = @import("color.zig").Color;
const Flags = @import("flags.zig").Flags;
const Font = @import("fonts.zig").Font;

const Error = Canvas.Error;

/// Where the tabs go, if a widget such as Browser has columns. It sets this
/// while it draws a row. Text is cut off at the end of its column.
pub var column_widths: []const i32 = &.{};
/// Room that is kept free where the first of these begins, such as for an icon.
pub var column_start: i32 = 0;
/// Between the text and both edges of its column. Widget.drawLabelIn has
/// already moved the text by this much.
const column_margin = 3;

pub const LabelType = enum {
    none,
    normal,
    shadow,
    engraved,
    embossed,

    const Copy = struct { i32, i32, Color };

    pub fn draw(t: LabelType, c: *Canvas, text: []const u8, r: Rectangle, flags: Flags) Error!void {
        const copies: []const Copy = switch (t) {
            .none => return,
            .normal => if (c.flags.inactive) &.{.{ 1, 1, .gray90 }} else &.{},
            .shadow => &.{.{ 2, 2, .gray33 }},
            .engraved => &.{
                .{ 1, 0, .gray99 },  .{ 1, 1, .gray99 },   .{ 0, 1, .gray99 },
                .{ -1, 0, .gray33 }, .{ -1, -1, .gray33 }, .{ 0, -1, .gray33 },
            },
            .embossed => &.{
                .{ -1, 0, .gray99 }, .{ -1, -1, .gray99 }, .{ 0, -1, .gray99 },
                .{ 1, 0, .gray33 },  .{ 1, 1, .gray33 },   .{ 0, 1, .gray33 },
            },
        };
        const color = c.color;
        const saved_flags = c.flags;
        // Keeps color commands from applying to the copies.
        c.flags.inactive_r = true;
        for (copies) |copy| {
            c.color = copy[2];
            try drawText(c, text, r.moved(copy[0], copy[1]), flags);
        }
        c.flags = saved_flags;
        c.color = color;
        try drawText(c, text, r, flags);
    }
};

/// Fits the text into the rectangle, aligned by the flags.
pub fn drawText(c: *Canvas, text: []const u8, area: Rectangle, flags: Flags) Error!void {
    if (text.len == 0) return;
    var layout: Layout = .init(c, flags);
    defer layout.deinit();
    // From here on only the place and the size of the area matter, not how the matrix
    // scales. In units, so that lines break where measure() said.
    const place = c.transform(area);
    const r: Rectangle = if (c.density == 1) .sized(place.w, place.h) else .sized(units(c, place.w), units(c, place.h));
    try layout.format(text, r.w);
    try c.pushMatrix();
    defer c.popMatrix();
    c.matrix = .{ .a = c.density, .d = c.density, .x = @floatFromInt(place.x), .y = @floatFromInt(place.y) };

    const h: i32 = @intFromFloat(layout.max_y + 0.5);
    var y = r.y;
    if (flags.align_bottom) {
        y = r.bottom() - h;
        if (flags.align_top) y = @min(y, r.y);
    } else if (!flags.align_top) {
        y = r.y + ((r.h - h) >> 1);
    }
    defer layout.restore();
    const color = c.color;
    defer c.color = color;
    if (layout.background) |background| if (!c.flags.inactive_r) {
        const w: i32 = @intFromFloat(layout.max_x + 0.5);
        const placed = Rectangle.aligned(.init(r.x, y, r.w, h), w, h, flags);
        c.color = background;
        c.fillRect(placed);
        c.color = color;
    };
    const dx: f32 = @floatFromInt(r.x);
    const dy: f32 = @floatFromInt(y);
    for (layout.segments.items) |s| {
        const x = s.x + dx;
        if (s.column) |k| try c.pushClip(.init(r.x + k.x, -100_000, k.w, 200_000));
        defer if (s.column != null) c.popClip();
        switch (s.item) {
            .text => |t| try c.drawPart(t, 0, t.len, x, s.y + dy, s.level & 1 != 0),
            .shape => |shape| {
                const box: Rectangle = .init(@intFromFloat(@floor(x)), @intFromFloat(@floor(s.y + dy)), @intFromFloat(s.width), @intFromFloat(s.width));
                try shape.shape.drawTurned(c, box, shape.degrees);
            },
            .command => |command| {
                layout.apply(command);
                switch (command) {
                    .color => |v| if (!c.flags.inactive_r) {
                        c.color = v;
                    },
                    .normal => c.color = color,
                    else => {},
                }
            },
        }
    }
}

fn units(c: *const Canvas, pixels: i32) i32 {
    return @intFromFloat(@round(@as(f32, @floatFromInt(pixels)) / c.density));
}

/// The size of the text. `width` matters if the flags say to wrap.
pub fn measure(c: *Canvas, text: []const u8, width: i32, flags: Flags) Error!Symbol.Size {
    if (text.len == 0) return .{ .w = 0, .h = @intFromFloat(c.size + 0.5) };
    var layout: Layout = .init(c, flags);
    defer layout.deinit();
    try layout.format(text, width);
    return .{ .w = @intFromFloat(layout.max_x + 0.5), .h = @intFromFloat(layout.max_y + 0.5) };
}

/// Like measure(), when not drawing.
pub fn measureWith(font: Font, size: f32, text: []const u8, width: i32, flags: Flags) Error!Symbol.Size {
    const app = @import("app.zig");
    var surface: @import("Surface.zig") = .{};
    var c: Canvas = .init(app.gpa, &surface, &app.fonts);
    defer c.deinit();
    c.font = font;
    c.size = size;
    return measure(&c, text, width, flags);
}

const Command = union(enum) {
    normal,
    bold,
    italic,
    fixed,
    size: f32,
    color: Color,
};

const Shape = struct { shape: *const Symbol.Shape, degrees: f32 };

const Segment = struct {
    item: union(enum) { text: []const u8, shape: Shape, command: Command },
    x: f32,
    /// The baseline for text, the top for shapes.
    y: f32,
    width: f32,
    ascent: f32,
    height: f32,
    /// What it must stay inside of.
    column: ?Extent = null,
    /// Odd if it is written from right to left.
    level: u8 = 0,
    /// Draws under the start of the next one, and moves with it.
    is_under: bool = false,

    const Extent = struct { x: i32, w: i32 };
};

const Layout = struct {
    c: *Canvas,
    flags: Flags,
    font: Font,
    size: f32,
    segments: std.ArrayList(Segment) = .empty,
    max_x: f32 = 0,
    max_y: f32 = 0,
    background: ?Color = null,
    column: ?Segment.Extent = null,
    /// The line that is formatted now, and the level of each byte if some of it is written from
    /// right to left. Then `level` is that of the whole line.
    source: []const u8 = "",
    levels: []u8 = &.{},
    level: u8 = 0,

    fn init(c: *Canvas, flags: Flags) Layout {
        return .{ .c = c, .flags = flags, .font = c.font, .size = c.size };
    }

    fn deinit(l: *Layout) void {
        l.segments.deinit(l.c.gpa);
        l.c.gpa.free(l.levels);
    }

    /// Commands have no influence on what is around them.
    fn findLevels(l: *Layout, text: []const u8) Error!void {
        const gpa = l.c.gpa;
        gpa.free(l.levels);
        l.levels = &.{};
        l.level = 0;
        l.source = text;
        if (!bidi.isNeeded(text)) return;
        var p: bidi.Paragraph = try .init(gpa, text, .automatic);
        defer p.deinit(gpa);
        var at: usize = 0;
        while (at < text.len) {
            const stop = l.nextSpecial(text, at);
            const end = switch (stop.kind) {
                .space => 0,
                .literal, .shortcut => stop.at + 1,
                .command, .end => stop.next,
            };
            for (p.chars) |*c| if (stop.at <= c.at and c.at < end) {
                c.class = .BN;
            };
            at = @max(stop.next, at + 1);
        }
        l.level = try bidi.resolve(gpa, p.chars, .automatic);
        l.levels = try gpa.alloc(u8, text.len);
        for (p.chars, 0..) |c, i| @memset(l.levels[c.at..if (i + 1 < p.chars.len) p.chars[i + 1].at else text.len], c.level);
    }

    fn restore(l: *Layout) void {
        l.c.font = l.font;
        l.c.size = l.size;
    }

    fn apply(l: *Layout, command: Command) void {
        switch (command) {
            .normal => l.restore(),
            .bold => l.c.font = l.c.font.bold(),
            .italic => l.c.font = l.c.font.italic(),
            .fixed => l.c.font = .courier,
            .size => |v| l.c.size = v,
            .color => {},
        }
    }

    fn format(l: *Layout, text: []const u8, area_width: i32) Error!void {
        defer l.restore();
        const width: f32 = @floatFromInt(area_width);
        const rtl = @import("app.zig").right_to_left;
        var x: f32 = 0;
        var y: f32 = 0;
        var line: usize = 0;
        var start: usize = 0;
        var column: usize = 0;
        while (true) {
            const end = std.mem.indexOfAnyPos(u8, text, start, "\n\t") orelse text.len;
            const tab = end < text.len and text[end] == '\t';
            const columns: f32 = @floatFromInt((end - line + 4) / 4 * 4);
            var w = if (tab) columns * try l.c.textWidth("2") else width - x;
            var room = w;
            var left = x;
            l.column = null;
            if (column < column_widths.len) {
                // Less than nothing if the row begins after the first column.
                w = @floatFromInt(column_widths[column]);
                const free = if (column == 0) column_start else 0;
                const from = x + @as(f32, @floatFromInt(free));
                room = @max(0, w - @as(f32, @floatFromInt(free)) - 2 * column_margin);
                left = from;
                l.column = .{ .x = @intFromFloat(from), .w = @max(0, column_widths[column] - free - column_margin) };
                if (rtl) {
                    left = width - from - room;
                    l.column.?.x = @as(i32, @intFromFloat(width - from)) - l.column.?.w;
                }
            }
            try l.wrap(text[start..end], left, y, room);
            if (end == text.len) return;
            start = end + 1;
            if (tab) {
                x += w;
                column += 1;
            } else {
                column = 0;
                x = 0;
                y = l.max_y;
                line = start;
            }
        }
    }

    const Line = struct { spacing: f32, ascent: f32 };

    fn lineMetrics(l: *Layout) Error!Line {
        const m = try l.c.fonts.metrics(l.c.font, l.c.size);
        const Style = @import("Style.zig");
        const h = l.c.size + Style.default.get(.leading);
        return .{ .spacing = @floor(h + 0.5), .ascent = @floor((h + m.ascent - m.descent + 1.5) / 2) };
    }

    /// Formats one line of the source, which may become several.
    fn wrap(l: *Layout, text: []const u8, left: f32, top: f32, width: f32) Error!void {
        try l.findLevels(text);
        var end = text.len;
        var y = top;
        var x = left;
        var rise: f32 = 0;
        var first = l.segments.items.len;
        var line = try l.lineMetrics();
        var pos: usize = 0;
        // The run of text that is not yet a segment, and the last place in it
        // where the line can be broken.
        var start: usize = 0;
        var break_at: ?usize = null;

        while (true) {
            const stop = l.nextSpecial(text[0..end], pos);
            const run = text[start..stop.at];
            if (l.flags.align_wrap and 0 < run.len) {
                const fits = x + try l.c.textWidth(std.mem.trimEnd(u8, run, " ")) <= left + width;
                if (!fits and (break_at != null or first < l.segments.items.len)) {
                    const cut = break_at orelse start;
                    const keep = std.mem.trimEnd(u8, text[start..cut], " ");
                    if (0 < keep.len) x += try l.addText(keep, x, y + line.ascent - rise, line);
                    y = try l.alignLine(first, left, y, width, x);
                    first = l.segments.items.len;
                    x = left;
                    start = cut;
                    break_at = null;
                    pos = @max(cut, pos);
                    continue;
                }
            }
            if (stop.kind == .space) {
                pos = stop.next;
                break_at = stop.next;
                continue;
            }
            if (0 < run.len) x += try l.addText(run, x, y + line.ascent - rise, line);
            break_at = null;
            start = stop.next;
            pos = stop.next;
            switch (stop.kind) {
                .end => break,
                .space => unreachable,
                .literal => {
                    start = stop.at + 1;
                    pos = stop.next;
                },
                .shortcut => if (!l.c.hide_shortcuts) {
                    const letter = text[start..][0 .. std.unicode.utf8ByteSequenceLength(text[start]) catch 1];
                    const bar = try l.c.textWidth("_");
                    const m = try l.c.fonts.metrics(l.c.font, l.c.size);
                    const dx = (try l.c.textWidth(letter) - bar) / 2;
                    _ = try l.addText("_", x + dx, y + line.ascent - rise + @floor(m.descent / 2), line);
                    l.segments.items[l.segments.items.len - 1].is_under = true;
                },
                .command => |word| switch (l.interpret(word)) {
                    .nothing => {},
                    .stop => end = stop.at,
                    .move => |d| x += d,
                    .rise => |d| rise += d,
                    .command => |command| {
                        l.apply(command);
                        if (command == .normal) rise = 0;
                        line = try l.lineMetrics();
                        try l.add(.{ .item = .{ .command = command }, .x = x, .y = y, .width = 0, .ascent = 0, .height = 0 });
                    },
                    .shape => |shape| {
                        const size = @floor(l.c.size);
                        const m = try l.c.fonts.metrics(l.c.font, l.c.size);
                        try l.add(.{
                            .item = .{ .shape = shape },
                            .x = x,
                            .y = y - rise,
                            .width = size,
                            .ascent = @floor((m.ascent - m.descent + size + 1) / 2),
                            .height = size,
                        });
                        x += size;
                    },
                },
            }
            if (end < start) break;
        }
        if (first < l.segments.items.len) {
            _ = try l.alignLine(first, left, y, width, x);
        } else {
            l.max_y = @max(l.max_y, y + line.spacing);
        }
    }

    const Stop = struct {
        at: usize,
        next: usize,
        kind: union(enum) { end, space, literal, shortcut, command: []const u8 },
    };

    /// Finds what ends the plain text that starts at `from`.
    fn nextSpecial(l: *const Layout, text: []const u8, from: usize) Stop {
        var i = from;
        while (i < text.len) : (i += 1) {
            const next = i + 1;
            if (l.flags.align_wrap and from < i and line_break.allowed(text, i)) return .{ .at = i, .next = i, .kind = .space };
            switch (text[i]) {
                ' ' => if (l.flags.align_wrap) {
                    var after = next;
                    while (after < text.len and text[after] == ' ') after += 1;
                    return .{ .at = i, .next = after, .kind = .space };
                },
                '@' => if (!l.flags.raw_label and next < text.len) {
                    if (text[next] == '@') return .{ .at = i, .next = next + 1, .kind = .literal };
                    if (text[next] == ';') return .{ .at = i, .next = text.len, .kind = .end };
                    const after = std.mem.indexOfAnyPos(u8, text, next, " @;") orelse text.len;
                    const word = text[next..after];
                    if (word.len == 0 or !isCommand(word)) continue;
                    const swallow = after < text.len and text[after] == ';';
                    return .{ .at = i, .next = after + @intFromBool(swallow), .kind = .{ .command = word } };
                },
                '&' => if (!l.flags.raw_label and next < text.len) {
                    if (text[next] == '&') return .{ .at = i, .next = next + 1, .kind = .literal };
                    if (std.ascii.isAlphanumeric(text[next])) return .{ .at = i, .next = next, .kind = .shortcut };
                },
                else => {},
            }
        }
        return .{ .at = text.len, .next = text.len, .kind = .end };
    }

    const letters = "nbiftsSCBlcrxy.";

    fn isCommand(word: []const u8) bool {
        return findShape(word) != null or std.mem.indexOfScalar(u8, letters, word[0]) != null;
    }

    const Meaning = union(enum) { nothing, stop, move: f32, rise: f32, command: Command, shape: Shape };

    fn interpret(l: *Layout, word: []const u8) Meaning {
        if (findShape(word)) |shape| return .{ .shape = shape };
        const argument = word[1..];
        const signed = 0 < argument.len and (argument[0] == '+' or argument[0] == '-');
        switch (word[0]) {
            'n' => return .{ .command = .normal },
            'b' => return .{ .command = .bold },
            'i' => return .{ .command = .italic },
            'f', 't' => return .{ .command = .fixed },
            'C' => return .{ .command = .{ .color = Color.parse(argument) orelse return .nothing } },
            'B' => l.background = Color.parse(argument),
            's', 'S' => {
                const v = l.pixels(argument) orelse return .{ .command = .{ .size = l.size } };
                const size = if (v < 0) l.c.size / (1 - v / l.c.size) else if (signed) l.c.size + v else v;
                return .{ .command = .{ .size = std.math.clamp(size, 1, 1000) } };
            },
            'l', 'c', 'r' => {
                l.flags.align_left = word[0] == 'l';
                l.flags.align_right = word[0] == 'r';
                if (@import("app.zig").right_to_left) l.flags = l.flags.mirrored();
            },
            'x' => if (signed) return .{ .move = @round(l.pixels(argument) orelse 0) },
            'y' => if (signed) return .{ .rise = l.pixels(argument) orelse 0 },
            '.' => l.flags.raw_label = true,
            else => {},
        }
        return .nothing;
    }

    /// Numbers are for a 12 pixel font and scale with it, unless they end in p.
    fn pixels(l: *const Layout, text: []const u8) ?f32 {
        const absolute = std.mem.endsWith(u8, text, "p");
        const v = std.fmt.parseFloat(f32, if (absolute) text[0 .. text.len - 1] else text) catch return null;
        if (!std.math.isFinite(v)) return null;
        const clamped = std.math.clamp(v, -10000, 10000);
        return if (absolute) clamped else clamped * l.c.size / 12;
    }

    fn findShape(word: []const u8) ?Shape {
        if (Symbol.shapes.get(word)) |shape| return .{ .shape = shape, .degrees = 0 };
        var digits: usize = 0;
        while (digits < word.len and std.ascii.isDigit(word[digits])) digits += 1;
        if (digits == 0) return null;
        const shape = Symbol.shapes.get(word[digits..]) orelse return null;
        const n = std.fmt.parseInt(u16, word[0..digits], 10) catch return null;
        const keypad = [_]f32{ 0, 225, 270, 315, 180, 0, 0, 135, 90, 45 };
        return .{ .shape = shape, .degrees = if (n < 10 and word[0] != '0') keypad[n] else @floatFromInt(n % 360) };
    }

    fn add(l: *Layout, s: Segment) Error!void {
        var placed = s;
        placed.column = l.column;
        try l.segments.append(l.c.gpa, placed);
    }

    /// Returns the width.
    fn addText(l: *Layout, text: []const u8, x: f32, y: f32, line: Line) Error!f32 {
        const inside = 0 < l.levels.len and @intFromPtr(l.source.ptr) <= @intFromPtr(text.ptr) and @intFromPtr(text.ptr) < @intFromPtr(l.source.ptr) + l.source.len;
        const levels: []const u8 = if (inside) l.levels[@intFromPtr(text.ptr) - @intFromPtr(l.source.ptr) ..][0..text.len] else &.{};
        var total: f32 = 0;
        var start: usize = 0;
        while (start < text.len) {
            const level = if (inside) levels[start] else 0;
            const end = if (inside) std.mem.indexOfNonePos(u8, levels, start, &.{level}) orelse text.len else text.len;
            const w = try l.c.textWidth(text[start..end]);
            try l.add(.{ .item = .{ .text = text[start..end] }, .x = x + total, .y = y, .width = w, .ascent = line.ascent, .height = line.spacing, .level = level });
            total += w;
            start = end;
        }
        return total;
    }

    /// Puts what is in one line in the order of the screen. The list stays as it is, for the
    /// commands in it.
    fn putInOrder(l: *Layout, line: []Segment, left: f32) Error!void {
        const gpa = l.c.gpa;
        const levels = try gpa.alloc(u8, line.len);
        defer gpa.free(levels);
        const list = try gpa.alloc(u32, line.len);
        defer gpa.free(list);
        for (line, levels, 0..) |*s, *level, i| {
            if (s.item == .shape) s.level = l.level;
            // The next one is the letter that it is under.
            const text = if (s.is_under and i + 1 < line.len) &line[i + 1] else s;
            level.* = if (text.item == .text) text.level else l.level;
        }
        bidi.order(levels, list);
        var x = left;
        for (list) |i| {
            const s = &line[i];
            if (s.is_under or s.item == .command) continue;
            if (0 < i and line[i - 1].is_under) line[i - 1].x += x - s.x;
            s.x = x;
            x += s.width;
        }
    }

    /// Moves the segments since `first` into place, returns the bottom.
    fn alignLine(l: *Layout, first: usize, x: f32, y: f32, w: f32, right: f32) Error!f32 {
        l.max_x = @max(l.max_x, right);
        const spare = w - (right - x);
        if (0 < l.levels.len) try l.putInOrder(l.segments.items[first..], x);
        var dx: f32 = 0;
        if (l.flags.align_right) {
            dx = if (l.flags.align_left) @min(spare, 0) else spare;
        } else if (!l.flags.align_left) {
            dx = spare / 2;
        }
        // Do not run into the column to the left. But the start of a text should be seen.
        const starts_right = l.column != null and l.level & 1 != 0;
        if ((0 < x or l.column != null) and !starts_right) dx = @max(dx, 0);
        const line = l.segments.items[first..];
        var ascent: f32 = 0;
        for (line) |s| ascent = @max(ascent, s.ascent);
        var bottom = y;
        for (line) |*s| {
            s.x += dx;
            s.y += ascent - s.ascent;
            bottom = @max(bottom, y + s.height + ascent - s.ascent);
        }
        l.max_y = @max(l.max_y, bottom);
        return bottom;
    }
};
