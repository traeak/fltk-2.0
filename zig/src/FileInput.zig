// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A field for the name of a file. Above it is a button for each directory in
//! the name. A click on one goes there and keeps the last part of the name,
//! unless that is a directory, too.

const std = @import("std");
const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Group = @import("Group.zig");
const Input = @import("Input.zig");
const PathBar = @import("PathBar.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const files = @import("files.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const FileInput = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default, .color = .gray75, .box = &boxes.none.symbol };

group: Group,
bar: *PathBar,
input: *Input,

const vtable: Widget.VTable = .{
    .draw = Group.drawWidget,
    .handle = handle,
    .measure = measure,
    .layout = layout,
    .destroy = destroy,
    .prefers_focus = true,
};

/// The label goes to the left of it. This calls back for every change of the
/// text; with when.release only when the user is done with it.
pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*FileInput {
    const f = try app.gpa.create(FileInput);
    f.* = .{ .group = .init(&vtable, rect, label), .bar = undefined, .input = undefined };
    const w = &f.group.widget;
    w.style = &default_style;
    w.flags = .{ .align_left = true, .tab_to_focus = true };
    w.when = .{ .changed = true };
    errdefer w.destroy();
    f.bar = try .create(&f.group, .{});
    f.bar.widget.setCallback(directoryClicked, f);
    try f.bar.widget.setStyle(.label_size, 10);
    f.input = try .create(&f.group, .{}, "");
    f.input.columns = 30;
    f.input.widget.when = .{ .changed = true };
    f.input.widget.setCallback(typed, f);
    try parent.add(w);
    return f;
}

fn from(w: *Widget) *FileInput {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const f = from(w);
    f.group.deinit();
    app.gpa.destroy(f);
}

/// Valid until it changes.
pub fn text(f: *const FileInput) []const u8 {
    return f.input.text();
}

/// Does not call back.
pub fn setText(f: *FileInput, new: []const u8) Error!void {
    try f.input.setText(new);
    _ = app.cancelPendingCallback(&f.group.widget);
    try f.showDirectories();
}

fn showDirectories(f: *FileInput) Error!void {
    const all = f.text();
    try f.bar.setPath(all[0 .. all.len - std.fs.path.basename(all).len]);
}

fn directoryClicked(_: *Widget, data: ?*anyopaque) void {
    const f: *FileInput = @ptrCast(@alignCast(data.?));
    f.goTo(f.bar.chosen()) catch |err| app.fail(err);
}

/// This may call back, so do nothing after it.
fn goTo(f: *FileInput, directory: []const u8) Error!void {
    const old = f.text();
    const name = if (files.kindOf(app.io, old) == .directory) "" else std.fs.path.basename(old);
    const between = if (directory.len > 0 and std.fs.path.isSep(directory[directory.len - 1])) "" else std.fs.path.sep_str;
    const new = try std.mem.concat(app.gpa, u8, &.{ directory, between, name });
    defer app.gpa.free(new);
    if (!std.mem.eql(u8, new, old)) try f.input.replace(0, old.len, new);
}

fn typed(_: *Widget, data: ?*anyopaque) void {
    const f: *FileInput = @ptrCast(@alignCast(data.?));
    f.showDirectories() catch |err| app.fail(err);
    const w = &f.group.widget;
    if (w.when.changed) return w.doCallback();
    w.flags.changed = true;
    if (w.when.release or w.when.enter_key) app.setPendingCallback(w);
}

fn measure(w: *const Widget) Error!Widget.Size {
    const f = from(@constCast(w));
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    const bar = try f.bar.widget.measure();
    const field = try f.input.widget.measure();
    return .{ .w = field.w + 1000 - inside.w, .h = bar.h + field.h + 1000 - inside.h };
}

fn layout(w: *Widget) Error!void {
    const f = from(w);
    try Widget.layoutDefault(w);
    const r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    const top = @min((try f.bar.widget.measure()).h, @divTrunc(r.h, 2));
    f.bar.widget.resize(.init(r.x, r.y, r.w, top));
    f.input.widget.resize(.init(r.x, r.y + top, r.w, r.h - top));
    try f.group.layoutChildren();
}

fn handle(w: *Widget, e: Event) bool {
    const f = from(w);
    if (e == .key and w.when.enter_key and (app.current.key == .enter or app.current.key == .keypad_enter)) {
        f.input.select(f.text().len, 0);
        if (app.cancelPendingCallback(w) or w.when.not_changed) w.doCallback();
        return true;
    }
    switch (e) {
        // Text goes to the field, as in any other.
        .dnd_drag => if (app.current.dragged != .text) return !f.input.read_only,
        .dnd_drop => {
            if (app.current.files.len == 0) return false;
            _ = f.input.widget.takeFocus();
            // That may have called back, and then anything can have happened.
            if (!f.input.widget.isFocused()) return true;
            f.input.replace(0, f.text().len, app.current.files[0]) catch |err| app.fail(err);
            return true;
        },
        else => {},
    }
    return Group.handleWidget(w, e);
}
