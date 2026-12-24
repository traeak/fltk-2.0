// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows a page of simple HTML, such as the help of a program. It knows headings,
//! lists, tables, fonts, colors, links and images, but no style sheets.

const std = @import("std");
const bidi = @import("bidi.zig");
const line_break = @import("line_break.zig");
const app = @import("app.zig");
const html = @import("html.zig");
const label_text = @import("label.zig");
const images = @import("image.zig");
const MovingImage = @import("MovingImage.zig");
const Canvas = @import("Canvas.zig");
const Color = @import("color.zig").Color;
const Event = @import("event.zig").Event;
const Font = @import("fonts.zig").Font;
const Group = @import("Group.zig");
const ScrollArea = @import("ScrollArea.zig");
const Scrollbar = @import("Scrollbar.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const HelpView = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default, .text_font = .times, .color = .white, .box = &boxes.down.symbol };

/// Around the page.
const margin = 6;
const largest_page = 64 << 20;
const largest_picture = 32 << 20;

/// Gets the name of each page before it is loaded, without the "#" and what is
/// after it. Returns the name of the file to read, which may be another one, or
/// null if there is nothing left to do. Return null if the view was destroyed or
/// shows something else now.
pub const Follow = struct {
    function: *const fn (view: *HelpView, name: []const u8, data: ?*anyopaque) ?[]const u8,
    data: ?*anyopaque = null,
};

/// The part of one line that looks the same, one word or space.
const Piece = struct { x: f32, w: f32, start: usize, end: usize, run: usize, level: u8 = 0 };
const Line = struct {
    y: i32,
    h: i32,
    baseline: i32,
    /// In the text.
    start: usize,
    first: usize,
    last: usize,
};
const Shade = struct { r: Rectangle, color: Color, is_frame: bool = false };

/// What to scroll to when it is laid out.
const Wanted = union(enum) {
    /// This place in the text comes to the top.
    top: usize,
    /// This one is somewhere in the view.
    seen: usize,
};

group: Group,
area: ScrollArea,
/// The size to ask for, in characters.
columns: u16 = 64,
rows: u16 = 24,
link_color: Color = .rgb(0, 0, 0xcc),
follow: ?Follow = null,
/// Where the page came from, for links to others. Change it with load().
name: []u8 = &.{},
document: html.Document,
/// Of each byte of the text, if some of it is written from right to left. Odd ones are. At the
/// line break after a block it is that of the whole block.
levels: []u8 = &.{},
pictures: []Shown = &.{},
/// Where position() was before the last link or load(), for a way back.
previous_position: usize = 0,

lines: std.ArrayList(Line) = .empty,
pieces: std.ArrayList(Piece) = .empty,
shades: std.ArrayList(Shade) = .empty,
size: Widget.Size = .{ .w = 0, .h = 0 },
/// Counts how often the text was measured.
generation: u32 = 0,
is_measured: bool = false,
laid: struct { width: i32 = -1, font: Font = .times, size: f32 = 0 } = .{},
wanted: ?Wanted = null,
/// What find() has found.
found: [2]usize = .{ 0, 0 },
pushed_link: ?usize = null,

/// An image of the page, or nothing if it cannot be shown.
const Shown = struct {
    moving: MovingImage = .{},
    /// Where it was drawn last, if it could be seen then.
    place: ?Rectangle = null,
    has_moved: bool = false,

    pub fn image(s: *const Shown) ?images.Image {
        return s.moving.image();
    }
};

const vtable: Widget.VTable = .{
    .draw = draw,
    .handle = handle,
    .measure = measure,
    .layout = layout,
    .destroy = destroy,
    .prefers_focus = true,
};

/// Calls back when another page or place is shown.
pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*HelpView {
    const v = try app.gpa.create(HelpView);
    errdefer app.gpa.destroy(v);
    v.* = .{ .group = .init(&vtable, rect, label), .area = undefined, .document = try html.parse(app.gpa, "") };
    const w = &v.group.widget;
    v.group.resizable = .none;
    w.style = &default_style;
    w.flags = .{ .align_top = true, .tab_to_focus = true, .click_to_focus = true };
    {
        errdefer {
            v.group.deinit();
            v.document.deinit();
        }
        try v.area.init(&v.group);
        try parent.add(w);
    }
    return v;
}

fn from(w: *Widget) *HelpView {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const v = from(w);
    v.group.deinit();
    v.freePictures();
    v.document.deinit();
    app.gpa.free(v.levels);
    v.lines.deinit(app.gpa);
    v.pieces.deinit(app.gpa);
    v.shades.deinit(app.gpa);
    app.gpa.free(v.name);
    app.gpa.destroy(v);
}

fn freePictures(v: *HelpView) void {
    v.group.widget.removeTimeout();
    for (v.pictures) |*p| p.moving.deinit();
    app.gpa.free(v.pictures);
    v.pictures = &.{};
}

// The page

pub fn title(v: *const HelpView) []const u8 {
    return v.document.title;
}

/// Shows this HTML. Images and links are relative to the current directory. Does
/// not call back.
pub fn setText(v: *HelpView, source: []const u8) Error!void {
    try v.replacePage(source, "", "");
}

/// Shows this file. The name may have a "#" and the name of a place in the page
/// at its end. If the file cannot be read this shows a page that says so.
pub fn load(v: *HelpView, whole: []const u8) app.Error!void {
    // It may be from the page that is about to go.
    const copy = try app.gpa.dupe(u8, whole);
    defer app.gpa.free(copy);
    const file, const target = splitName(copy);
    const local = if (v.follow) |f| f.function(v, file, f.data) orelse return else file;
    const came_from = v.position();
    if (readPage(local)) |source| {
        defer app.gpa.free(source);
        try v.replacePage(source, file, local);
    } else |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        var page: std.ArrayList(u8) = .empty;
        defer page.deinit(app.gpa);
        try page.appendSlice(app.gpa, "<title>Error</title><h1>Error</h1><p>Cannot open \u{201c}");
        for (local) |c| switch (c) {
            '<' => try page.appendSlice(app.gpa, "&lt;"),
            '&' => try page.appendSlice(app.gpa, "&amp;"),
            else => try page.append(app.gpa, c),
        };
        try page.print(app.gpa, "\u{201d}: {s}.", .{reason(err)});
        try v.replacePage(page.items, file, "");
    }
    v.previous_position = came_from;
    if (0 < target.len) _ = v.showTarget(target);
    v.group.widget.doCallback();
}

