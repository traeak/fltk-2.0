// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A window with a HelpView, and buttons to go back and forward, to change the
//! size of the text and to find something.

const std = @import("std");
const app = @import("app.zig");
const Button = @import("Button.zig");
const Canvas = @import("Canvas.zig");
const Color = @import("color.zig").Color;
const HelpView = @import("HelpView.zig");
const Input = @import("Input.zig");
const Widget = @import("Widget.zig");
const Window = @import("Window.zig");
const layouts = @import("Layout.zig");
const HelpDialog = @This();

const Error = app.Error;

/// Change these before creating a dialog for other languages.
pub var texts: struct {
    title: []const u8 = "Help",
    close: []const u8 = "&Close",
    find: []const u8 = "&Find:",
    /// These are tooltips.
    back: []const u8 = "Back",
    forward: []const u8 = "Forward",
    smaller: []const u8 = "Smaller text",
    larger: []const u8 = "Larger text",
} = .{};

const smallest = 8;
const largest = 40;

/// A page that was shown, and which place was at the top.
const Visit = struct { name: []u8, at: usize };

window: *Window,
view: *HelpView,
back: *Button,
forward: *Button,
smaller: *Button,
larger: *Button,
/// That of a button, for back and forward.
arrow_vtable: Widget.VTable,
field: *Input,
visits: std.ArrayList(Visit) = .empty,
current: usize = 0,
/// From setText(). Its name is empty.
own_page: []const u8 = &.{},
/// Going back or forward is not a new visit.
is_moving: bool = false,
/// Where to go on with finding.
found_end: usize = 0,

pub fn create() Error!*HelpDialog {
    const d = try app.gpa.create(HelpDialog);
    errdefer app.gpa.destroy(d);
    const window: *Window = try .create(0, 0, texts.title);
    errdefer window.destroy();
    const g = &window.group;
    d.* = .{
        .window = window,
        .back = try .create(g, .{}, "@<-"),
        .forward = try .create(g, .{}, "@->"),
        .smaller = try .create(g, .{}, "@s-4;A"),
        .larger = try .create(g, .{}, "@s+4;A"),
        .arrow_vtable = undefined,
        .field = try .create(g, .{}, texts.find),
        .view = try .create(g, .{}, ""),
    };
    d.arrow_vtable = d.back.widget.vtable.*;
    d.arrow_vtable.draw = drawArrow;
    for ([_]*Button{ d.back, d.forward }) |b| b.widget.vtable = &d.arrow_vtable;
    const close: *Button = try .create(g, .{}, texts.close);
    close.widget.setCallback(closePushed, d);
    for ([_]*Button{ d.back, d.forward, d.smaller, d.larger }, [_][]const u8{ texts.back, texts.forward, texts.smaller, texts.larger }) |b, tip| {
        b.widget.setCallback(pushed, d);
        b.widget.tooltip = tip;
        b.widget.wanted = .{ .w = 32, .h = 26 };
    }
    d.field.columns = 16;
    d.field.widget.when = .{ .enter_key = true, .not_changed = true };
    d.field.widget.setCallback(findPushed, d);
    d.view.group.widget.setCallback(pageShown, d);
    try g.setLayout(layouts.column(&.{
        layouts.fixed(layouts.row(&.{
            layouts.fixed(d.back),       layouts.fixed(d.forward), layouts.fixed(d.smaller), layouts.fixed(d.larger),
            layouts.grow(layouts.space), layouts.fixed(d.field),   layouts.fixed(close),
        })),
        layouts.grow(d.view),
    }), .{});
    d.updateButtons();
    return d;
}

pub fn destroy(d: *HelpDialog) void {
    d.window.destroy();
    for (d.visits.items) |v| app.gpa.free(v.name);
    d.visits.deinit(app.gpa);
    app.gpa.free(d.own_page);
    app.gpa.destroy(d);
}

/// Loads this page; see HelpView.load().
pub fn load(d: *HelpDialog, name: []const u8) Error!void {
    return d.view.load(name);
}

/// Shows this HTML, for programs that have their help inside.
pub fn setText(d: *HelpDialog, source: []const u8) Error!void {
    const copy = try app.gpa.dupe(u8, source);
    errdefer app.gpa.free(copy);
    // Others would lead back to the text that was there before.
    for (d.visits.items) |v| app.gpa.free(v.name);
    d.visits.clearRetainingCapacity();
    d.current = 0;
    try d.view.setText(copy);
    app.gpa.free(d.own_page);
    d.own_page = copy;
    try d.visited();
}

