// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! What widgets get in handle(), and the details of the current event.

const std = @import("std");
const Widget = @import("Widget.zig");

pub const Event = enum {
    push,
    release,
    enter,
    leave,
    drag,
    focus,
    unfocus,
    key,
    key_up,
    /// The focus moved to another child of this group.
    focus_change,
    move,
    /// A key that the focus did not want.
    shortcut,
    deactivate,
    activate,
    hide,
    show,
    timeout,
    mouse_wheel,
    /// Alt was pressed and released with nothing in between. A menu bar opens.
    menu_key,
    /// What app.paste() asked for is in current.text.
    paste,
    /// The user composes text with an input method, and it has changed or is over: see
    /// app.composedIn(). Widgets that take text show it at the cursor, and return true. It is not
    /// part of their text. What comes out of it arrives like all that is typed.
    composing,
    /// Something is dragged over the widget, see current.dragged. True if it would
    /// take that. The innermost widget that does gets the other two events.
    dnd_drag,
    /// It is not over this widget any more, or was not dropped.
    dnd_leave,
    /// It was dropped here: current.text, and current.files if it is files. No
    /// dnd_leave follows.
    dnd_drop,
};

pub const Dragged = enum {
    /// Some systems tell only when it is dropped.
    unknown,
    text,
    files,
};

pub const Button = enum(u3) { left = 1, middle = 2, right = 3, back = 4, forward = 5 };

/// Characters are themselves (unshifted), the others match X11 keysyms.
/// Backends for other systems have to translate.
pub const Key = enum(u32) {
    none = 0,
    space = ' ',
    backspace = 0xff08,
    tab = 0xff09,
    clear = 0xff0b,
    enter = 0xff0d,
    pause = 0xff13,
    scroll_lock = 0xff14,
    escape = 0xff1b,
    home = 0xff50,
    left = 0xff51,
    up = 0xff52,
    right = 0xff53,
    down = 0xff54,
    page_up = 0xff55,
    page_down = 0xff56,
    end = 0xff57,
    print = 0xff61,
    insert = 0xff63,
    menu = 0xff67,
    num_lock = 0xff7f,
    keypad_enter = 0xff8d,
    f1 = 0xffbe,
    f2 = 0xffbf,
    f3 = 0xffc0,
    f4 = 0xffc1,
    f5 = 0xffc2,
    f6 = 0xffc3,
    f7 = 0xffc4,
    f8 = 0xffc5,
    f9 = 0xffc6,
    f10 = 0xffc7,
    f11 = 0xffc8,
    f12 = 0xffc9,
    left_shift = 0xffe1,
    right_shift = 0xffe2,
    left_ctrl = 0xffe3,
    right_ctrl = 0xffe4,
    caps_lock = 0xffe5,
    left_meta = 0xffe7,
    right_meta = 0xffe8,
    left_alt = 0xffe9,
    right_alt = 0xffea,
    delete = 0xffff,
    _,

    pub fn char(c: u21) Key {
        return @fromBackingInt(@intCast(c));
    }
    pub fn character(k: Key) ?u21 {
        const v: u32 = @backingInt(k);
        return if (' ' <= v and v < 0xff00) @intCast(v) else null;
    }
};

pub const Modifiers = packed struct(u8) {
    shift: bool = false,
    caps_lock: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    num_lock: bool = false,
    meta: bool = false,
    _: u2 = 0,
};

/// A key together with the modifiers that must be held.
pub const Shortcut = struct {
    key: Key,
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    meta: bool = false,

    /// Such as "Ctrl+Shift+S".
    pub fn write(s: Shortcut, buffer: *[64]u8) []const u8 {
        var w: std.Io.Writer = .fixed(buffer);
        s.print(&w) catch {};
        return w.buffered();
    }

    fn print(s: Shortcut, w: *std.Io.Writer) std.Io.Writer.Error!void {
        if (s.meta) try w.writeAll("Meta+");
        if (s.alt) try w.writeAll("Alt+");
        if (s.ctrl) try w.writeAll("Ctrl+");
        if (s.shift) try w.writeAll("Shift+");
        if (s.key != .space) if (s.key.character()) |c| {
            if (c < 128) return w.writeByte(std.ascii.toUpper(@intCast(c)));
            return w.print("{u}", .{c});
        };
        const name = std.enums.tagName(Key, s.key) orelse return w.writeAll("?");
        for (name, 0..) |c, i| try w.writeByte(if (c == '_') ' ' else if (i == 0) std.ascii.toUpper(c) else c);
    }
};

/// The two places for copied text. X11 programs put the selected text into
/// `primary`, and the middle mouse button inserts it. Backends for systems
/// without one may ignore it.
pub const Clipboard = enum { clipboard, primary };

/// Valid while a widget handles an event. x and y are relative to it.
pub const State = struct {
    x: i32 = 0,
    y: i32 = 0,
    x_root: i32 = 0,
    y_root: i32 = 0,
    /// How far the wheel turned; up and left are negative.
    dx: f32 = 0,
    dy: f32 = 0,
    modifiers: Modifiers = .{},
    /// One bit per held mouse button.
    buttons: u8 = 0,
    button: Button = .left,
    /// Zero for the first click, 1 for a double click, and so on.
    clicks: u32 = 0,
    /// Not moved or held long since the button went down.
    is_click: bool = false,
    key: Key = .none,
    key_repeated: bool = false,
    /// What the key types, in UTF-8.
    text: []const u8 = "",
    dragged: Dragged = .unknown,
    /// The paths that were dropped. Then `text` has them, too, one in each line.
    files: []const []const u8 = &.{},
    /// Where the dragged text is from, if that is a widget of this program.
    dragged_from: ?*Widget = null,

    /// The key as one ASCII character, also if held modifiers keep it from
    /// typing that.
    pub fn letter(s: *const State) ?u8 {
        const m = s.modifiers;
        if (s.text.len == 1 and ' ' <= s.text[0] and s.text[0] < 127) return s.text[0];
        if (!m.ctrl and !m.alt and !m.meta) return null;
        const c = s.key.character() orelse return null;
        return if (c < 127) @intCast(c) else null;
    }
};