fn reason(err: anyerror) []const u8 {
    return switch (err) {
        error.UnknownScheme => "nothing here can follow links of this kind",
        error.FileNotFound => "there is no such file",
        error.AccessDenied, error.PermissionDenied => "this is not permitted",
        error.IsDir => "this is a directory",
        error.StreamTooLong => "the file is too large",
        else => @errorName(err),
    };
}

fn splitName(whole: []const u8) struct { []const u8, []const u8 } {
    const i = std.mem.lastIndexOfScalar(u8, whole, '#') orelse return .{ whole, "" };
    return .{ whole[0..i], whole[i + 1 ..] };
}

/// "http" and so on. A single letter is a drive.
fn scheme(name: []const u8) ?[]const u8 {
    const i = std.mem.indexOfScalar(u8, name, ':') orelse return null;
    if (i < 2) return null;
    for (name[0..i]) |c| if (!std.ascii.isAlphanumeric(c) and c != '+' and c != '-' and c != '.') return null;
    return name[0..i];
}

/// What a link in this page leads to.
fn resolve(base: []const u8, link: []const u8) Error![]u8 {
    if (scheme(link) != null or base.len == 0) return app.gpa.dupe(u8, link);
    // Begins with the part that every page on the same computer has.
    const root = if (scheme(base)) |s| root: {
        const after = s.len + 1;
        if (!std.mem.startsWith(u8, base[after..], "//")) break :root after;
        break :root std.mem.indexOfScalarPos(u8, base, after + 2, '/') orelse base.len;
    } else 0;
    if (0 < link.len and link[0] == '/') return std.mem.concat(app.gpa, u8, &.{ base[0..root], link });
    if (scheme(base) == null and std.fs.path.isAbsolute(link)) return app.gpa.dupe(u8, link);
    const separators = if (std.fs.path.sep == '\\') "/\\" else "/";
    const end = if (std.mem.lastIndexOfAny(u8, base[root..], separators)) |i| root + i + 1 else root;
    const between = if (end == root and 0 < root) "/" else "";
    return std.mem.concat(app.gpa, u8, &.{ base[0..end], between, link });
}

/// The caller frees it.
fn read(name: []const u8, most: usize) ![]u8 {
    var path = name;
    if (scheme(name)) |s| {
        if (!std.ascii.eqlIgnoreCase(s, "file")) return error.UnknownScheme;
        path = name[s.len + 1 ..];
        if (std.mem.startsWith(u8, path, "//")) {
            path = path[2..];
            if (std.mem.startsWith(u8, path, "localhost/")) path = path["localhost".len..];
        }
    }
    const cwd = std.Io.Dir.cwd();
    return cwd.readFileAlloc(app.io, path, app.gpa, .limited(most)) catch |err| {
        if (err != error.FileNotFound or std.mem.indexOfScalar(u8, path, '%') == null) return err;
        // Such as "%20" for a space.
        const copy = try app.gpa.dupe(u8, path);
        defer app.gpa.free(copy);
        return cwd.readFileAlloc(app.io, std.Uri.percentDecodeInPlace(copy), app.gpa, .limited(most));
    };
}
fn readPage(name: []const u8) ![]u8 {
    return read(name, largest_page);
}

fn readPicture(name: []const u8) ?MovingImage {
    const bytes = read(name, largest_picture) catch return null;
    defer app.gpa.free(bytes);
    const size = images.sizeOf(bytes) orelse return null;
    if (size.isTooLarge()) return null;
    return MovingImage.init(bytes) catch null;
}

fn replacePage(v: *HelpView, source: []const u8, name: []const u8, local: []const u8) Error!void {
    var new = try html.parse(app.gpa, source);
    errdefer new.deinit();
    const kept = try app.gpa.dupe(u8, name);
    errdefer app.gpa.free(kept);
    const pictures = try app.gpa.alloc(Shown, new.images.len);
    errdefer app.gpa.free(pictures);
    @memset(pictures, .{});
    for (new.images, pictures) |image, *p| {
        const path = resolve(local, image.source) catch continue;
        defer app.gpa.free(path);
        if (readPicture(path)) |moving| p.moving = moving;
    }
    const levels = try levelsOf(&new);
    v.freePictures();
    v.document.deinit();
    app.gpa.free(v.name);
    app.gpa.free(v.levels);
    v.levels = levels;
    v.document = new;
    v.pictures = pictures;
    v.name = kept;
    v.previous_position = 0;
    v.found = .{ 0, 0 };
    v.pushed_link = null;
    v.laid.width = -1;
    v.is_measured = false;
    // They are about the old page.
    v.lines.clearRetainingCapacity();
    v.pieces.clearRetainingCapacity();
    v.shades.clearRetainingCapacity();
    v.area.x = 0;
    v.setPosition(0);
}