pub fn show(d: *HelpDialog) Error!void {
    try d.window.show();
}

pub fn hide(d: *HelpDialog) void {
    d.window.hide();
}

/// From right to left the buttons change places, and back is to the right.
fn drawArrow(w: *Widget, c: *Canvas) Widget.Error!void {
    const d: *const HelpDialog = @alignCast(@fieldParentPtr("arrow_vtable", w.vtable));
    const label = w.label;
    defer w.label = label;
    // The program may have set others.
    if (app.right_to_left) {
        if (std.mem.eql(u8, label, "@<-")) w.label = "@->" else if (std.mem.eql(u8, label, "@->")) w.label = "@<-";
    }
    try d.smaller.widget.vtable.draw(w, c);
}

fn updateButtons(d: *HelpDialog) void {
    const size = d.view.group.widget.style.get(.text_size);
    for ([_]*Button{ d.back, d.forward, d.smaller, d.larger }, [_]bool{
        0 < d.current, d.current + 1 < d.visits.items.len, smallest < size, size < largest,
    }) |b, on| if (on) b.widget.activate() else b.widget.deactivate();
}

fn pageShown(_: *Widget, data: ?*anyopaque) void {
    const d: *HelpDialog = @ptrCast(@alignCast(data.?));
    d.visited() catch |err| app.fail(err);
}

fn visited(d: *HelpDialog) Error!void {
    d.found_end = 0;
    const title = d.view.title();
    try d.window.widget().copyLabel(if (0 < title.len) title else texts.title);
    if (d.is_moving) return;
    const name = try app.gpa.dupe(u8, d.view.name);
    errdefer app.gpa.free(name);
    try d.visits.ensureUnusedCapacity(app.gpa, 1);
    if (0 < d.visits.items.len) {
        d.visits.items[d.current].at = d.view.previous_position;
        for (d.visits.items[d.current + 1 ..]) |v| app.gpa.free(v.name);
        d.visits.shrinkRetainingCapacity(d.current + 1);
    }
    d.visits.appendAssumeCapacity(.{ .name = name, .at = d.view.position() });
    d.current = d.visits.items.len - 1;
    d.updateButtons();
}

fn go(d: *HelpDialog, to: usize) Error!void {
    d.visits.items[d.current].at = d.view.position();
    const v = d.visits.items[to];
    if (!std.mem.eql(u8, v.name, d.view.name)) {
        d.is_moving = true;
        defer d.is_moving = false;
        if (v.name.len == 0) try d.view.setText(d.own_page) else try d.view.load(v.name);
        if (v.name.len == 0) try d.visited();
        // Somebody else took care of it.
        if (!std.mem.eql(u8, v.name, d.view.name)) return;
    }
    d.view.setPosition(v.at);
    d.current = to;
    d.updateButtons();
}

fn pushed(w: *Widget, data: ?*anyopaque) void {
    const d: *HelpDialog = @ptrCast(@alignCast(data.?));
    d.push(w) catch |err| app.fail(err);
}

fn push(d: *HelpDialog, w: *Widget) Error!void {
    if (w == &d.back.widget) {
        if (0 < d.current) try d.go(d.current - 1);
    } else if (w == &d.forward.widget) {
        if (d.current + 1 < d.visits.items.len) try d.go(d.current + 1);
    } else {
        const view = &d.view.group.widget;
        const by: f32 = if (w == &d.larger.widget) 2 else -2;
        // The window should not grow with the text.
        const size = try view.measure();
        view.wanted = .{ .w = size.w, .h = size.h };
        try view.setStyle(.text_size, std.math.clamp(view.style.get(.text_size) + by, smallest, largest));
        view.relayout();
        d.updateButtons();
    }
}

fn findPushed(_: *Widget, data: ?*anyopaque) void {
    const d: *HelpDialog = @ptrCast(@alignCast(data.?));
    d.findNext() catch |err| app.fail(err);
}

/// After the last one it starts over.
fn findNext(d: *HelpDialog) Error!void {
    const text = d.field.text();
    if (text.len == 0) return;
    const end = d.view.find(text, d.found_end) orelse d.view.find(text, 0);
    d.found_end = end orelse 0;
    try d.field.widget.setStyle(.text_color, if (end != null) .black else .red);
    d.field.widget.redraw();
}

fn closePushed(_: *Widget, data: ?*anyopaque) void {
    const d: *HelpDialog = @ptrCast(@alignCast(data.?));
    d.window.hide();
}
