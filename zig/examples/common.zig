// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Lets every example save a picture of its window instead of opening it:
//!   zig build run-hello -- --png hello.png

const std = @import("std");
const fltk = @import("fltk");

var headless: fltk.Headless = undefined;
var picture: ?[]const u8 = null;

pub fn init(process: std.process.Init) !void {
    const args = try process.minimal.args.toSlice(process.arena.allocator());
    if (3 <= args.len and std.mem.eql(u8, args[args.len - 2], "--png")) {
        picture = args[args.len - 1];
        headless = .init(process.gpa, process.io);
        return fltk.init(process.gpa, process.io, .{ .backend = headless.backend() });
    }
    return fltk.init(process.gpa, process.io, .{});
}

pub fn isPicture() bool {
    return picture != null;
}

pub fn run(window: *fltk.Window) !void {
    try window.show();
    const path = picture orelse return fltk.run();
    try fltk.app.check();
    const bytes = try fltk.png.encode(fltk.app.gpa, &window.surface);
    defer fltk.app.gpa.free(bytes);
    try std.Io.Dir.cwd().writeFile(fltk.app.io, .{ .sub_path = path, .data = bytes });
}