fn levelsOf(d: *const html.Document) Error![]u8 {
    if (!bidi.isNeeded(d.text) and !anyRtl(d.blocks)) return &.{};
    const levels = try app.gpa.alloc(u8, d.text.len);
    errdefer app.gpa.free(levels);
    @memset(levels, 0);
    try setLevels(d, d.blocks, levels);
    return levels;
}

fn anyRtl(blocks: []const html.Block) bool {
    return for (blocks) |b| {
        if (b.direction == .right_to_left) break true;
        if (b.kind == .table) for (b.kind.table.rows) |row| for (row.cells) |cell| if (anyRtl(cell.blocks)) return true;
    } else false;
}

fn setLevels(d: *const html.Document, blocks: []const html.Block, levels: []u8) Error!void {
    for (blocks) |b| switch (b.kind) {
        .rule => {},
        .table => |t| for (t.rows) |row| for (row.cells) |cell| try setLevels(d, cell.blocks, levels),
        .text => |t| {
            if (t.first == t.last) {
                if (t.marker) |m| levels[d.runs[m].end] = @intFromBool(b.direction == .right_to_left);
                continue;
            }
            const start = d.runs[t.first].start;
            const end = d.runs[t.last - 1].end;
            const p: bidi.Paragraph = try .init(app.gpa, d.text[start..end], b.direction);
            defer p.deinit(app.gpa);
            for (p.chars, 0..) |c, i| @memset(levels[start..end][c.at..if (i + 1 < p.chars.len) p.chars[i + 1].at else end - start], c.level);
            levels[end] = p.level;
        },
    };
}

// Places

/// The place in the text that is at the top.
pub fn position(v: *const HelpView) usize {
    if (v.wanted) |t| if (t == .top) return t.top;
    if (v.area.y <= 0) return 0;
    return for (v.lines.items) |l| {
        if (v.area.y < margin + l.y + l.h) break l.start;
    } else 0;
}

/// Brings this place to the top.
pub fn setPosition(v: *HelpView, at: usize) void {
    v.wanted = .{ .top = at };
    v.group.widget.relayout();
    v.group.widget.redraw();
}

/// Scrolls to the place that has this name in the page. False if there is none.
pub fn showTarget(v: *HelpView, name: []const u8) bool {
    const at = v.document.find(name) orelse return false;
    v.setPosition(at);
    return true;
}

/// Shows and marks the next place with this text. Returns where it ends, to go
/// on from there, or null. Small letters also find large ones.
pub fn find(v: *HelpView, text: []const u8, start: usize) ?usize {
    const all = v.document.text;
    v.group.widget.redraw();
    v.found = .{ 0, 0 };
    if (text.len == 0 or all.len <= start) return null;
    const at = std.ascii.findIgnoreCasePos(all, start, text) orelse return null;
    v.found = .{ at, at + text.len };
    v.wanted = .{ .seen = at };
    v.group.widget.relayout();
    return v.found[1];
}

/// The last one that begins there or before.
fn lineAt(v: *const HelpView, at: usize) ?Line {
    var best: ?Line = null;
    for (v.lines.items) |l| {
        if (at < l.start) break;
        best = l;
    }
    return best;
}

// Layout

fn fontOf(v: *const HelpView, look: html.Look) Font {
    var f: Font = switch (look.family) {
        .normal => v.laid.font,
        .sans => .helvetica,
        .serif => .times,
        .mono => .courier,
    };
    if (look.bold) f = f.bold();
    if (look.italic) f = f.italic();
    return f;
}
fn sizeOf(v: *const HelpView, look: html.Look) f32 {
    // The fixed one looks larger than the others.
    const factor: f32 = if (look.family == .mono) 0.9 else 1;
    return @max(4, @round(v.laid.size * look.size * factor));
}
fn textWidth(v: *const HelpView, look: html.Look, text: []const u8) Error!f32 {
    return app.fonts.width(v.fontOf(look), v.sizeOf(look), text);
}

const Token = struct {
    start: usize,
    end: usize,
    w: f32,
    kind: enum { word, space, image, line_break },
    /// Even if there is no space before it.
    may_begin: bool = false,
    level: u8 = 0,
};

