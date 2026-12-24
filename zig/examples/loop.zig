// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Work while nothing else is to be done, and lines from the terminal:
//!   ls | zig-out/bin/loop

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const row = fltk.layout.row;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;

var bar: *fltk.ProgressBar = undefined;
var result: *fltk.Input = undefined;
var start: *fltk.Button = undefined;
var terminal: *fltk.AnsiWidget = undefined;

/// Counts prime numbers, a few at a time.
const Work = struct {
    var number: u32 = 0;
    var found: u32 = 0;
    const end = 3_000_000;

    fn isPrime(n: u32) bool {
        if (n < 2) return false;
        var i: u32 = 2;
        while (i * i <= n) : (i += 1) if (n % i == 0) return false;
        return true;
    }

    fn some(_: ?*anyopaque) void {
        for (0..5000) |_| {
            found += @intFromBool(isPrime(number));
            number += 1;
        }
        _ = bar.setValue(@as(f64, @floatFromInt(number)) / end * 100);
        if (end <= number) stop();
    }

    fn stop() void {
        fltk.app.removeIdle(.{ .function = some });
        var buffer: [60]u8 = undefined;
        const text = std.fmt.bufPrint(&buffer, "{d} prime numbers below {d}", .{ found, number }) catch unreachable;
        result.setText(text) catch |err| fltk.app.fail(err);
        start.widget.setLabel("&Start");
    }

    fn toggle(_: *fltk.Widget, _: ?*anyopaque) void {
        if (fltk.app.hasIdle(.{ .function = some })) return stop();
        number = 0;
        found = 0;
        fltk.app.addIdle(.{ .function = some }) catch |err| return fltk.app.fail(err);
        start.widget.setLabel("&Stop");
    }
};

fn readInput(file: std.posix.fd_t, _: ?*anyopaque) void {
    var buffer: [4096]u8 = undefined;
    const n = std.posix.read(file, &buffer) catch 0;
    if (n == 0) {
        fltk.app.removeFile(file, .{ .read = true });
        return terminal.print("\x1b[31m(the end)\x1b[0m\n") catch |err| fltk.app.fail(err);
    }
    terminal.print(buffer[0..n]) catch |err| fltk.app.fail(err);
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "loop");
    defer window.destroy();
    const g = &window.group;
    start = try .create(g, .{}, "&Start");
    start.widget.setCallback(Work.toggle, null);
    bar = try .create(.horizontal, g, .{}, "");
    result = try .createOutput(g, .{}, "Result:");
    terminal = try .create(g, .{}, "");
    try g.setLayout(column(&.{
        fixed(row(&.{ fixed(start), grow(bar) })),
        fixed(result),
        grow(terminal),
    }), .{});
    try terminal.print("What you type in the terminal comes here.\n");
    if (fltk.app.can_watch_files and !common.isPicture())
        try fltk.app.addFile(std.posix.STDIN_FILENO, .{ .read = true }, .{ .function = readInput });
    try common.run(window);
}
