// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Bars around a text: a PackedGroup with bars that can be closed, a combo box
//! and a status bar.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const row = fltk.layout.row;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;

var status: *fltk.StatusBar = undefined;
var size: *fltk.ComboBox = undefined;
var text: *fltk.Input = undefined;

fn sizeChanged(_: *fltk.Widget, _: ?*anyopaque) void {
    const n = std.fmt.parseFloat(f32, size.text()) catch return;
    if (!(4 <= n and n <= 100)) return;
    text.widget.setStyle(.text_size, n) catch |err| return fltk.app.fail(err);
    status.set(.left, "Size {d}{s}", .{ n, if (size.value() == null) ", not in the list" else "" }) catch |err| fltk.app.fail(err);
}

fn toggled(w: *fltk.Widget, _: ?*anyopaque) void {
    const bar: *fltk.BarGroup = @alignCast(@fieldParentPtr("group", w.asGroup().?));
    status.set(.left, "{s} is {s}", .{ w.label, if (bar.is_open) "open" else "closed" }) catch |err| fltk.app.fail(err);
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "bars");
    defer window.destroy();
    const work: *fltk.PackedGroup = try .create(&window.group, .{});

    const menu: *fltk.Menu = try .create(.bar, &work.group, .{}, "");
    menu.group.widget.tooltip = "Tapping alt opens it, too";
    (try menu.add("&File/&Quit", null, null)).tooltip = "Does nothing here";
    (try menu.add("&Edit/&Copy", null, null)).tooltip = "Copies nothing";
    (try menu.add("&Edit/&More/&Paste", null, null)).tooltip = "In a submenu";

    const files: *fltk.BarGroup = try .create(&work.group, .{}, "File bar");
    var cells: [3]fltk.layout.Cell = undefined;
    for ([_][]const u8{ "New", "Open", "Save" }, &cells) |label, *cell| cell.* = fixed(try fltk.Button.create(&files.group, .{}, label));
    try files.group.setLayout(row(&(cells ++ .{grow(fltk.layout.space)})), .{ .border = 2, .spacing = 2 });
    files.group.widget.setCallback(toggled, null);

    const font: *fltk.BarGroup = try .create(&work.group, .{}, "Font bar");
    size = try .create(&font.group, .{}, "&Size:");
    size.input.columns = 5;
    for ([_][]const u8{ "8", "10", "12", "14", "18", "24", "36" }) |n| try size.add(n);
    try size.setText("12");
    size.group.widget.when = .{ .changed = true };
    size.group.widget.setCallback(sizeChanged, null);
    try font.group.setLayout(row(&.{ fixed(size), grow(fltk.layout.space) }), .{ .border = 2 });
    font.group.widget.setCallback(toggled, null);

    const tools: *fltk.BarGroup = try .create(&work.group, .{}, "Tools");
    for ([_][]const u8{ "@8>", "@2>", "@+" }, &cells) |label, *cell| cell.* = fixed(try fltk.Button.create(&tools.group, .{}, label));
    try work.pack(.left, tools);
    try tools.group.setLayout(column(&(cells ++ .{grow(fltk.layout.space)})), .{ .border = 2, .spacing = 2 });
    tools.group.widget.setCallback(toggled, null);

    status = try .create(&work.group, .{});
    status.setBox(.right, &fltk.boxes.thin_down.symbol);
    try status.set(.left, "Ready", .{});
    try status.set(.center, "50% & more", .{});
    try status.set(.right, "Line {d}", .{1});

    text = try .create(&work.group, .{}, "");
    text.kind = .word_wrap;
    text.rows = 12;
    text.columns = 50;
    try text.setText("The small strips at the beginning of the bars close them.");
    try work.fill(text);

    try window.group.setLayout(column(&.{grow(work)}), .{ .border = 0 });
    try common.run(window);
}