/// Splits runs into words.
const Tokens = struct {
    v: *const HelpView,
    run: usize,
    last: usize,
    wraps: bool,
    at: usize = 0,

    fn next(t: *Tokens) Error!?Token {
        while (t.run < t.last) {
            const r = t.v.document.runs[t.run];
            const from_index = @max(t.at, r.start);
            if (r.is_break) {
                t.at = r.end;
                return .{ .start = r.start, .end = r.end, .w = 0, .kind = .line_break };
            }
            if (r.image) |i| {
                t.at = r.end;
                const w: f32 = if (t.v.pictures[i].image()) |p| @floatFromInt(p.width) else if (r.start < r.end)
                    try t.v.textWidth(r.look, t.v.document.text[r.start..r.end]) + 8
                else
                    0;
                return .{ .start = r.start, .end = r.end, .w = w, .kind = .image };
            }
            if (r.end <= from_index) {
                t.run += 1;
                continue;
            }
            const text = t.v.document.text[from_index..r.end];
            const is_space = text[0] == ' ';
            const all = t.v.document.text;
            const levels: []const u8 = if (0 < t.v.levels.len) t.v.levels[from_index..r.end] else &.{};
            const level = if (0 < levels.len) levels[0] else 0;
            // In only one direction, but that does not make it the end of a word.
            const same = if (0 < levels.len) std.mem.indexOfNone(u8, levels, &.{level}) orelse text.len else text.len;
            const n = @min(same, if (!t.wraps) text.len else if (is_space) 1 else for (1..same) |i| {
                if (text[i] == ' ' or line_break.allowed(all, from_index + i)) break i;
            } else text.len);
            t.at = from_index + n;
            return .{ .start = from_index, .end = t.at, .w = try t.v.textWidth(r.look, text[0..n]), .kind = if (is_space and t.wraps) .space else .word, .may_begin = t.wraps and line_break.allowed(all, from_index), .level = level };
        }
        return null;
    }

    /// Images and line breaks end their run, whether or not they have a text.
    fn took(t: *Tokens, token: Token) void {
        if (token.kind == .image or token.kind == .line_break) t.run += 1;
    }
};

const Widths = struct {
    least: f32 = 0,
    most: f32 = 0,
};

/// How wide this has to be, and how wide it is without breaking lines.
fn widths(v: *HelpView, blocks: []const html.Block) Error!Widths {
    var out: Widths = .{};
    for (blocks) |b| {
        const indent = b.indent * v.laid.size;
        var one: Widths = .{};
        switch (b.kind) {
            .rule => {},
            .table => |t| {
                try v.measureTable(t);
                for (t.least, t.most) |least, most| {
                    one.least += least;
                    one.most += most;
                }
                if (t.width) |wanted| if (wanted == .pixels) {
                    one.most = @max(one.least, @as(f32, @floatFromInt(wanted.pixels)));
                };
            },
            .text => |t| {
                var tokens: Tokens = .{ .v = v, .run = t.first, .last = t.last, .wraps = t.wraps };
                var word: f32 = 0;
                var line: f32 = 0;
                while (try tokens.next()) |token| {
                    tokens.took(token);
                    line += token.w;
                    if (token.may_begin) word = 0;
                    switch (token.kind) {
                        .word => word += token.w,
                        .image => {
                            one.least = @max(one.least, token.w);
                            word = 0;
                        },
                        .space => word = 0,
                        .line_break => {
                            word = 0;
                            line = 0;
                        },
                    }
                    one.least = @max(one.least, word);
                    one.most = @max(one.most, line);
                }
            },
        }
        out.least = @max(out.least, one.least + indent);
        out.most = @max(out.most, one.most + indent);
    }
    // Such that rounding breaks no line.
    return .{ .least = @ceil(out.least) + 1, .most = @ceil(out.most) + 1 };
}

/// Between the edge of a cell and its content.
fn inset(t: *const html.Table) f32 {
    return @floatFromInt(@as(u32, t.padding) + @intFromBool(0 < t.border));
}

fn measureTable(v: *HelpView, t: *html.Table) Error!void {
    if (t.measured == v.generation) return;
    t.measured = v.generation;
    @memset(t.least, 0);
    @memset(t.most, 0);
    // First those in one column.
    for ([_]bool{ false, true }) |wide| for (t.rows) |row| {
        var first: usize = 0;
        for (row.cells) |cell| {
            defer first += cell.span;
            if ((1 < cell.span) != wide) continue;
            var w = try v.widths(cell.blocks);
            w.least += 2 * inset(t);
            w.most += 2 * inset(t);
            if (cell.width) |wanted| if (wanted == .pixels) {
                w.most = @max(w.least, @as(f32, @floatFromInt(wanted.pixels)));
            };
            for ([_][]f32{ t.least, t.most }, [_]f32{ w.least, w.most }) |all, needed| {
                var sum: f32 = 0;
                for (all[first..][0..cell.span]) |c| sum += c;
                const more = @max(0, needed - sum) / @as(f32, @floatFromInt(cell.span));
                for (all[first..][0..cell.span]) |*c| c.* += more;
            }
        }
    };
    for (t.least, t.most) |least, *most| most.* = @max(most.*, least);
}

fn reflow(v: *HelpView, width: i32) Error!void {
    v.lines.clearRetainingCapacity();
    v.pieces.clearRetainingCapacity();
    v.shades.clearRetainingCapacity();
    v.size = .{ .w = 0, .h = 0 };
    if (!v.is_measured) v.generation +%= 1;
    v.is_measured = true;
    v.laid.width = width;
    const bottom = try v.place(v.document.blocks, 0, 0, @floatFromInt(@max(1, width - 2 * margin)));
    v.size.w += 2 * margin;
    v.size.h = bottom + 2 * margin;
}

fn pixels(x: f32) i32 {
    return @intFromFloat(@round(std.math.clamp(x, -1e6, 1e6)));
}

/// Returns where it ends.
fn place(v: *HelpView, blocks: []const html.Block, x: f32, top: i32, width: f32) Error!i32 {
    var y = top;
    for (blocks, 0..) |b, i| {
        if (0 < i) y += pixels(b.before * v.laid.size);
        const indent = b.indent * v.laid.size;
        const left = x + indent;
        const room = @max(1, width - indent);
        switch (b.kind) {
            .rule => {
                try v.shades.append(app.gpa, .{ .r = .init(pixels(left), y, pixels(room), 1), .color = .gray50 });
                y += 1;
            },
            .table => |t| y = try v.placeTable(t, b.alignment, left, y, room),
            .text => y = try v.placeText(b, left, y, room),
        }
    }
    return y;
}

