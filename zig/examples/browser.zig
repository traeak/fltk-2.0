// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Cards with tabs: a tree, a list with a million rows, and text to copy.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const row = fltk.layout.row;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;
const space = fltk.layout.space;

var status: *fltk.Input = undefined;

fn report(w: *fltk.Widget, data: ?*anyopaque) void {
    const b: *fltk.Browser = @ptrCast(@alignCast(data.?));
    _ = w;
    const chosen = if (b.reason == .opened) b.item(b.toggled) catch null else b.currentItem() catch null;
    const item = chosen orelse return status.setText("nothing") catch {};
    var buffer: [200]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, "{s}: {s}", .{ @tagName(b.reason), item.label }) catch return;
    status.setText(text) catch {};
}

/// Makes up its rows. One widget is enough for all of them.
const Numbers = struct {
    item: fltk.Widget,
    text: [40]u8 = undefined,
    selected: std.DynamicBitSetUnmanaged,

    const count = 1_000_000;

    fn from(context: *anyopaque) *Numbers {
        return @ptrCast(@alignCast(context));
    }
    fn children(_: *anyopaque, path: []const u32) ?usize {
        return if (path.len == 0) count else null;
    }
    fn get(context: *anyopaque, path: []const u32) error{OutOfMemory}!*fltk.Widget {
        const n = from(context);
        n.item.label = std.fmt.bufPrint(&n.text, "Row {d} of {d}", .{ path[0] + 1, count }) catch unreachable;
        n.item.flags.selected = n.selected.isSet(path[0]);
        return &n.item;
    }
    fn flagsChanged(context: *anyopaque, path: []const u32, w: *fltk.Widget) void {
        from(context).selected.setValue(path[0], w.flags.selected);
    }
    fn deselectAll(context: *anyopaque) bool {
        const n = from(context);
        const any = n.selected.findFirstSet() != null;
        n.selected.unsetAll();
        return any;
    }
    const vtable: fltk.Browser.Source.VTable = .{ .children = children, .item = get, .flagsChanged = flagsChanged, .deselectAll = deselectAll };
};

fn quit(w: *fltk.Widget, _: ?*anyopaque) void {
    w.topWindow().?.hide();
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "browser");
    defer window.destroy();
    const tabs: *fltk.TabGroup = try .create(&window.group, .{});

    const tree_card: *fltk.Group = try .create(&tabs.group, .{}, "&Tree");
    const tree: *fltk.Browser = try .create(tree_card, .{}, "");
    for ([_][]const u8{
        "Plants/Trees/Oak",           "Plants/Trees/Beech", "Plants/Trees/Pine", "Plants/Flowers/Rose",
        "Plants/Flowers/Tulip",       "Plants/Moss",        "Animals/Birds/Owl", "Animals/Birds/Wren",
        "Animals/Fish/Pike",          "Animals/Horse",      "Stones/Granite",    "Stones/Slate",
        "Something without children",
    }) |path| _ = try tree.add(path);
    tree.group.widget.setCallback(report, tree);
    try tree.reveal(.init(&.{ 0, 0, 1 }));
    _ = try tree.setOpen(.init(&.{1}), true);
    _ = try tree.selectOnly(.init(&.{ 0, 0, 1 }));
    try tree_card.setLayout(column(&.{grow(tree)}), .{});

    var numbers: Numbers = .{
        .item = .{ .vtable = undefined, .rect = .{} },
        .selected = try .initEmpty(process.gpa, Numbers.count),
    };
    defer numbers.selected.deinit(process.gpa);
    const list_card: *fltk.Group = try .create(&tabs.group, .{}, "&List");
    // The look of an item that is in no menu.
    const pattern: *fltk.Item = try .create(list_card, "", null);
    defer pattern.widget.destroy();
    list_card.remove(&pattern.widget);
    numbers.item = pattern.widget;
    const list: *fltk.Browser = try .create(list_card, .{}, "");
    list.source = .{ .context = &numbers, .vtable = &Numbers.vtable, .flat = true };
    list.row_height = 16;
    list.area.horizontal = .never;
    list.multiple = true;
    list.group.widget.setCallback(report, list);
    try list_card.setLayout(column(&.{grow(list)}), .{});

    const text_card: *fltk.Group = try .create(&tabs.group, .{}, "T&ext");
    const text: *fltk.Input = try .createOutput(text_card, .{}, "");
    text.kind = .word_wrap;
    text.rows = 5;
    try text.setText("This text can be selected and copied, but not changed.");
    try text_card.setLayout(column(&.{grow(text)}), .{});

    status = try .createOutput(&window.group, .{}, "Chosen:");
    const close: *fltk.Button = try .create(&window.group, .{}, "&Close");
    close.widget.setCallback(quit, null);
    try window.group.setLayout(column(&.{
        grow(tabs),
        fixed(status),
        fixed(row(&.{ grow(space), fixed(close) })),
    }), .{});
    try common.run(window);
}
