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
buffer: [text_size]u8 = undefined,
text: []const u8 = "",
picture: ?images.Image = null,
info_buffer: [120]u8 = undefined,
info: []const u8 = "",

const vtable: Widget.VTable = .{ .draw = draw, .measure = measure, .destroy = destroy };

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
    if (p.picture) |i| i.deinit(app.gpa);
    w.deinit();
    app.gpa.destroy(p);
}

fn measure(_: *const Widget) Error!Widget.Size {
    return .{ .w = 170, .h = 170 };
}

/// Null for nothing. Does not care if the file cannot be read.
pub fn setFile(p: *FilePreview, path: ?[]const u8) Error!void {
    if (p.picture) |i| i.deinit(app.gpa);
    p.picture = null;
    p.text = "";
    p.info = "";
    p.widget.redraw();
    const name = path orelse return;
    const cwd = std.Io.Dir.cwd();
    const s = cwd.statFile(app.io, name, .{}) catch return;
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
        const image = images.decode(app.gpa, bytes) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => break :picture,
        };
        p.picture = image;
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
        if (i + n > bytes.len) break;
        _ = std.unicode.utf8Decode(bytes[i..][0..n]) catch return "";
        i += n;
    }
    return bytes[0..i];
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
    if (p.info.len > 0) {
        const line: i32 = @intFromFloat(w.style.get(.label_size) + w.style.get(.leading));
        c.font = w.style.get(.label_font);
        c.size = w.style.get(.label_size);
        try label_text.drawText(c, p.info, .init(r.x, r.bottom() - line, r.w, line), .{ .raw_label = true });
        r.h -= line + 3;
    }
    if (p.picture) |image| return drawSmall(c, image, r);
    c.font = w.style.get(.text_font);
    c.size = w.style.get(.text_size);
    var y = r.y;
    const line: i32 = @intFromFloat(c.size + 2);
    var lines = std.mem.splitScalar(u8, p.text, '\n');
    // One by one, as there is only room for some of them.
    while (lines.next()) |text| : (y += line) {
        if (y + line > r.bottom()) break;
        try label_text.drawText(c, std.mem.trimEnd(u8, text, "\r"), .init(r.x, y, r.w, line), .{ .raw_label = true, .align_left = true });
    }
}

/// Never larger than it is.
fn drawSmall(c: *Canvas, image: images.Image, r: Rectangle) Error!void {
    const iw: i64 = image.width;
    const ih: i64 = image.height;
    if (iw == 0 or ih == 0 or r.w <= 0 or r.h <= 0) return;
    var w = iw;
    var h = ih;
    if (w > r.w) {
        w = r.w;
        h = @max(1, @divTrunc(ih * w, iw));
    }
    if (h > r.h) {
        h = r.h;
        w = @max(1, @divTrunc(iw * h, ih));
    }
    const place: Rectangle = .init(r.x + @divTrunc(r.w - @as(i32, @intCast(w)), 2), r.y + @divTrunc(r.h - @as(i32, @intCast(h)), 2), @intCast(w), @intCast(h));
    // As many pixels as there are, if the picture has them.
    const d = c.transform(place);
    if (d.w > iw or d.h > ih) return c.drawImageIn(image.rgba, image.width, place);
    w = d.w;
    h = d.h;
    const small = try app.gpa.alloc([4]u8, @intCast(w * h));
    defer app.gpa.free(small);
    for (small, 0..) |*pixel, i| {
        const x = @mod(@as(i64, @intCast(i)), w);
        const y = @divTrunc(@as(i64, @intCast(i)), w);
        pixel.* = average(image, @divTrunc(x * iw, w), @divTrunc(y * ih, h), @divTrunc((x + 1) * iw, w), @divTrunc((y + 1) * ih, h));
    }
    c.drawImageIn(std.mem.sliceAsBytes(small), @intCast(w), place);
}

/// Looks at no more than 4 by 4 places in there.
fn average(image: images.Image, x0: i64, y0: i64, x1: i64, y1: i64) [4]u8 {
    const nx = std.math.clamp(x1 - x0, 1, 4);
    const ny = std.math.clamp(y1 - y0, 1, 4);
    var sum: [4]u32 = @splat(0);
    var j: i64 = 0;
    while (j < ny) : (j += 1) {
        var i: i64 = 0;
        while (i < nx) : (i += 1) {
            const x = x0 + @divTrunc(i * @max(1, x1 - x0), nx);
            const y = y0 + @divTrunc(j * @max(1, y1 - y0), ny);
            const s = image.rgba[@intCast(4 * (y * image.width + x))..][0..4];
            for (0..3) |k| sum[k] += @as(u32, s[k]) * s[3];
            sum[3] += s[3];
        }
    }
    const a = sum[3];
    if (a == 0) return @splat(0);
    return .{ @intCast(sum[0] / a), @intCast(sum[1] / a), @intCast(sum[2] / a), @intCast(a / @as(u32, @intCast(nx * ny))) };
}