fn placeTable(v: *HelpView, t: *html.Table, alignment: ?html.Align, x: f32, top: i32, width: f32) Error!i32 {
    try v.measureTable(t);
    const border: f32 = @floatFromInt(t.border);
    var least: f32 = 0;
    var most: f32 = 0;
    for (t.least, t.most) |a, b| {
        least += a;
        most += b;
    }
    // One more for the line at the right.
    const room = width - 2 * border - 1;
    const total = if (t.width) |wanted| @max(least, switch (wanted) {
        .pixels => |n| @as(f32, @floatFromInt(n)) - 2 * border,
        .percent => |n| room * @as(f32, @floatFromInt(n)) / 100,
    }) else @max(least, @min(most, room));

    const ends = try app.gpa.alloc(f32, t.columns);
    defer app.gpa.free(ends);
    var end: f32 = 0;
    for (ends, t.least, t.most) |*e, a, b| {
        end += if (most <= total)
            b + (total - most) * (if (0 < most) b / most else 0)
        else
            a + (b - a) * (total - least) / (most - least);
        e.* = end;
    }
    const left = x + border + switch (alignment orelse .left) {
        .left => 0,
        .center => @max(0, (room - total) / 2),
        .right => @max(0, room - total),
    };
    const right = pixels(left + total);
    const shade = v.shades.items.len;
    if (t.color) |c| try v.shades.append(app.gpa, .{ .r = .{}, .color = c });
    var y = top + t.border;
    for (t.rows) |row| {
        const row_shade = v.shades.items.len;
        if (row.color) |c| try v.shades.append(app.gpa, .{ .r = .{}, .color = c });
        for (row.cells) |cell| if (cell.color) |c| try v.shades.append(app.gpa, .{ .r = .{}, .color = c });
        var bottom = y;
        var first: usize = 0;
        for (row.cells) |cell| {
            const from_x = left + if (0 < first) ends[first - 1] else 0;
            const to_x = left + ends[first + cell.span - 1];
            const in = inset(t);
            const cell_bottom = try v.place(cell.blocks, from_x + in, y + pixels(in), @max(1, to_x - from_x - 2 * in));
            bottom = @max(bottom, cell_bottom + pixels(in));
            first += cell.span;
        }
        // Now it is known how high they are.
        var next_shade = row_shade;
        if (row.color != null) {
            v.shades.items[next_shade].r = .init(pixels(left), y, right - pixels(left), bottom - y);
            next_shade += 1;
        }
        first = 0;
        for (row.cells) |cell| {
            const from_x = pixels(left + if (0 < first) ends[first - 1] else 0);
            const r: Rectangle = .init(from_x, y, pixels(left + ends[first + cell.span - 1]) - from_x, bottom - y);
            first += cell.span;
            if (cell.color != null) {
                v.shades.items[next_shade].r = r;
                next_shade += 1;
            }
            // Neighbors share a line.
            if (0 < t.border) try v.shades.append(app.gpa, .{ .r = .init(r.x, r.y, r.w + 1, r.h + 1), .color = .gray50, .is_frame = true });
        }
        y = bottom;
    }
    const all: Rectangle = .init(pixels(left) - t.border, top, right - pixels(left) + 2 * t.border, y + t.border - top);
    if (t.color != null) v.shades.items[shade].r = all;
    var i: i32 = 0;
    while (i < t.border) : (i += 1) {
        try v.shades.append(app.gpa, .{ .r = .init(all.x + i, all.y + i, all.w - 2 * i + 1, all.h - 2 * i + 1), .color = .gray50, .is_frame = true });
    }
    v.size.w = @max(v.size.w, all.right() + 1);
    return all.bottom() + 1;
}

fn placeText(v: *HelpView, b: html.Block, indented: f32, top: i32, width: f32) Error!i32 {
    const t = b.kind.text;
    const runs = v.document.runs;
    const end = if (t.first < t.last) runs[t.last - 1].end else if (t.marker) |m| runs[m].end else 0;
    const is_rtl = 0 < v.levels.len and v.levels[end] & 1 != 0;
    const alignment: html.Align = b.alignment orelse if (is_rtl) .right else .left;
    // What is left free is at the other side.
    const left = if (is_rtl) indented - b.indent * v.laid.size else indented;
    var y = top;
    var first = v.pieces.items.len;
    if (t.marker) |m| {
        const r = runs[m];
        const w = try v.textWidth(r.look, v.document.text[r.start..r.end]);
        try v.pieces.append(app.gpa, .{ .x = -w - 0.4 * v.laid.size, .w = w, .start = r.start, .end = r.end, .run = m });
        if (is_rtl) v.pieces.items[first].x = width + 0.4 * v.laid.size;
    }
    var x: f32 = 0;
    // The last piece that a new line may begin with.
    var may_break: usize = first;
    var tokens: Tokens = .{ .v = v, .run = t.first, .last = t.last, .wraps = t.wraps };
    while (try tokens.next()) |token| {
        const run = tokens.run;
        tokens.took(token);
        if (token.kind == .line_break) {
            y = try v.endLine(alignment, is_rtl, t.marker, left, y, width, first, v.pieces.items.len, runs[run]);
            first = v.pieces.items.len;
            may_break = first;
            x = 0;
            continue;
        }
        if (token.kind == .image or (token.may_begin and 0 < x)) may_break = v.pieces.items.len;
        if (token.kind != .space and t.wraps and width < x + token.w and first < may_break) {
            const from_x = if (may_break < v.pieces.items.len) v.pieces.items[may_break].x else x;
            y = try v.endLine(alignment, is_rtl, t.marker, left, y, width, first, may_break, runs[run]);
            for (v.pieces.items[may_break..]) |*p| p.x -= from_x;
            x -= from_x;
            first = may_break;
        }
        try v.pieces.append(app.gpa, .{ .x = x, .w = token.w, .start = token.start, .end = token.end, .run = run, .level = token.level });
        x += token.w;
        if (token.kind != .word) may_break = v.pieces.items.len;
    }
    if (first < v.pieces.items.len) y = try v.endLine(alignment, is_rtl, t.marker, left, y, width, first, v.pieces.items.len, runs[v.pieces.items[first].run]);
    return y;
}

