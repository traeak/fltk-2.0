// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows the beginning of a text file or a small version of a picture, and
//! what is known about the file.

const std = @import("std");
const app = @import("app.zig");
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const Event = @import("event.zig").Event;
const MovingImage = @import("MovingImage.zig");
const Picture = @import("Picture.zig");
const files = @import("files.zig");
const label_text = @import("label.zig");
const images = @import("image.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const FilePreview = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default, .text_font = .courier, .text_size = 10 };

const text_size = 4096;
const largest_picture = 32 << 20;

widget: Widget,
/// Ours. Null if there is nothing that could be dragged.
path: ?[]const u8 = null,
buffer: [text_size]u8 = undefined,
text: []const u8 = "",
picture: MovingImage = .{},
is_waiting: bool = false,
info_buffer: [120]u8 = undefined,
info: []const u8 = "",

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy };

pub fn create(parent: *Group, rect: Rectangle) Error!*FilePreview {
    const p = try app.gpa.create(FilePreview);
    p.* = .{ .widget = .{ .vtable = &vtable, .rect = rect, .style = &default_style } };
    errdefer p.widget.destroy();
    try parent.add(&p.widget);
    return p;
}

fn from(w: *Widget) *FilePreview {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const p = from(w);
    p.picture.deinit();
    if (p.path) |old| app.gpa.free(old);
    w.deinit();
    app.gpa.destroy(p);
}

fn measure(_: *const Widget) Error!Widget.Size {
    return .{ .w = 170, .h = 170 };
}

/// Null for nothing. Does not care if the file cannot be read.
/// The user can drag it to other widgets and programs.
pub fn setFile(p: *FilePreview, path: ?[]const u8) Error!void {
    const copied = if (path) |name| try app.gpa.dupe(u8, name) else null;
    if (p.path) |old| app.gpa.free(old);
    p.path = null;
    defer if (p.path == null) if (copied) |c| app.gpa.free(c);
    p.picture.deinit();
    p.is_waiting = false;
    p.widget.removeTimeout();
    p.text = "";
    p.info = "";
    p.widget.redraw();
    const name = copied orelse return;
    const cwd = std.Io.Dir.cwd();
    const s = cwd.statFile(app.io, name, .{}) catch return;
    if (s.kind == .file or s.kind == .directory) p.path = name;
    // Reading from others might wait forever.
    if (s.kind != .file) return;
    var size_buffer: [16]u8 = undefined;
    const size = files.writeSize(&size_buffer, s.size);

    const start = cwd.readFile(app.io, name, &p.buffer) catch {
        p.info = "Cannot be read";
        return;
    };
    if (images.formatOf(start) != null and s.size <= largest_picture) picture: {
        const bytes = cwd.readFileAlloc(app.io, name, app.gpa, .limited(largest_picture)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => break :picture,
        };
        defer app.gpa.free(bytes);
        const claimed = images.sizeOf(bytes) orelse break :picture;
        if (claimed.isTooLarge()) break :picture;
        p.picture = MovingImage.init(bytes) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => break :picture,
        };
        const image = p.picture.image().?;
        p.info = std.fmt.bufPrint(&p.info_buffer, "{d} x {d}, {s}", .{ image.width, image.height, size }) catch "";
        return;
    }
    p.info = std.fmt.bufPrint(&p.info_buffer, "{s}", .{size}) catch "";
    p.text = plainText(start);
}

/// Nothing if it is not text. The last character may be cut in half.
fn plainText(bytes: []const u8) []const u8 {
    var i: usize = 0;
    while (i < bytes.len) {
        const c = bytes[i];
        if (c < ' ' and std.mem.indexOfScalar(u8, "\n\r\t\x0c\x1b", c) == null) return "";
        const n = std.unicode.utf8ByteSequenceLength(c) catch return "";
        if (bytes.len < i + n) break;
        _ = std.unicode.utf8Decode(bytes[i..][0..n]) catch return "";
        i += n;
    }
    return bytes[0..i];
}

fn handle(w: *Widget, e: Event) bool {
    const p = from(w);
    if (p.path) |path| switch (e) {
        .push => return true,
        .drag => {
            if (!app.current.is_click) app.startDragFiles(w, &.{path}) catch |err| app.fail(err);
            return true;
        },
        else => {},
    };
    if (e != .timeout) return Widget.handleDefault(w, e);
    p.is_waiting = false;
    if (p.picture.goOn() catch |err| {
        app.fail(err);
        return true;
    }) w.redraw();
    return true;
}

fn draw(w: *Widget, c: *Canvas) Error!void {
    const p = from(w);
    w.flags.highlight = false;
    try w.drawBox(c);
    var r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h)).inset(3);
    if (r.w <= 0 or r.h <= 0) return;
    try c.pushClip(r);
    defer c.popClip();
    c.setStyle(w.style, .{});
    if (0 < p.info.len) {
        const line: i32 = @intFromFloat(w.style.get(.label_size) + w.style.get(.leading));
        c.font = w.style.get(.label_font);
        c.size = w.style.get(.label_size);
        try label_text.drawText(c, p.info, .init(r.x, r.bottom() - line, r.w, line), .{ .raw_label = true });
        r.h -= line + 3;
    }
    if (p.picture.image()) |image| {
        try Picture.drawIn(c, image, r);
        if (p.is_waiting) return;
        const left = p.picture.untilNext() orelse return;
        p.is_waiting = true;
        return w.addTimeout(@as(f64, @floatFromInt(left)) / std.time.ns_per_s);
    }
    c.font = w.style.get(.text_font);
    c.size = w.style.get(.text_size);
    var y = r.y;
    const line: i32 = @intFromFloat(c.size + 2);
    var lines = std.mem.splitScalar(u8, p.text, '\n');
    // One by one, as there is only room for some of them.
    while (lines.next()) |text| : (y += line) {
        if (r.bottom() < y + line) break;
        try label_text.drawText(c, std.mem.trimEnd(u8, text, "\r"), .init(r.x, y, r.w, line), .{ .raw_label = true, .align_left = true });
    }
}
