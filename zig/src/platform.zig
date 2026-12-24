// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! All that a backend has to provide. Drawing is not part of it: windows are
//! drawn into memory, and the backend only shows the pixels.
//!
//! There are X11.zig and Sdl3.zig. To add another, implement VTable, call app.dispatch()
//! with an Incoming for each event during wait(), and pass the Backend to
//! app.init().
//!
//! Places and sizes are in units, as everywhere in the toolkit. Only a Surface, what
//! present() shows of it, and a Mask are in pixels. A backend that has pixels or
//! something else translates with Units.

const std = @import("std");
const Rectangle = @import("geometry.zig").Rectangle;
const Surface = @import("Surface.zig");
const Window = @import("Window.zig");
const event = @import("event.zig");

pub const Error = error{ OutOfMemory, BackendFailed };

/// Whatever the backend uses to identify a window.
pub const Handle = enum(usize) { _ };

pub const SizeLimits = struct {
    min_w: i32 = 0,
    min_h: i32 = 0,
    /// Zero for no limit.
    max_w: i32 = 0,
    max_h: i32 = 0,
};

pub const Kind = enum {
    normal,
    /// No decorations, not handled by the window manager. For menus.
    popup,
    /// Like a popup, but never gets events.
    tooltip,
};

/// What the mouse pointer looks like. Those that a system does not have become
/// something similar.
pub const Cursor = enum {
    /// What the system uses for windows.
    default,
    arrow,
    cross,
    wait,
    /// For text.
    insert,
    hand,
    help,
    move,
    /// Up and down, and so on.
    ns,
    we,
    nwse,
    nesw,
    no,
    /// Nothing is shown.
    none,
};

pub const Options = struct {
    window: *Window,
    title: []const u8,
    /// Relative to the screen. The position is only a wish.
    rect: Rectangle,
    /// If null the system picks one.
    position: ?struct { x: i32, y: i32 },
    kind: Kind,
    /// Stay above this one. Always given for popups and tooltips.
    parent: ?Handle,
    limits: SizeLimits,
    /// setShape() comes before show(). Without a frame, and with a way to leave
    /// pixels out if the system needs to know that before.
    is_shaped: bool = false,
    has_frame: bool = true,
};

pub const State = enum { normal, minimized, maximized, fullscreen };

/// Translates between units and what the system has. Going there and back gives the
/// same, if the scale is not below 1: or else windows would move or grow by themselves.
pub const Units = struct {
    scale: f32 = 1,

    /// The scale is not exact, as in 1/1.1.
    const slack = 1.0 / 256.0;

    pub fn place(u: Units, v: i32) i32 {
        return toInt(@round(toFloat(v) * u.scale));
    }
    pub fn placeBack(u: Units, v: i32) i32 {
        return toInt(@round(toFloat(v) / u.scale));
    }
    /// Never more than the pixels that are drawn for this size.
    pub fn length(u: Units, v: i32) i32 {
        return toInt(@floor(toFloat(v) * u.scale + slack));
    }
    /// Covers all of it.
    pub fn lengthBack(u: Units, v: i32) i32 {
        return toInt(@ceil(toFloat(v) / u.scale - slack));
    }
    /// For the mouse: the unit that this is in.
    pub fn pointBack(u: Units, v: f32) i32 {
        return toInt(@floor(v / u.scale));
    }
    /// All units that this touches.
    pub fn areaBack(u: Units, r: Rectangle) Rectangle {
        const x = u.pointBack(toFloat(r.x));
        const y = u.pointBack(toFloat(r.y));
        return .init(x, y, u.lengthBack(r.right()) - x, u.lengthBack(r.bottom()) - y);
    }
    pub fn limits(u: Units, l: SizeLimits) SizeLimits {
        return .{ .min_w = u.length(l.min_w), .min_h = u.length(l.min_h), .max_w = u.length(l.max_w), .max_h = u.length(l.max_h) };
    }

    fn toFloat(v: i32) f32 {
        return @floatFromInt(v);
    }
    fn toInt(v: f32) i32 {
        return std.math.lossyCast(i32, v);
    }
};

/// Which pixels of a window are there.
pub const Mask = struct {
    width: u32,
    height: u32,
    pixels: []const bool,
};