/// An empty line is as high as text that looks like the given run.
fn endLine(v: *HelpView, alignment: html.Align, is_rtl: bool, marker: ?usize, left: f32, y: i32, width: f32, first: usize, last: usize, like: html.Run) Error!i32 {
    const all = v.pieces.items[first..last];
    // The bullet or number stays beside the text.
    const line = if (0 < all.len and marker == all[0].run) all[1..] else all;
    try v.putInOrder(line, is_rtl);
    var ascent: i32 = 0;
    var descent: i32 = 0;
    var end: f32 = 0;
    var known: ?usize = null;
    if (all.len == 0) ascent, descent = try v.heights(like);
    for (all) |p| {
        const r = v.document.runs[p.run];
        if (known != p.run) {
            known = p.run;
            const up, const down = if (r.image != null and v.pictures[r.image.?].image() != null)
                .{ @as(i32, @intCast(v.pictures[r.image.?].image().?.height)), 0 }
            else
                try v.heights(r);
            ascent = @max(ascent, up);
            descent = @max(descent, down);
        }
        // Spaces at the end do not count.
        if (r.image != null or !std.mem.eql(u8, v.document.text[p.start..p.end], " ")) end = @max(end, if (marker == p.run) 0 else p.x + p.w);
    }
    const by = left + switch (alignment) {
        .left => 0,
        .center => @max(0, (width - end) / 2),
        .right => @max(0, width - end),
    };
    for (line) |*p| p.x += by;
    if (line.len < all.len) all[0].x += left;
    v.size.w = @max(v.size.w, pixels(@ceil(by + end)));
    try v.lines.append(app.gpa, .{
        .y = y,
        .h = ascent + descent,
        .baseline = y + ascent,
        .start = if (0 < all.len) all[0].start else like.start,
        .first = first,
        .last = last,
    });
    return y + ascent + descent;
}

/// Puts the pieces of a line in the order of the screen. The list stays in that of the text.
fn putInOrder(v: *HelpView, line: []Piece, is_rtl: bool) Error!void {
    if (v.levels.len == 0) return;
    // The spaces at the end go over the edge.
    var n = line.len;
    while (0 < n and std.mem.eql(u8, v.document.text[line[n - 1].start..line[n - 1].end], " ")) n -= 1;
    const levels = try app.gpa.alloc(u8, n);
    defer app.gpa.free(levels);
    const order = try app.gpa.alloc(u32, n);
    defer app.gpa.free(order);
    for (line[0..n], levels) |p, *level| level.* = p.level;
    bidi.order(levels, order);
    var x: f32 = 0;
    for (order) |i| {
        line[i].x = x;
        x += line[i].w;
    }
    var before: f32 = 0;
    for (line[n..]) |*p| {
        before += p.w;
        p.x = if (is_rtl) -before else x;
        if (!is_rtl) x += p.w;
    }
}

fn heights(v: *const HelpView, r: html.Run) Error!struct { i32, i32 } {
    const m = try app.fonts.metrics(v.fontOf(r.look), v.sizeOf(r.look));
    return .{ @intFromFloat(@ceil(m.ascent)), @intFromFloat(@ceil(m.descent) + 1) };
}

fn measure(w: *const Widget) Error!Widget.Size {
    const v = from(@constCast(w));
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    const font = w.style.get(.text_font);
    const size = w.style.get(.text_size);
    const wide = try app.fonts.advance(font, size, '0') * @as(f32, @floatFromInt(v.columns));
    const m = try app.fonts.metrics(font, size);
    const high = @as(i32, @intFromFloat(@ceil(m.ascent) + @ceil(m.descent) + 1)) * v.rows;
    return .{
        .w = @as(i32, @intFromFloat(@ceil(wide))) + 2 * margin + Scrollbar.thickness + 1000 - inside.w,
        .h = high + 2 * margin + 1000 - inside.h,
    };
}

