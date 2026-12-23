// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Windows with a message, that wait until the user has answered. What is
//! below them gets no input meanwhile, but goes on drawing.
//!
//! In a callback pass errors to app.fail().

const std = @import("std");
const app = @import("app.zig");
const Button = @import("Button.zig");
const Input = @import("Input.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const Window = @import("Window.zig");
const boxes = @import("boxes.zig");
const label_text = @import("label.zig");
const layouts = @import("Layout.zig");
const row = layouts.row;
const column = layouts.column;
const fixed = layouts.fixed;
const grow = layouts.grow;

const Error = app.Error;

/// Of all these windows.
pub var title: []const u8 = "";
/// Closes them after so many seconds, as if the user had done that.
pub var timeout: ?f64 = null;

// Change these for other languages.
pub var yes: []const u8 = "&Yes";
pub var no: []const u8 = "&No";
pub var ok: []const u8 = "&OK";
pub var cancel: []const u8 = "&Cancel";

/// For the text.
pub var message_style: Style = .{ .parent = &Style.default, .box = &boxes.none.symbol };
/// For the sign at the left of it.
pub var icon_style: Style = .{
    .parent = &Style.default,
    .box = &boxes.thin_up.symbol,
    .label_font = .times_bold,
    .label_size = 34,
    .color = .gray99,
    .text_color = .blue,
    .label_color = .blue,
};

pub const Icon = enum {
    message,
    alert,
    question,

    fn label(i: Icon) []const u8 {
        return switch (i) {
            .message => "i",
            .alert => "!",
            .question => "?",
        };
    }
};

pub const Options = struct {
    icon: Icon = .question,
    /// From left to right.
    buttons: []const []const u8,
    /// Which one the enter key works on.
    default: usize = 0,
    /// Then there is a field with this in it.
    text: ?[]const u8 = null,
    /// Shows stars in the field.
    secret: bool = false,
};

const max_buttons = 6;
const icon_size = 50;
const max_width = 400;
/// Longer messages can be scrolled.
const max_height = 400;
const min_button = 75;

/// For more than the functions below, such as other widgets in the window.
pub const Dialog = struct {
    window: *Window,
    field: ?*Input = null,
    buttons: [max_buttons]*Button = undefined,
    count: usize = 0,
    /// Null if the window was closed in another way.
    chosen: ?usize = null,

    /// It must stay in the same place until deinit(). The text is not
    /// copied, and "&" and "@" in it are nothing special.
    pub fn init(d: *Dialog, text: []const u8, options: Options) Error!void {
        std.debug.assert(options.buttons.len > 0 and options.buttons.len <= max_buttons);
        d.* = .{ .window = try .create(0, 0, title) };
        errdefer d.window.destroy();
        const g = &d.window.group;

        const icon: *Widget = try .create(g, .{}, options.icon.label());
        icon.style = &icon_style;
        icon.wanted = .{ .w = icon_size, .h = icon_size };

        const font = message_style.get(.label_font);
        const size = try label_text.measureWith(font, message_style.get(.label_size), text, max_width, .{ .align_wrap = true, .raw_label = true });
        const message_cell = if (size.h > max_height) long: {
            const output: *Input = try .createOutput(g, .{}, "");
            output.kind = .word_wrap;
            output.widget.wanted = .{ .w = max_width, .h = max_height };
            try output.setText(text);
            break :long grow(output);
        } else short: {
            const plain: *Widget = try .create(g, .{}, text);
            plain.style = &message_style;
            plain.flags = .{ .align_left = true, .align_inside = true, .align_wrap = true, .raw_label = true };
            // The label begins a bit to the right.
            plain.wanted = .{ .w = @min(size.w, max_width) + 8, .h = size.h };
            break :short grow(plain);
        };

        if (options.text) |default_text| {
            const field: *Input = try .create(g, .{}, "");
            field.kind = if (options.secret) .secret else .normal;
            field.columns = 36;
            try field.setText(default_text);
            field.select(default_text.len, 0);
            d.field = field;
        }

        var cells: [max_buttons + 1]layouts.Cell = undefined;
        cells[0] = grow(layouts.space);
        for (options.buttons, 0..) |label, i| {
            const b: *Button = if (i == options.default) try .createReturn(g, .{}, label) else try .create(g, .{}, label);
            b.widget.setCallback(push, d);
            b.widget.wanted.w = @max(min_button, (try b.widget.measure()).w);
            d.buttons[i] = b;
            d.count += 1;
            cells[i + 1] = fixed(b);
        }
        const top = grow(row(&.{ fixed(column(&.{fixed(icon)})), message_cell }));
        const bottom = fixed(row(cells[0 .. d.count + 1]));
        const both = [_]layouts.Cell{ top, bottom };
        const all = if (d.field) |f| [_]layouts.Cell{ top, fixed(f), bottom } else null;
        try g.setLayout(column(if (all) |*three| three else &both), .{ .spacing = 10, .border = 10 });
    }

    pub fn deinit(d: *Dialog) void {
        d.window.destroy();
    }

    /// Returns the index of the button.
    pub fn exec(d: *Dialog) Error!?usize {
        d.chosen = null;
        const callback: app.Callback = .{ .function = expired, .data = d };
        if (timeout) |seconds| try app.addTimeout(seconds, callback);
        defer app.removeTimeout(callback);
        try d.window.exec();
        return d.chosen;
    }

    fn push(w: *Widget, data: ?*anyopaque) void {
        const d: *Dialog = @ptrCast(@alignCast(data.?));
        for (d.buttons[0..d.count], 0..) |b, i| {
            if (&b.widget == w) d.chosen = i;
        }
        d.window.hide();
    }

    fn expired(data: ?*anyopaque) void {
        const d: *Dialog = @ptrCast(@alignCast(data.?));
        d.window.hide();
    }
};

/// Shows a text, and an OK button.
pub fn message(comptime format: []const u8, args: anytype) Error!void {
    return tell(.message, format, args);
}

/// The same with an exclamation mark.
pub fn alert(comptime format: []const u8, args: anytype) Error!void {
    return tell(.alert, format, args);
}

fn tell(icon: Icon, comptime format: []const u8, args: anytype) Error!void {
    const text = try std.fmt.allocPrint(app.gpa, format, args);
    defer app.gpa.free(text);
    _ = try choice(text, .{ .icon = icon, .buttons = &.{ok} });
}

/// True for yes. The enter key is for yes, escape for no.
pub fn ask(comptime format: []const u8, args: anytype) Error!bool {
    const text = try std.fmt.allocPrint(app.gpa, format, args);
    defer app.gpa.free(text);
    return try choice(text, .{ .buttons = &.{ yes, no } }) == 0;
}

/// Returns the index of the button, or null for the escape key and so on.
pub fn choice(text: []const u8, options: Options) Error!?usize {
    var d: Dialog = undefined;
    try d.init(text, options);
    defer d.deinit();
    return d.exec();
}

/// Lets the user type something. The caller owns the text and frees it with
/// app.gpa. Null for cancel.
pub fn input(text: []const u8, default_text: []const u8) Error!?[]u8 {
    return askText(text, default_text, false);
}

/// The same, but nobody can read it.
pub fn password(text: []const u8) Error!?[]u8 {
    return askText(text, "", true);
}

fn askText(text: []const u8, default_text: []const u8, secret: bool) Error!?[]u8 {
    var d: Dialog = undefined;
    try d.init(text, .{ .buttons = &.{ ok, cancel }, .text = default_text, .secret = secret });
    defer d.deinit();
    if (try d.exec() != 0) return null;
    return try app.gpa.dupe(u8, d.field.?.text());
}
