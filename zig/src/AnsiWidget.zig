// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows what a program prints for a terminal, with the escape sequences for
//! colors, bold text and moving the cursor. It keeps a picture of the text, not
//! the text itself, so one can also draw on it. For text that can be scrolled
//! and copied use TextDisplay.

const std = @import("std");
const app = @import("app.zig");
const fonts = @import("fonts.zig");
const Canvas = @import("Canvas.zig");
const Color = @import("color.zig").Color;
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Surface = @import("Surface.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const AnsiWidget = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default, .text_font = .courier, .color = .white, .box = &boxes.down.symbol };

/// Between the text and the edge.
const margin = 2;

/// The first sixteen colors.
pub const palette = [16]Color{
    .black,              .rgb(128, 0, 0),   .rgb(0, 128, 0),   .rgb(128, 128, 0),
    .rgb(0, 0, 128),     .rgb(128, 0, 128), .rgb(0, 128, 128), .rgb(192, 192, 192),
    .rgb(128, 128, 128), .rgb(255, 0, 0),   .rgb(0, 255, 0),   .rgb(255, 255, 0),
    .rgb(0, 0, 255),     .rgb(255, 0, 255), .rgb(0, 255, 255), .rgb(255, 255, 255),
};

const Look = struct {
    /// Null is as in the style of the widget.
    color: ?Color = null,
    background: ?Color = null,
    bold: bool = false,
    italic: bool = false,
    underline: bool = false,
    inverse: bool = false,
    size: ?f32 = null,
};

/// What is being read. A sequence may come in several parts.
const Reading = union(enum) {
    text,
    escape,
    sequence: Sequence,
    /// Such as the title of the window. Not shown.
    string: struct { ends: bool = false },
};
const Sequence = struct {
    numbers: [16]u16 = @splat(0),
    /// How many were begun.
    count: u8 = 1,
    space: bool = false,
    /// Not known, but it has to be read to its end.
    ignored: bool = false,
};

widget: Widget,
/// The size to ask for, in characters.
columns: u16 = 80,
rows: u16 = 24,
/// In characters.
tab_size: u8 = 8,
picture: Surface = .{},
/// How many more pixels the picture should have moved up. Between -0.5 and 0.5.
behind: f32 = 0,
look: Look = .{},
/// Where the next character goes, in the picture.
x: f32 = margin,
y: i32 = margin,
saved: struct { x: f32 = margin, y: i32 = margin } = .{},
/// The highest text in this line so far.
tallest: i32 = 0,
/// After a "\r" what is written replaces the line.
returned: bool = false,
reading: Reading = .text,
/// The start of a character whose other bytes have not come yet.
partial: [4]u8 = undefined,
partial_len: u8 = 0,

const vtable: Widget.VTable = .{ .draw = draw, .measure = measure, .layout = layout, .destroy = destroy };

pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*AnsiWidget {
    const a = try app.gpa.create(AnsiWidget);
    a.* = .{ .widget = .{ .vtable = &vtable, .rect = rect, .label = label, .style = &default_style } };
    a.widget.flags.align_top = true;
    a.widget.flags.align_left = true;
    errdefer a.widget.destroy();
    try parent.add(&a.widget);
    return a;
}

fn from(w: *Widget) *AnsiWidget {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const a = from(w);
    a.picture.deinit(app.gpa);
    w.deinit();
    app.gpa.destroy(a);
}

fn inside(w: *const Widget) Rectangle {
    return w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
}

fn measure(w: *const Widget) Error!Widget.Size {
    const a: *const AnsiWidget = @alignCast(@fieldParentPtr("widget", w));
    const frame = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    const font = w.style.get(.text_font);
    const size = w.style.get(.text_size);
    const wide = try app.fonts.advance(font, size, '0') * @as(f32, @floatFromInt(a.columns));
    return .{
        .w = @as(i32, @intFromFloat(@ceil(wide))) + 2 * margin + 1000 - frame.w,
        .h = try heightOf(font, size) * a.rows + 2 * margin + 1000 - frame.h,
    };
}

fn heightOf(font: fonts.Font, size: f32) Error!i32 {
    const m = try app.fonts.metrics(font, size);
    return @max(1, @as(i32, @intFromFloat(@ceil(m.ascent) + @ceil(m.descent))));
}

/// Where the text is broken and scrolled. Before the first layout this is the
/// measured size.
fn area(a: *const AnsiWidget) Error!Widget.Size {
    const w = &a.widget;
    var r = inside(w);
    if (r.isEmpty()) {
        const size = try w.measure();
        r = w.style.get(.box).inset(w.flags, .sized(size.w, size.h));
    }
    return .{ .w = @max(1, r.w), .h = @max(1, r.h) };
}

/// The picture never shrinks, so that nothing is lost when the window does. On a screen
/// with another scale it is stretched, and only what is written later is sharp.
fn ready(a: *AnsiWidget) Error!void {
    const size = try a.area();
    const old = &a.picture;
    const scale = app.scaleOf(a.widget.topWindow());
    const has = a.everything();
    const wide = Surface.count(@max(has.w, size.w), scale);
    const high = Surface.count(@max(has.h, size.h), scale);
    if (scale == old.scale and wide <= old.width and high <= old.height) return;
    var new: Surface = .{ .scale = scale };
    errdefer new.deinit(app.gpa);
    try new.resize(app.gpa, wide, high);
    @memset(new.pixels, a.widget.style.get(.color).pixel());
    {
        var c: Canvas = .init(app.gpa, &new, &app.fonts);
        defer c.deinit();
        c.drawSurface(old, 0, 0);
    }
    old.deinit(app.gpa);
    a.picture = new;
    a.behind = 0;
}

/// All of the picture, in units.
fn everything(a: *const AnsiWidget) Rectangle {
    const u: @import("platform.zig").Units = .{ .scale = a.picture.scale };
    return .sized(u.lengthBack(@intCast(a.picture.width)), u.lengthBack(@intCast(a.picture.height)));
}

fn layout(w: *Widget) Error!void {
    try Widget.layoutDefault(w);
    if (!inside(w).isEmpty()) try from(w).ready();
}

fn draw(w: *Widget, c: *Canvas) Error!void {
    const a = from(w);
    try w.drawBox(c);
    const r = inside(w);
    if (!r.isEmpty()) try a.ready();
    try c.pushClip(r);
    defer c.popClip();
    c.color = w.style.get(.color);
    c.fillRect(r);
    c.drawSurface(&a.picture, r.x, r.y);
}

/// For drawing on the picture, which begins inside of the box. Call deinit() of
/// the canvas and redraw() of the widget afterwards. Not valid after print().
pub fn canvas(a: *AnsiWidget) Error!Canvas {
    try a.ready();
    var c: Canvas = .init(app.gpa, &a.picture, &app.fonts);
    c.color = a.foreground();
    c.background = a.background();
    c.font = a.currentFont();
    c.size = a.textSize();
    return c;
}

/// Erases everything and goes to the top left.
pub fn clear(a: *AnsiWidget) Error!void {
    var c = try a.canvas();
    defer c.deinit();
    a.erase(&c, a.everything());
    a.home();
    a.widget.redraw();
}

/// From now on. Null is as in the style of the widget.
pub fn setTextColor(a: *AnsiWidget, color: ?Color, behind: ?Color) void {
    a.look.color = color;
    a.look.background = behind;
}

fn home(a: *AnsiWidget) void {
    a.tallest = 0;
    a.x = margin;
    a.y = margin;
    a.returned = false;
}

fn foreground(a: *const AnsiWidget) Color {
    return a.look.color orelse a.widget.style.get(.text_color);
}
fn background(a: *const AnsiWidget) Color {
    return a.look.background orelse a.widget.style.get(.color);
}
fn textSize(a: *const AnsiWidget) f32 {
    return a.look.size orelse a.widget.style.get(.text_size);
}
fn currentFont(a: *const AnsiWidget) fonts.Font {
    var f = a.widget.style.get(.text_font);
    if (a.look.bold) f = f.bold();
    if (a.look.italic) f = f.italic();
    return f;
}
pub fn lineHeight(a: *const AnsiWidget) Error!i32 {
    return heightOf(a.currentFont(), a.textSize());
}
pub fn textWidth(a: *const AnsiWidget, text: []const u8) Error!f32 {
    // Every character is drawn by itself.
    var total: f32 = 0;
    var it: fonts.Codepoints = .{ .bytes = text };
    while (it.next()) |c| total += try app.fonts.advance(a.currentFont(), a.textSize(), c);
    return total;
}
fn cell(a: *const AnsiWidget) Error!f32 {
    return app.fonts.advance(a.currentFont(), a.textSize(), '0');
}

fn erase(a: *const AnsiWidget, c: *Canvas, r: Rectangle) void {
    c.color = a.background();
    c.fillRect(r);
}

/// A sequence may be split between two calls.
pub fn print(a: *AnsiWidget, text: []const u8) Error!void {
    if (text.len == 0) return;
    var c = try a.canvas();
    defer c.deinit();
    for (text) |byte| try a.put(&c, byte);
    a.widget.redraw();
}

fn put(a: *AnsiWidget, c: *Canvas, byte: u8) Error!void {
    switch (a.reading) {
        .text => {},
        .escape => {
            a.reading = switch (byte) {
                '[' => .{ .sequence = .{} },
                ']', 'P', '^', '_', 'X' => .{ .string = .{} },
                // Such as the one that chooses a character set.
                ' '...'/' => return,
                else => .text,
            };
            return;
        },
        .string => |*s| {
            if (byte == 7 or byte == 24 or (s.ends and byte == '\\')) {
                a.reading = .text;
            } else s.ends = byte == 27;
            return;
        },
        .sequence => |*s| {
            switch (byte) {
                '0'...'9' => {
                    const n = &s.numbers[@min(s.count, s.numbers.len) - 1];
                    if (s.count <= s.numbers.len) n.* = n.* *| 10 +| (byte - '0');
                },
                ';', ':' => s.count +|= 1,
                ' ' => s.space = true,
                '!'...'/', '<'...'?' => s.ignored = true,
                '@'...'~' => {
                    const whole = s.*;
                    a.reading = .text;
                    if (!whole.ignored) try a.run(c, whole, byte);
                },
                24, 26 => a.reading = .text,
                27 => a.reading = .escape,
                else => {},
            }
            return;
        },
    }
    // Shows a character that breaks off as it is.
    if (0 < a.partial_len and byte & 0xc0 != 0x80) {
        const rest = a.partial;
        const n = a.partial_len;
        a.partial_len = 0;
        for (rest[0..n]) |b| try a.show(c, b);
    }
    if (0x80 <= byte) {
        a.partial[a.partial_len] = byte;
        a.partial_len += 1;
        const wanted = std.unicode.utf8ByteSequenceLength(a.partial[0]) catch 1;
        if (a.partial_len < wanted) return;
        var it: fonts.Codepoints = .{ .bytes = a.partial[0..a.partial_len] };
        a.partial_len = 0;
        while (it.next()) |code| try a.show(c, code);
        return;
    }
    switch (byte) {
        27 => a.reading = .escape,
        '\n' => try a.newLine(),
        '\r' => {
            a.x = margin;
            a.returned = true;
        },
        '\t' => {
            const step = try a.cell() * @as(f32, @floatFromInt(@max(1, a.tab_size)));
            a.x = margin + (@floor((a.x - margin) / step + 0.01) + 1) * step;
        },
        8 => a.x = @max(margin, a.x - try a.cell()),
        12 => {
            a.erase(c, a.everything());
            a.home();
        },
        ' '...'~' => try a.show(c, byte),
        else => {},
    }
}

fn show(a: *AnsiWidget, c: *Canvas, code: u21) Error!void {
    c.font = a.currentFont();
    c.size = a.textSize();
    const size = try a.area();
    const wide = try app.fonts.advance(c.font, c.size, code);
    if (@as(f32, @floatFromInt(size.w - margin)) < a.x + wide and margin < a.x) try a.newLine();
    const height = try a.lineHeight();
    a.tallest = @max(a.tallest, height);
    if (a.returned) {
        a.erase(c, .init(0, a.y, size.w, height));
        a.returned = false;
    }
    const left: i32 = @intFromFloat(@round(a.x));
    const right: i32 = @intFromFloat(@round(a.x + wide));
    const ink = if (a.look.inverse) a.background() else a.foreground();
    c.color = if (a.look.inverse) a.foreground() else a.background();
    c.fillRect(.init(left, a.y, right - left, height));
    c.color = ink;
    const m = try app.fonts.metrics(c.font, c.size);
    const line = a.y + @as(i32, @intFromFloat(@ceil(m.ascent)));
    var bytes: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(code, &bytes) catch return;
    try c.drawText(bytes[0..n], a.x, @floatFromInt(line));
    if (a.look.underline) c.fillRect(.init(left, line + 1, right - left, 1));
    a.x += wide;
}

fn newLine(a: *AnsiWidget) Error!void {
    const height = try a.lineHeight();
    a.x = margin;
    a.returned = false;
    a.y += @max(height, a.tallest);
    a.tallest = 0;
    const over = a.y + height - (try a.area()).h;
    if (over <= 0) return;
    // Whole lines, or as much as there is.
    const by = @min(@divTrunc(over + height - 1, height) * height, a.y);
    a.y -= by;
    const p = &a.picture;
    // If it is no whole number, the rest has to come later, or old lines would drift away.
    const exact = @as(f32, @floatFromInt(by)) * p.scale + a.behind;
    const moved: usize = @intFromFloat(@max(0, @round(exact)));
    a.behind = std.math.clamp(exact - @round(exact), -0.5, 0.5);
    const skipped = @min(moved * p.width, p.pixels.len);
    @memmove(p.pixels[0 .. p.pixels.len - skipped], p.pixels[skipped..]);
    @memset(p.pixels[p.pixels.len - skipped ..], a.background().pixel());
}

fn run(a: *AnsiWidget, c: *Canvas, s: Sequence, command: u8) Error!void {
    if (s.space) {
        // Graphic size selection.
        if (command == 'C') a.look.size = if (s.numbers[0] == 0) null else @floatFromInt(std.math.clamp(s.numbers[0], 4, 200));
        return;
    }
    const size = try a.area();
    const height = try a.lineHeight();
    const wide = try a.cell();
    const right: f32 = @floatFromInt(size.w);
    const first = s.numbers[0];
    const n: i32 = @max(1, first);
    const across = wide * @as(f32, @floatFromInt(n));
    const left: i32 = @intFromFloat(@round(a.x));
    switch (command) {
        'm' => return a.changeLook(&s),
        'K' => {
            const row: Rectangle = .init(0, a.y, size.w, height);
            a.erase(c, switch (first) {
                0 => .init(left, a.y, @max(0, size.w - left), height),
                1 => .init(0, a.y, left, height),
                else => row,
            });
        },
        'J' => {
            const all = a.everything();
            const below = a.y + height;
            switch (first) {
                0 => {
                    a.erase(c, .init(left, a.y, @max(0, all.w - left), height));
                    a.erase(c, .init(0, below, all.w, @max(0, all.h - below)));
                },
                1 => {
                    a.erase(c, .init(0, 0, all.w, a.y));
                    a.erase(c, .init(0, a.y, left, height));
                },
                else => a.erase(c, all),
            }
            return;
        },
        'A' => a.y -= n *| height,
        'B' => a.y +|= n *| height,
        'C' => a.x += across,
        'D' => a.x -= across,
        'G' => a.x = margin + across - wide,
        'H', 'f' => {
            a.y = margin + (n - 1) *| height;
            a.x = margin + wide * @as(f32, @floatFromInt(@max(1, s.numbers[1]) - 1));
        },
        // Not from terminals: to an 80th of the width.
        'T' => a.x = right * @as(f32, @floatFromInt(first)) / 80,
        's' => a.saved = .{ .x = a.x, .y = a.y },
        'u' => {
            a.x = a.saved.x;
            a.y = a.saved.y;
        },
        else => return,
    }
    if (std.mem.indexOfScalar(u8, "ABHfu", command) != null) a.tallest = 0;
    a.returned = false;
    a.x = std.math.clamp(a.x, margin, @max(margin, right - margin));
    a.y = std.math.clamp(a.y, margin, @max(margin, size.h - height));
}

fn changeLook(a: *AnsiWidget, s: *const Sequence) void {
    const l = &a.look;
    const numbers = s.numbers[0..@min(s.count, s.numbers.len)];
    var i: usize = 0;
    while (i < numbers.len) : (i += 1) switch (numbers[i]) {
        0 => l.* = .{},
        1 => l.bold = true,
        3 => l.italic = true,
        4 => l.underline = true,
        7 => l.inverse = true,
        21, 22 => l.bold = false,
        23 => l.italic = false,
        24 => l.underline = false,
        27 => l.inverse = false,
        30...37 => |n| l.color = palette[n - 30],
        39 => l.color = null,
        40...47 => |n| l.background = palette[n - 40],
        49 => l.background = null,
        90...97 => |n| l.color = palette[n - 90 + 8],
        100...107 => |n| l.background = palette[n - 100 + 8],
        38, 48 => |which| {
            const rest = numbers[i + 1 ..];
            if (rest.len < 2) return;
            const color: Color = switch (rest[0]) {
                5 => indexed(rest[1]),
                2 => if (rest.len < 4) return else .rgb(byteOf(rest[1]), byteOf(rest[2]), byteOf(rest[3])),
                else => return,
            };
            i += if (rest[0] == 5) 2 else 4;
            if (which == 38) l.color = color else l.background = color;
        },
        else => {},
    };
}

fn byteOf(n: u16) u8 {
    return @intCast(@min(n, 255));
}

/// One of the 256 colors that terminals have.
fn indexed(n: u16) Color {
    if (n < 16) return palette[n];
    if (232 <= n) {
        const gray = byteOf(8 + (@min(n, 255) - 232) * 10);
        return .rgb(gray, gray, gray);
    }
    const levels = [6]u8{ 0, 95, 135, 175, 215, 255 };
    const i = n - 16;
    return .rgb(levels[i / 36], levels[i / 6 % 6], levels[i % 6]);
}
