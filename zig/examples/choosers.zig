// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Windows that ask for something: messages, a color and files.
//!   choosers files DIRECTORY, choosers color and choosers message open one of
//!   them at once.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const row = fltk.layout.row;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;

var status: *fltk.Input = undefined;
var sample: *fltk.Widget = undefined;
var color: fltk.ColorChooser.Choice = .{ .color = .rgb(80, 140, 220), .alpha = 1 };

const pictures: []const fltk.FileChooser.Filter = &.{
    .{ .label = "Pictures", .pattern = "*.{png,jpg,gif}" },
    .{ .label = "Zig", .pattern = "*.zig" },
};

fn say(comptime format: []const u8, args: anytype) !void {
    const text = try std.fmt.allocPrint(fltk.app.gpa, format, args);
    defer fltk.app.gpa.free(text);
    try status.setText(text);
}

fn askFiles(kind: fltk.FileChooser.Kind) !void {
    const result = try fltk.FileChooser.ask("Files", .{
        .kind = kind,
        .filters = pictures,
        .filter = pictures.len,
        .name = if (kind == .save) "untitled.txt" else "",
    }) orelse return say("canceled", .{});
    defer result.deinit();
    if (1 < result.paths.len) try say("{d} files, the first is {s}", .{ result.paths.len, result.path() }) else try say("{s}", .{result.path()});
}

/// Callbacks cannot return errors.
fn call(comptime function: fn () anyerror!void) fn (*fltk.Widget, ?*anyopaque) void {
    return struct {
        fn callback(_: *fltk.Widget, _: ?*anyopaque) void {
            function() catch |err| fltk.app.fail(if (err == error.OutOfMemory) error.OutOfMemory else error.BackendFailed);
        }
    }.callback;
}

fn open() !void {
    try askFiles(.open);
}
fn openMany() !void {
    try askFiles(.open_many);
}
fn save() !void {
    try askFiles(.save);
}
fn directory() !void {
    try askFiles(.directory);
}
fn pickColor() !void {
    color = try fltk.ColorChooser.ask("Color", color, .{ .alpha = true, .none = true }) orelse return say("canceled", .{});
    try sample.setStyle(.color, color.color orelse .gray75);
    if (color.color) |c| try say("#{x:0>6}, alpha {d:.2}", .{ c.pixel(), color.alpha }) else try say("no color", .{});
}
fn message() !void {
    if (try fltk.dialog.ask("Do you want to see an alert?", .{})) try fltk.dialog.alert("This is one. It may have several lines, and those that are too long are wrapped.", .{});
}
fn input() !void {
    const text = try fltk.dialog.input("What is your name?", "Nobody") orelse return say("canceled", .{});
    defer fltk.app.gpa.free(text);
    try say("Hello {s}", .{text});
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "choosers");
    defer window.destroy();
    const g = &window.group;
    const args = try process.minimal.args.toSlice(process.arena.allocator());

    // Remembers favorites. A picture should not depend on them.
    var prefs: ?fltk.Preferences = if (common.isPicture()) null else fltk.Preferences.openUser(process.gpa, process.io, "example.org", "choosers") catch null;
    defer if (prefs) |*p| p.deinit();
    if (prefs) |*p| fltk.FileChooser.favorites = p;

    var picker: fltk.ColorChooser.Picker = undefined;
    var box: fltk.dialog.Dialog = undefined;
    const first = if (1 < args.len) args[1] else "";
    if (std.mem.eql(u8, first, "files")) {
        const kind = if (3 < args.len) std.meta.stringToEnum(fltk.FileChooser.Kind, args[3]) orelse .open else .open;
        const f: *fltk.FileChooser = try .create(g, .{}, .{ .directory = if (2 < args.len) args[2] else null, .filters = pictures, .filter = pictures.len, .kind = kind });
        try g.setLayout(column(&.{grow(f)}), .{ .border = 0 });
        return common.run(window);
    }
    if (std.mem.eql(u8, first, "color")) {
        try picker.init("color", color, .{ .alpha = true, .none = true });
        defer picker.deinit();
        return common.run(picker.window);
    }
    if (std.mem.eql(u8, first, "message")) {
        fltk.dialog.title = "message";
        try box.init("The name of the file is longer than what the other program can read. Which name should it have there?", .{ .buttons = &.{ "&Shorten", "&Keep it", "&Cancel" }, .text = "a_long_name.txt" });
        defer box.deinit();
        return common.run(box.window);
    }

    const labels = [_][]const u8{ "&Open a file...", "Open &many...", "&Save as...", "&Directory...", "&Color...", "&Question...", "&Text..." };
    const callbacks = [_]*const fn (*fltk.Widget, ?*anyopaque) void{ call(open), call(openMany), call(save), call(directory), call(pickColor), call(message), call(input) };
    var cells: [labels.len]fltk.layout.Cell = undefined;
    for (labels, callbacks, &cells) |label, callback, *cell| {
        const b: *fltk.Button = try .create(g, .{}, label);
        b.widget.setCallback(callback, null);
        cell.* = fixed(b);
    }
    sample = try .create(g, .{}, "");
    sample.wanted = .{ .w = 60, .h = 20 };
    try sample.setStyle(.color, color.color.?);
    status = try .createOutput(g, .{}, "Answer:");
    status.columns = 40;
    try g.setLayout(column(&.{ grow(column(&cells)), fixed(row(&.{ grow(status), fixed(sample) })) }), .{});
    try common.run(window);
}