fn layout(w: *Widget) Error!void {
    const v = from(w);
    try Widget.layoutDefault(w);
    const font = w.style.get(.text_font);
    const size = w.style.get(.text_size);
    if (font != v.laid.font or size != v.laid.size) {
        // The place at the top stays there.
        // Not in one step, because position() looks at `wanted`.
        const top = v.position();
        if (v.wanted == null) v.wanted = .{ .top = top };
        v.laid = .{ .font = font, .size = size };
        v.is_measured = false;
        v.area.setLine(@intFromFloat(@max(8, size * 1.3)));
    }
    const r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    if (r.isEmpty()) return v.group.layoutChildren();
    const at_top = v.position();
    // A bar that appears leaves less room for the text.
    for (0..3) |_| {
        v.area.arrange(r, v.size);
        if (v.area.view.w == v.laid.width) break;
        if (v.wanted == null) v.wanted = .{ .top = at_top };
        try v.reflow(v.area.view.w);
    }
    if (v.wanted) |t| {
        v.wanted = null;
        w.redraw();
        switch (t) {
            .top => |at| v.area.y = if (at == 0) 0 else if (v.lineAt(at)) |l| margin + l.y else 0,
            .seen => |at| if (v.lineAt(at)) |l| {
                const view = v.area.view;
                if (margin + l.y < v.area.y or v.area.y + view.h < margin + l.y + l.h) v.area.y = margin + l.y - @divTrunc(view.h, 3);
                for (v.pieces.items[l.first..l.last]) |p| if (p.start <= at and at < p.end) {
                    const x = margin + pixels(p.x);
                    if (x < v.area.x or v.area.x + view.w < x + pixels(p.w)) v.area.x = x - @divTrunc(view.w, 3);
                };
            },
        }
    }
    v.area.arrange(r, v.size);
    try v.group.layoutChildren();
}

// Appearance

fn draw(w: *Widget, c: *Canvas) Error!void {
    const v = from(w);
    const all = w.damage.all or w.damage.expose;
    w.flags.highlight = false;
    if (w.damage.own()) {
        var other = w.damage;
        other.value = false;
        if (all) try w.drawBox(c);
        if (other.own()) {
            for (v.pictures) |*p| p.place = null;
            try v.drawPage(c);
        } else for (v.pictures) |*p| if (p.has_moved) if (p.place) |at| {
            // With what is behind it.
            try c.pushClip(at);
            defer c.popClip();
            try v.drawPage(c);
        };
        for (v.pictures) |*p| p.has_moved = false;
        try v.waitForNext();
    }
    try v.area.draw(c, all);
}

/// For the next frame of a picture that can be seen.
fn waitForNext(v: *HelpView) Error!void {
    const w = &v.group.widget;
    var soonest: ?i96 = null;
    for (v.pictures) |*p| if (p.place != null) if (p.moving.untilNext()) |left| {
        soonest = @min(left, soonest orelse left);
    };
    w.removeTimeout();
    if (soonest) |left| try w.addTimeout(@as(f64, @floatFromInt(left)) / std.time.ns_per_s);
}

fn movePictures(v: *HelpView) Error!void {
    var has_moved = false;
    for (v.pictures) |*p| if (p.place != null and p.moving.isDue() and try p.moving.goOn()) {
        p.has_moved = true;
        has_moved = true;
    };
    if (has_moved) v.group.widget.redrawFor(.{ .value = true }) else try v.waitForNext();
}

fn drawPage(v: *HelpView, c: *Canvas) Error!void {
    const w = &v.group.widget;
    const d = &v.document;
    const view = v.area.view;
    if (view.isEmpty()) return;
    try c.pushClip(view);
    defer c.popClip();
    const behind = d.background orelse w.style.get(.color);
    c.color = behind;
    c.fillRect(view);
    const dx = view.x + margin - v.area.x;
    const dy = view.y + margin - v.area.y;
    for (v.shades.items) |s| {
        const r: Rectangle = .init(s.r.x + dx, s.r.y + dy, s.r.w, s.r.h);
        if (r.intersect(view).isEmpty()) continue;
        c.color = s.color;
        if (s.is_frame) c.strokeRect(r) else c.fillRect(r);
    }
    const text_color = d.color orelse w.style.get(.text_color).contrast(behind);
    const link_color = d.link_color orelse v.link_color;
    const marked = w.style.get(.selection_color);
    const marked_text = w.style.get(.selection_text_color).contrast(marked);
    for (v.lines.items) |l| {
        if (l.y + l.h + dy <= view.y or view.bottom() <= l.y + dy) continue;
        // Letters may be a bit higher than their line.
        if (!c.isVisible(.init(view.x, l.y + dy - 8, view.w, l.h + 16))) continue;
        for (v.pieces.items[l.first..l.last]) |p| {
            const r = d.runs[p.run];
            const x = p.x + @as(f32, @floatFromInt(dx));
            const left = pixels(x);
            const right = pixels(x + p.w);
            if (right <= view.x or view.right() <= left) continue;
            if (r.image) |i| if (v.pictures[i].image()) |picture| {
                const at: Rectangle = .init(left, l.baseline + dy - @as(i32, @intCast(picture.height)), @intCast(picture.width), @intCast(picture.height));
                v.pictures[i].place = at;
                c.drawImageIn(picture.rgba, picture.width, at);
                continue;
            };
            c.font = v.fontOf(r.look);
            c.size = v.sizeOf(r.look);
            const line = l.baseline + dy;
            const y: f32 = @floatFromInt(line);
            const color = r.look.color orelse if (r.link != null) link_color else text_color;
            c.color = color;
            if (r.image != null) {
                // This stands for an image that cannot be shown.
                if (p.end == p.start) continue;
                const up, const down = try v.heights(r);
                try c.drawTextLine(d.text[p.start..p.end], x + 4, y);
                c.color = .gray50;
                c.strokeRect(.init(left, line - up, right - left, up + down));
                continue;
            }
            const text = d.text[p.start..p.end];
            const is_rtl = p.level & 1 != 0;
            try c.drawPart(text, 0, text.len, x, y, is_rtl);
            const is_last_space = p.end == v.pieces.items[l.last - 1].end and d.text[p.start] == ' ' and p.end == p.start + 1;
            if ((r.link != null or r.look.underline) and !is_last_space) c.fillRect(.init(left, line + 1, right - left, 1));
            // What was found, on top of that.
            const from_index = @max(p.start, v.found[0]);
            const to_index = @min(p.end, v.found[1]);
            if (to_index <= from_index) continue;
            var before = x;
            var after = x;
            var at = p.start;
            while (at < to_index) {
                var i = at - p.start;
                after += try c.fonts.widthAt(c.font, c.size, text, &i);
                at = p.start + i;
                if (at <= from_index) before = after;
            }
            if (is_rtl) before, after = .{ 2 * x + p.w - after, 2 * x + p.w - before };
            c.color = marked;
            c.fillRect(.init(pixels(before), l.y + dy, pixels(after) - pixels(before), l.h));
            c.color = marked_text;
            try c.drawPart(text, from_index - p.start, to_index - p.start, before, y, is_rtl);
        }
    }
}

