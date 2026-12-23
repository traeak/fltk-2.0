// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Text with escape sequences, a field for a file with buttons for its
//! directories, and a number whose digits change with the arrow keys.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const row = fltk.layout.row;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;

var terminal: *fltk.AnsiWidget = undefined;
var file: *fltk.FileInput = undefined;
var number: *fltk.Input = undefined;

fn print(comptime format: []const u8, args: anytype) void {
    var buffer: [2000]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, format, args) catch return;
    terminal.print(text) catch |err| fltk.app.fail(err);
}
fn fileChanged(_: *fltk.Widget, _: ?*anyopaque) void {
    print("\x1b[32mfile\x1b[0m   {s}\n", .{file.text()});
}
fn numberChanged(_: *fltk.Widget, _: ?*anyopaque) void {
    print("\x1b[34mnumber\x1b[0m {s}\n", .{number.text()});
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "Terminal");
    defer window.destroy();
    const g = &window.group;
    number = try .createNumeric(g, .{}, "&Number:");
    number.widget.when = .{ .changed = true };
    number.widget.setCallback(numberChanged, null);
    try number.setText("19.95");
    file = try .create(g, .{}, "&File:");
    file.group.widget.setCallback(fileChanged, null);
    try file.setText("/usr/share/doc/readme.txt");
    terminal = try .create(g, .{}, "");
    terminal.rows = 16;
    try g.setLayout(column(&.{ fixed(file), fixed(row(&.{ fixed(number), grow(fltk.layout.space) })), grow(terminal) }), .{});

    for (0..8) |i| print("\x1b[3{d}m color {d} \x1b[0m\x1b[4{d}m color {d} \x1b[0m", .{ i, i, i, i });
    print("\n\x1b[1mbold\x1b[0m \x1b[3mitalic\x1b[0m \x1b[4munderlined\x1b[0m \x1b[7m inverse \x1b[0m \x1b[20 Clarge\x1b[0 C\n", .{});
    for (0..36) |i| print("\x1b[48;5;{d}m  ", .{16 + i * 6});
    print("\x1b[0m\none\ttwo\tthree\n10%\r100%\n", .{});
    // It is a picture, so anything can be drawn on it.
    {
        var c = try terminal.canvas();
        defer c.deinit();
        c.color = .rgb(200, 60, 0);
        try c.addArc(520, 40, 40, 40, 0, 360);
        try c.fillPath();
    }
    try common.run(window);
}
