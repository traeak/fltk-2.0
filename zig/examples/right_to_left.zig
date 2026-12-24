// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A window whose widgets go from right to left, with a button to change that.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const row = fltk.layout.row;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;

fn turned(w: *fltk.Widget, _: ?*anyopaque) void {
    fltk.app.setRightToLeft(w.flags.state);
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    fltk.app.setRightToLeft(true);
    const window: *fltk.Window = try .create(0, 0, "right to left");
    defer window.destroy();
    const g = &window.group;

    const menu: *fltk.Menu = try .create(.bar, g, .{}, "");
    _ = try menu.add("קובץ/פתח", .{ .key = .char('o'), .ctrl = true }, null);
    _ = try menu.add("קובץ/שמור", .{ .key = .char('s'), .ctrl = true }, null);
    _ = try menu.add("עריכה/העתק", null, null);
    _ = try menu.add("עריכה/עוד/הדבק", null, null);
    _ = try menu.add("Help/About", null, null);

    const direction: *fltk.Button = try .createCheck(g, .{}, "From &right to left");
    _ = direction.widget.setState(true);
    direction.widget.setCallback(turned, null);
    const name: *fltk.Input = try .create(g, .{}, "שם:");
    try name.setText("שלום");
    const number: *fltk.ValueInput = try .create(g, .{}, "العدد:");

    const tabs: *fltk.TabGroup = try .create(g, .{});
    const files: *fltk.Group = try .create(&tabs.group, .{}, "קבצים");
    const list: *fltk.Browser = try .create(files, .{}, "");
    try list.setColumns(&.{ .{ .label = "שם", .width = 160 }, .{ .label = "גודל", .width = 70 }, .{ .label = "Kind", .width = 90 } });
    for ([_][]const u8{ "מסמכים/מכתב\t12\ttext", "מסמכים/תמונה\t340\tpicture", "صورة\t7\tpicture", "readme\t3\ttext" }) |path| _ = try list.add(path);
    _ = try list.setOpen(.init(&.{0}), true);
    try files.setLayout(column(&.{grow(list)}), .{});
    const second: *fltk.Group = try .create(&tabs.group, .{}, "More");
    const slider: *fltk.ValueSlider = try .create(.horizontal, second, .{}, "Size:");
    try second.setLayout(column(&.{ fixed(slider), grow(fltk.layout.space) }), .{});

    const cancel: *fltk.Button = try .create(g, .{}, "ביטול");
    const ok: *fltk.Button = try .createReturn(g, .{}, "אישור");
    try g.setLayout(column(&.{
        fixed(menu),
        fixed(direction),
        fixed(name),
        fixed(number),
        grow(tabs),
        fixed(row(&.{ grow(fltk.layout.space), fixed(cancel), fixed(ok) })),
    }), .{});
    try common.run(window);
}