// Events

fn linkAtMouse(v: *const HelpView) ?usize {
    const view = v.area.view;
    if (!Widget.eventInside(view)) return null;
    const x: f32 = @floatFromInt(app.current.x - view.x - margin + v.area.x);
    const y = app.current.y - view.y - margin + v.area.y;
    for (v.lines.items) |l| {
        if (y < l.y or l.y + l.h <= y) continue;
        for (v.pieces.items[l.first..l.last]) |p| {
            if (p.x <= x and x < p.x + p.w) return v.document.runs[p.run].link orelse continue;
        }
    }
    return null;
}

fn handle(w: *Widget, e: Event) bool {
    const v = from(w);
    switch (e) {
        .focus, .unfocus, .focus_change => return true,
        .enter, .move => {
            const on_bar = v.area.send(e);
            w.setCursor(if (!on_bar and v.linkAtMouse() != null) .hand else null);
            return on_bar or Widget.handleDefault(w, e);
        },
        .leave => {
            w.setCursor(null);
            return Widget.handleDefault(w, e);
        },
        .mouse_wheel => return v.area.send(e) or v.area.turn(app.current.dx, app.current.dy),
        .push => {
            if (w.isPushed()) return true;
            if (v.area.send(e)) return true;
            v.pushed_link = if (app.current.button == .left) v.linkAtMouse() else null;
            return true;
        },
        .drag => return true,
        .release => {
            if (w.isPushed()) return true;
            const link = v.pushed_link orelse return true;
            v.pushed_link = null;
            // This may call back, so nothing comes after it.
            if (v.linkAtMouse() == link) v.goTo(link) catch |err| app.fail(err);
            return true;
        },
        .key => return v.handleKey(),
        .timeout => {
            v.movePictures() catch |err| app.fail(err);
            return true;
        },
        .show, .hide, .activate, .deactivate => return Group.handleWidget(w, e),
        else => return Widget.handleDefault(w, e),
    }
}

fn goTo(v: *HelpView, link: usize) app.Error!void {
    const href = v.document.links[link];
    const file, const target = splitName(href);
    const whole = if (0 < file.len) try resolve(v.name, href) else null;
    defer if (whole) |n| app.gpa.free(n);
    if (whole) |n| if (!std.mem.eql(u8, splitName(n)[0], v.name)) return v.load(n);
    // In the same page.
    const came_from = v.position();
    if (target.len == 0) v.setPosition(0) else if (!v.showTarget(target)) return;
    v.previous_position = came_from;
    v.group.widget.doCallback();
}

fn handleKey(v: *HelpView) bool {
    const m = app.current.modifiers;
    if (m.alt or m.meta) return false;
    const a = &v.area;
    const line = v.laid.size * 1.3;
    const page: f64 = @floatFromInt(@max(10, a.view.h - pixels(line)));
    switch (app.current.key) {
        .up => a.scrollBy(0, -line),
        .down => a.scrollBy(0, line),
        .left => a.scrollBy(-line, 0),
        .right => a.scrollBy(line, 0),
        .page_up, .backspace => a.scrollBy(0, -page),
        .page_down => a.scrollBy(0, page),
        .space => a.scrollBy(0, if (m.shift) -page else page),
        .home => a.scrollTo(a.x, 0),
        .end => a.scrollTo(a.x, @max(0, a.content.h - a.view.h)),
        else => return false,
    }
    return true;
}

test resolve {
    app.gpa = std.testing.allocator;
    const cases = [_][3][]const u8{
        .{ "doc/index.html", "a.html#x", "doc/a.html#x" },         .{ "index.html", "a.html", "a.html" },
        .{ "", "a.html", "a.html" },                               .{ "/doc/index.html", "/b", "/b" },
        .{ "http://h/a/b.html", "c.html", "http://h/a/c.html" },   .{ "http://h/a/b.html", "/c", "http://h/c" },
        .{ "http://h", "c", "http://h/c" },                        .{ "a/b", "mailto:x@y", "mailto:x@y" },
        .{ "file:/doc/index.html", "a.html", "file:/doc/a.html" }, .{ "a/b", "../c", "a/../c" },
    };
    for (cases) |c| {
        const got = try resolve(c[0], c[1]);
        defer app.gpa.free(got);
        try std.testing.expectEqualStrings(c[2], got);
    }
}
