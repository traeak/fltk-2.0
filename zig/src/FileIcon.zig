// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Small pictures for kinds of files, as the file chooser shows them. They are symbols
//! like any other, so they can also be the image of a widget:
//!
//!     item.image = FileIcon.find("photo.png", false);

const Canvas = @import("Canvas.zig");
const Symbol = @import("Symbol.zig");
const files = @import("files.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const FileIcon = @This();

/// How large the pictures here are, and what the file chooser has room for.
pub const size = 14;

/// See files.match().
pattern: []const u8,
symbol: *const Symbol,
/// For directories instead of files.
directory: bool = false,

/// A program can set its own, which go before those here. The first that fits is
/// used. Not copied.
pub var own: []const FileIcon = &.{};

const known = [_]FileIcon{
    .{ .pattern = "*.{png,jpg,jpeg,gif,bmp,xpm,xbm,webp,tif,tiff,svg,ico}", .symbol = &picture },
    .{ .pattern = "*.{wav,mp3,ogg,oga,flac,opus,m4a,aac,mid}", .symbol = &sound },
    .{ .pattern = "*.{mp4,mkv,webm,avi,mov,mpg,mpeg,ogv}", .symbol = &film },
    .{ .pattern = "*.{zip,gz,tgz,xz,bz2,zst,7z,rar,tar}", .symbol = &archive },
};

pub const folder: Symbol = .{ .vtable = &.{ .draw = drawFolder, .measure = measure } };
pub const page: Symbol = .{ .vtable = &.{ .draw = drawPage, .measure = measure } };
pub const picture: Symbol = .{ .vtable = &.{ .draw = drawPicture, .measure = measure } };
pub const sound: Symbol = .{ .vtable = &.{ .draw = drawSound, .measure = measure } };
pub const film: Symbol = .{ .vtable = &.{ .draw = drawFilm, .measure = measure } };
pub const archive: Symbol = .{ .vtable = &.{ .draw = drawArchive, .measure = measure } };

/// The name is without its directory.
pub fn find(name: []const u8, is_directory: bool) *const Symbol {
    for ([_][]const FileIcon{ own, &known }) |icons| for (icons) |icon| {
        if (icon.directory == is_directory and files.match(name, icon.pattern)) return icon.symbol;
    };
    return if (is_directory) &folder else &page;
}

fn measure(_: *const Symbol, _: Symbol.Size) Symbol.Size {
    return .{ .w = size, .h = size };
}

/// In the middle of the area.
fn at(r: Rectangle) struct { i32, i32 } {
    return .{ r.x + ((r.w - size) >> 1), r.y + ((r.h - size) >> 1) };
}

fn drawFolder(_: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    const x, const y = at(r);
    c.color = .rgb(176, 128, 32);
    c.fillRect(.init(x, y + 2, 6, 2));
    c.fillRect(.init(x, y + 3, size, size - 4));
    c.color = .rgb(250, 212, 110);
    c.fillRect(.init(x + 1, y + 3, 4, 2));
    c.fillRect(.init(x + 1, y + 5, size - 2, size - 7));
}

fn drawSheet(c: *Canvas, x: i32, y: i32) void {
    c.color = .gray50;
    c.fillRect(.init(x + 2, y, 10, size));
    c.color = .white;
    c.fillRect(.init(x + 3, y + 1, 8, size - 2));
}

fn drawPage(_: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    const x, const y = at(r);
    drawSheet(c, x, y);
    c.color = .gray66;
    for ([_]i32{ 3, 5, 7, 9 }) |line| c.fillRect(.init(x + 4, y + line, 6, 1));
}

fn drawPicture(_: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    const x, const y = at(r);
    c.color = .gray50;
    c.fillRect(.init(x, y + 1, size, 12));
    c.color = .rgb(176, 212, 248);
    c.fillRect(.init(x + 1, y + 2, 12, 10));
    c.color = .rgb(250, 200, 40);
    c.fillRect(.init(x + 9, y + 3, 3, 3));
    c.color = .rgb(70, 150, 70);
    for (0..5) |n| {
        const i: i32 = @intCast(n);
        c.fillRect(.init(x + 5 - i, y + 6 + i, 2 * i + 1, 1));
    }
    c.fillRect(.init(x + 1, y + 11, 12, 1));
}

fn drawSound(_: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    const x, const y = at(r);
    drawSheet(c, x, y);
    c.color = .rgb(40, 80, 180);
    c.fillRect(.init(x + 7, y + 3, 1, 7));
    c.fillRect(.init(x + 8, y + 3, 2, 2));
    c.fillRect(.init(x + 5, y + 8, 3, 3));
}

fn drawFilm(_: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    const x, const y = at(r);
    c.color = .rgb(64, 64, 72);
    c.fillRect(.init(x, y + 1, size, 12));
    c.color = .white;
    for ([_]i32{ 1, 4, 7, 10 }) |i| {
        c.fillRect(.init(x + i, y + 2, 2, 1));
        c.fillRect(.init(x + i, y + 11, 2, 1));
    }
    c.color = .rgb(176, 212, 248);
    c.fillRect(.init(x + 1, y + 4, 5, 6));
    c.fillRect(.init(x + 7, y + 4, 6, 6));
}

fn drawArchive(_: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    const x, const y = at(r);
    c.color = .rgb(120, 80, 40);
    c.fillRect(.init(x, y + 1, size, 12));
    c.color = .rgb(204, 160, 104);
    c.fillRect(.init(x + 1, y + 2, 12, 2));
    c.fillRect(.init(x + 1, y + 5, 12, 7));
    c.color = .rgb(240, 224, 176);
    c.fillRect(.init(x + 6, y + 2, 2, 2));
    c.fillRect(.init(x + 6, y + 5, 2, 3));
}