pub const VTable = struct {
    /// If wait() also ends when something happens to the files of app.addFile(), and calls
    /// app.filesReady() then. Otherwise app looks for that itself, every 10 ms.
    waits_for_files: bool = false,
    deinit: *const fn (*anyopaque) void,
    /// The window starts out hidden.
    create: *const fn (*anyopaque, Options) Error!Handle,
    destroy: *const fn (*anyopaque, Handle) void,
    /// Also raises a window that is visible.
    show: *const fn (*anyopaque, Handle) void,
    setTitle: *const fn (*anyopaque, Handle, []const u8) Error!void,
    setLimits: *const fn (*anyopaque, Handle, SizeLimits) void,
    setRect: *const fn (*anyopaque, Handle, Rectangle) void,
    /// How many pixels a unit has in this window, or in one that is not there yet. May
    /// change; then call app.damaged = true or dispatch something. Null if always 1.
    /// app.forced_scale goes first.
    scale: ?*const fn (*anyopaque, ?Handle) f32 = null,
    /// Shows part of the surface. The rectangle is in its pixels, not empty.
    present: *const fn (*anyopaque, Handle, *const Surface, Rectangle) Error!void,
    /// Makes the text available to other programs. Copies it.
    setClipboard: *const fn (*anyopaque, event.Clipboard, []const u8) Error!void,
    /// Calls app.pasted() with the text, right away or from wait(). If there
    /// is none it does nothing.
    requestClipboard: *const fn (*anyopaque, event.Clipboard) void,
    /// While a menu is open: also report what the pointer does outside of all
    /// windows, relative to this one. Null ends that. If the system cannot do
    /// that or ends it, send grab_lost once the user turns to something else.
    grab: *const fn (*anyopaque, ?Handle) void,
    /// For when the pointer is over this window. Takes effect at once, even if
    /// the program does not wait for events soon.
    setCursor: *const fn (*anyopaque, Handle, Cursor) void,
    /// Leaves out the other pixels of the window, also for the mouse. The mask is as
    /// large as the surface is going to be. Copy it. Null if the system cannot do
    /// that; then the windows are ordinary ones.
    setShape: ?*const fn (*anyopaque, Handle, Mask) Error!void = null,
    /// May come before show(). It is only a wish; send `state` when it has happened, and when
    /// the user did it. Null if there is nothing like that.
    setState: ?*const fn (*anyopaque, Handle, State) void = null,
    /// For the title bar and lists of windows. Copy it.
    setIcon: ?*const fn (*anyopaque, Handle, *const @import("image.zig").Image) Error!void = null,
    /// Where the text cursor is, in units from the corner of the window. Input methods show
    /// what is being typed next to it. Null if the system has none.
    setTextSpot: ?*const fn (*anyopaque, Handle, Rectangle) void = null,
    /// Makes the input method forget what is being composed. The result is what it keeps of that,
    /// from app.gpa. Null if the backend never sends `composing`.
    endComposing: ?*const fn (*anyopaque, Handle) error{OutOfMemory}!?[]u8 = null,
    /// What happens to text that the user drags out of a widget. Null if it cannot
    /// leave the program; app then finds the window below the pointer itself. The
    /// result only counts for `move`.
    drag: ?*const fn (*anyopaque, Drag) Error!Below = null,
    /// The part of the screen around this point that menus may cover.
    screen: *const fn (*anyopaque, x: i32, y: i32) Rectangle,
    /// Dispatches what has arrived. If nothing has, waits until something
    /// does, wake() is called or the time is over; null means forever.
    wait: *const fn (*anyopaque, timeout_ns: ?u64) Error!void,
    /// Ends a wait(), even one that starts later. Callable from any thread.
    wake: *const fn (*anyopaque) void,
};

pub const Drag = union(enum) {
    /// Copy the text. It may still be asked for after the drop.
    start: []const u8,
    /// Relative to the screen.
    move: struct { x: i32, y: i32 },
    /// On the other program that is there. Those on own windows are up to app.
    drop,
    cancel,
};

/// What is there while something is dragged.
pub const Below = union(enum) {
    /// One of this program.
    window: *Window,
    /// If something there would take it, as far as is known. Call
    /// app.dragAccepted() when that changes.
    elsewhere: bool,
};

pub const Backend = struct {
    context: *anyopaque,
    vtable: *const VTable,
};

/// Coordinates are relative to the window.
pub const Incoming = union(enum) {
    /// The user asked to close the window.
    close,
    /// The window now is here, relative to the screen.
    rect: Rectangle,
    state: State,
    /// This part has to be shown again.
    expose: Rectangle,
    focus_in,
    focus_out,
    pointer_enter: Pointer,
    pointer_leave,
    pointer_move: Pointer,
    button: struct { at: Pointer, button: event.Button, down: bool, time_ms: u64 },
    wheel: struct { at: Pointer, dx: f32, dy: f32 },
    key: struct {
        key: event.Key,
        down: bool,
        repeated: bool = false,
        modifiers: event.Modifiers = .{},
        /// UTF-8, only for the duration of the call.
        text: []const u8 = "",
    },
    /// For systems that report typed text separately from the keys. Either
    /// use this or `text` above, but not both for the same key.
    text: []const u8,
    /// All of what the user is composing with an input method, each time it changes. Empty when
    /// that is over; what comes out of it is `text`.
    composing: Composed,
    /// Closes the menu that is open.
    grab_lost,

    pub const Pointer = struct { x: i32, y: i32, modifiers: event.Modifiers = .{} };
};

/// Not typed yet, such as sounds that are going to be Chinese or Japanese characters.
pub const Composed = struct {
    /// UTF-8. From a backend it is only for the duration of the call.
    text: []const u8 = "",
    /// Where the cursor is in it, in bytes.
    caret: usize = 0,
    /// The part that the user is choosing characters for. Empty if there is none.
    chosen: [2]usize = .{ 0, 0 },
};
