// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! The state of the toolkit: event loop, timeouts, focus, and which widget
//! gets each event. All of it belongs to the thread that called init(),
//! except for awake().

const std = @import("std");
const builtin = @import("builtin");
const platform = @import("platform.zig");
const event = @import("event.zig");
const Event = event.Event;
const Widget = @import("Widget.zig");
const Window = @import("Window.zig");
const Popup = @import("Popup.zig");
const SharedImage = @import("SharedImage.zig");
const Tooltip = @import("Tooltip.zig");
const Fonts = @import("fonts.zig").Fonts;
const Rectangle = @import("geometry.zig").Rectangle;

/// What `zig build -Dbackend` chose.
const default_backend = @import("build_options").backend;

pub const Error = platform.Error;
pub const InitError = Error || error{ NoDisplay, UnsupportedDisplay, NoFontFound, NoBackend };

pub const Options = struct {
    /// If null, the one that was chosen when building. app.deinit() also ends
    /// the backend.
    backend: ?platform.Backend = null,
    /// Absolute paths, searched before the system's fonts.
    font_dirs: []const []const u8 = &.{},
    /// Pixels per unit, instead of what the system says. The user can also set
    /// FLTK_SCALING_FACTOR in the environment, which goes before this.
    scale: ?f32 = null,
    /// Desktops use it to find out which program a window belongs to: it should be the
    /// name of its .desktop file.
    class: [:0]const u8 = "fltk",
    /// See setRightToLeft().
    right_to_left: bool = false,
};

pub var gpa: std.mem.Allocator = undefined;
pub var io: std.Io = undefined;
pub var fonts: Fonts = undefined;
pub var backend: platform.Backend = undefined;
/// From the options or the environment, for backends.
pub var forced_scale: ?f32 = null;
pub var class: [:0]const u8 = "fltk";

/// Change it with setRightToLeft().
pub var right_to_left: bool = false;

/// The current event.
pub var current: event.State = .{};

/// The visible ones, last used first.
pub var windows: std.ArrayList(*Window) = .empty;
/// Something may need layout or drawing.
pub var damaged: bool = false;

var focus_widget: ?*Widget = null;
var pushed_widget: ?*Widget = null;
var below_mouse: ?*Widget = null;
/// Alt was pressed, and nothing else happened since.
var alt_alone: bool = false;
var modal_widget: ?*Widget = null;
var exit_modal_flag: bool = false;
/// A menu is open, so the focus stays where it is.
var grabbed: bool = false;
var paste_target: ?*Widget = null;
/// Was edited, and will call back when the focus leaves it.
var pending_callback: ?*Widget = null;
var failure: ?Error = null;
/// The window that the system gives the keyboard to.
var focus_window: ?*Window = null;
/// The window that the current event came to.
pub var event_window: ?*Window = null;
/// The one that the mouse is over.
var pointer_window: ?*Window = null;
var cursor_override: ?platform.Cursor = null;
/// What the backend was told last.
var shown_cursor: ?struct { window: *Window, cursor: platform.Cursor } = null;

/// Something that the user drags out of a widget.
const Drag = struct {
    /// Where the pointer events go meanwhile.
    window: *Window,
    source: ?*Widget,
    what: Dropped,
    /// For what is dragged.
    arena: std.heap.ArenaAllocator,
    /// The window of this program that it is over.
    over: ?*Window = null,
    accepted: bool = false,
};
var drag: ?Drag = null;
/// Would take what is dragged.
var drop_target: ?*Widget = null;
/// The innermost one so far.
var drop_found: ?*Widget = null;

/// What the user is composing, and for which widget.
var composed: platform.Composed = .{};
var composed_bytes: std.ArrayList(u8) = .empty;
var composed_in: ?*Widget = null;
/// Another one for each change.
pub var composed_id: u32 = 0;
/// Gets what the input method keeps when it is interrupted.
var kept_for: ?*Widget = null;
/// Is going to get the focus, unless it goes away before that.
var next_focus: ?*Widget = null;

const Push = struct { x: i32 = 0, y: i32 = 0, time_ms: u64 = 0, button: event.Button = .left };
var last_push: Push = .{};

pub fn init(allocator: std.mem.Allocator, io_: std.Io, options: Options) InitError!void {
    gpa = allocator;
    io = io_;
    forced_scale = if (wantedScale() orelse options.scale) |v| std.math.clamp(v, 1, largest_scale) else null;
    class = options.class;
    fonts = try .init(gpa, io, options.font_dirs);
    errdefer fonts.deinit();
    backend = options.backend orelse switch (default_backend) {
        .x11 => try @import("X11.zig").create(gpa),
        .sdl3 => try @import("Sdl3.zig").create(gpa),
        .none => return error.NoBackend,
    };
    right_to_left = options.right_to_left;
    windows = .empty;
    timeouts = .empty;
    checks = .empty;
    idle = .empty;
    next_idle = 0;
    watched = .empty;
    current = .{};
    damaged = false;
    focus_widget = null;
    pushed_widget = null;
    below_mouse = null;
    alt_alone = false;
    modal_widget = null;
    focus_window = null;
    event_window = null;
    pointer_window = null;
    cursor_override = null;
    shown_cursor = null;
    text_spot = null;
    sent_spot = null;
    last_push = .{};
    grabbed = false;
    paste_target = null;
    pending_callback = null;
    failure = null;
    drag = null;
    drop_target = null;
    drop_found = null;
    composed = .{};
    composed_bytes = .empty;
    composed_in = null;
    kept_for = null;
    next_focus = null;
}

const largest_scale = 16;

fn wantedScale() ?f32 {
    if (!builtin.link_libc) return null;
    const v = std.fmt.parseFloat(f32, std.mem.span(std.c.getenv("FLTK_SCALING_FACTOR") orelse return null)) catch return null;
    return if (std.math.isFinite(v) and 0 < v) v else null;
}

/// How many pixels a unit has in this window. Only matters for drawing into a Surface
/// of your own. If the window is not shown yet, or null, it is what new ones get.
pub fn scaleOf(window: ?*const Window) f32 {
    const call = backend.vtable.scale orelse return 1;
    const v = call(backend.context, if (window) |w| w.handle else null);
    return if (std.math.isFinite(v)) std.math.clamp(v, 1, largest_scale) else 1;
}

/// Destroy all windows first.
pub fn deinit() void {
    Tooltip.deinit();
    std.debug.assert(windows.items.len == 0);
    windows.deinit(gpa);
    SharedImage.deinit();
    timeouts.deinit(gpa);
    checks.deinit(gpa);
    idle.deinit(gpa);
    watched.deinit(gpa);
    composed_bytes.deinit(gpa);
    backend.vtable.deinit(backend.context);
    fonts.deinit();
}

// The loop

/// Until all windows are closed.
pub fn run() Error!void {
    while (0 < windows.items.len) try wait(null);
}

/// Handles events that have arrived, without waiting for more.
pub fn check() Error!void {
    try wait(0);
}

/// Draws what has changed, then waits for events or timeouts and handles them.
pub fn wait(seconds: ?f64) Error!void {
    var i: usize = checks.items.len;
    while (0 < i) {
        i -= 1;
        // A check may remove itself or others.
        if (i < checks.items.len) checks.items[i].call();
    }
    try flush();

    var limit: ?i96 = if (seconds) |s| toNs(s) else null;
    if (0 < timeouts.items.len) {
        const left = @max(0, timeouts.items[0].deadline - now());
        limit = if (limit) |l| @min(l, left) else left;
    }
    if (0 < idle.items.len and !in_idle) limit = 0;
    const looks = 0 < watched.items.len and !backend.vtable.waits_for_files;
    if (looks) limit = @min(limit orelse file_interval, file_interval);
    try backend.vtable.wait(backend.context, if (limit) |l| std.math.lossyCast(u64, l) else null);
    if (looks) try lookAtFiles();

    const time = now();
    while (0 < timeouts.items.len and timeouts.items[0].deadline <= time) {
        const t = timeouts.orderedRemove(0);
        last_deadline = t.deadline;
        t.callback.call();
    }
    last_deadline = null;
    // Not again from inside of one that calls check().
    if (0 < idle.items.len and !in_idle) {
        in_idle = true;
        defer in_idle = false;
        // One after the other. It may remove itself, or any others.
        next_idle %= idle.items.len;
        const callback = idle.items[next_idle];
        next_idle += 1;
        callback.call();
    }
    if (failure) |err| {
        failure = null;
        return err;
    }
    try flush();
}

/// For handle() and callbacks, which cannot return errors: wait() and run()
/// will return this one.
pub fn fail(err: Error) void {
    if (failure == null) failure = err;
}

/// Makes wait() return soon. The only function that other threads may call.
pub fn awake() void {
    backend.vtable.wake(backend.context);
}

/// Lays out, draws and shows everything that has changed.
pub fn flush() Error!void {
    if (!damaged) return;
    damaged = false;
    for (windows.items) |w| try w.flush();
    sendTextSpot();
}

/// For widgets that take text: where the cursor is, from their own corner. Call it from draw().
/// It only counts for the widget with the focus. Input methods show their windows there. While
/// something is composed it is better if this is where that starts, or the chosen part of it, as
/// then the window does not move all the time.
pub fn setTextSpot(w: *Widget, r: Rectangle) void {
    if (focus_widget == w) text_spot = .{ .widget = w, .rect = r };
}

var text_spot: ?struct { widget: *Widget, rect: Rectangle } = null;
var sent_spot: ?struct { window: *Window, rect: Rectangle } = null;

/// After all is in its place.
fn sendTextSpot() void {
    const send_to = backend.vtable.setTextSpot orelse return;
    const spot = text_spot orelse return;
    if (focus_widget != spot.widget) return;
    const window = spot.widget.topWindow() orelse return;
    const handle = window.handle orelse return;
    var r = spot.rect;
    var w = spot.widget;
    while (w.parentWidget()) |p| : (w = p) r = r.moved(w.rect.x, w.rect.y);
    if (sent_spot) |s| if (s.window == window and s.rect.eql(r)) return;
    sent_spot = .{ .window = window, .rect = r };
    send_to(backend.context, handle, r);
}

// Text that is being composed

/// What the user is composing with an input method, if that is in this widget. Valid until the next
/// event. See Event.composing.
pub fn composedIn(w: *const Widget) ?platform.Composed {
    return if (composed_in == w) composed else null;
}

fn compose(window: *Window, new: platform.Composed) void {
    if (new.text.len == 0) {
        const w = composed_in orelse return;
        composed_in = null;
        _ = w.handle(.composing);
        return;
    }
    const w = focus_widget orelse return;
    if (grabbed or drag != null or w.topWindow() != window or outsideModal(w)) return;
    composed_bytes.clearRetainingCapacity();
    composed_bytes.appendSlice(gpa, new.text) catch |err| return fail(err);
    const len = new.text.len;
    composed = .{
        .text = composed_bytes.items,
        .caret = @min(new.caret, len),
        .chosen = .{ @min(new.chosen[0], len), @min(@max(new.chosen[0], new.chosen[1]), len) },
    };
    composed_in = w;
    composed_id +%= 1;
    if (!w.handle(.composing) and composed_in == w) composed_in = null;
}

/// If the user is composing something this ends it, as when they click somewhere. The input method
/// decides if that is typed or lost. This may call back.
pub fn endComposing() void {
    keepComposed(stopComposing());
}

/// Returns what the input method wants to keep. Nothing calls back.
fn stopComposing() ?[]u8 {
    const w = composed_in orelse return null;
    composed_in = null;
    kept_for = w;
    const rest = tellComposingEnds(w);
    _ = w.handle(.composing);
    return rest;
}

fn tellComposingEnds(w: *Widget) ?[]u8 {
    const call = backend.vtable.endComposing orelse return null;
    const window = w.topWindow() orelse return null;
    return call(backend.context, window.handle orelse return null) catch |err| {
        fail(err);
        return null;
    };
}

fn keepComposed(rest: ?[]u8) void {
    const text = rest orelse return;
    defer gpa.free(text);
    const w = kept_for orelse return;
    kept_for = null;
    const saved = .{ current.key, current.key_repeated, current.modifiers, current.text };
    defer current.key, current.key_repeated, current.modifiers, current.text = saved;
    current.key = .none;
    current.key_repeated = false;
    current.modifiers = .{};
    current.text = text;
    _ = w.handle(.key);
}

pub fn redraw() void {
    for (windows.items) |w| w.widget().redraw();
}

/// How often restyle() was called, for windows that are not shown now.
pub var restyled: u32 = 0;

/// Call this after changing styles that existing widgets have. They are measured and drawn again.
pub fn restyle() void {
    restyled +%= 1;
    for (windows.items) |w| w.restyle();
}

/// For languages such as Hebrew and Arabic: menus, columns, and widgets in rows begin at the
/// right. Then "left" in a layout, an alignment or a side means where things begin, and "right"
/// where they end. Widgets that were placed by their coordinates stay there, and the direction
/// of a text depends on what is in it.
pub fn setRightToLeft(on: bool) void {
    if (on == right_to_left) return;
    right_to_left = on;
    restyle();
}

/// The current key, with .left for the arrow that goes back to where things begin.
pub fn readingKey() event.Key {
    if (!right_to_left) return current.key;
    return switch (current.key) {
        .left => .right,
        .right => .left,
        else => |key| key,
    };
}

// Timeouts and checks

pub const Callback = struct {
    function: *const fn (?*anyopaque) void,
    data: ?*anyopaque = null,

    fn call(c: Callback) void {
        c.function(c.data);
    }
    fn eql(a: Callback, b: Callback) bool {
        return a.function == b.function and a.data == b.data;
    }
};

const Timeout = struct { deadline: i96, callback: Callback };
var timeouts: std.ArrayList(Timeout) = .empty;
var last_deadline: ?i96 = null;
var checks: std.ArrayList(Callback) = .empty;

pub fn now() i96 {
    return std.Io.Clock.awake.now(io).nanoseconds;
}
fn toNs(seconds: f64) i96 {
    return @intFromFloat(std.math.clamp(seconds, 0, 1e9) * std.time.ns_per_s);
}

/// Calls back once.
pub fn addTimeout(seconds: f64, callback: Callback) error{OutOfMemory}!void {
    try insertTimeout(now() + toNs(seconds), callback);
}

/// The same at a time of now().
pub fn addTimeoutAt(deadline: i96, callback: Callback) error{OutOfMemory}!void {
    try insertTimeout(deadline, callback);
}

/// From within a timeout: counts from when that was due, so that repeating
/// ones do not drift.
pub fn repeatTimeout(seconds: f64, callback: Callback) error{OutOfMemory}!void {
    const time = now();
    const base = last_deadline orelse time;
    const late_limit = 50 * std.time.ns_per_ms;
    var deadline = base + toNs(seconds);
    if (deadline < time - late_limit) deadline = time;
    try insertTimeout(deadline, callback);
}

fn insertTimeout(deadline: i96, callback: Callback) error{OutOfMemory}!void {
    var i = timeouts.items.len;
    while (0 < i and deadline < timeouts.items[i - 1].deadline) i -= 1;
    try timeouts.insert(gpa, i, .{ .deadline = deadline, .callback = callback });
}

pub fn hasTimeout(callback: Callback) bool {
    for (timeouts.items) |t| if (t.callback.eql(callback)) return true;
    return false;
}

pub fn removeTimeout(callback: Callback) void {
    var i = timeouts.items.len;
    while (0 < i) {
        i -= 1;
        if (timeouts.items[i].callback.eql(callback)) _ = timeouts.orderedRemove(i);
    }
}

/// Calls back each time before the loop waits.
pub fn addCheck(callback: Callback) error{OutOfMemory}!void {
    try checks.append(gpa, callback);
}

pub fn removeCheck(callback: Callback) void {
    var i = checks.items.len;
    while (0 < i) {
        i -= 1;
        if (checks.items[i].eql(callback)) _ = checks.orderedRemove(i);
    }
}

/// Calls back again and again while there is nothing else to do. Each call should only take a
/// moment, as events wait for it. If there are several they take turns. Remove it when the work is
/// done, because until then the program never sleeps.
pub fn addIdle(callback: Callback) error{OutOfMemory}!void {
    try idle.append(gpa, callback);
}

pub fn hasIdle(callback: Callback) bool {
    return for (idle.items) |c| {
        if (c.eql(callback)) break true;
    } else false;
}

pub fn removeIdle(callback: Callback) void {
    var i = idle.items.len;
    while (0 < i) {
        i -= 1;
        if (!idle.items[i].eql(callback)) continue;
        _ = idle.orderedRemove(i);
        if (i < next_idle) next_idle -= 1;
    }
}

var idle: std.ArrayList(Callback) = .empty;
var next_idle: usize = 0;
var in_idle = false;

// Files, pipes and sockets

/// Not on Windows, where these are not all of the same kind. There use a thread and awake().
pub const can_watch_files = builtin.os.tag != .windows;

pub const FileEvents = packed struct { read: bool = false, write: bool = false };

pub const FileCallback = struct {
    function: *const fn (file: std.posix.fd_t, data: ?*anyopaque) void,
    data: ?*anyopaque = null,
};

const Watched = struct { file: std.posix.fd_t, events: FileEvents, callback: FileCallback };

var watched: std.ArrayList(Watched) = .empty;
const file_interval = 10 * std.time.ns_per_ms;

/// Calls back when reading or writing would not have to wait, and that includes the end of the
/// file and errors. Do read or write then, or it calls again at once. Each file has one
/// callback for each kind of event; this replaces older ones. Remove it before closing the
/// file.
pub fn addFile(file: std.posix.fd_t, events: FileEvents, callback: FileCallback) error{OutOfMemory}!void {
    if (!can_watch_files) @compileError("see can_watch_files");
    try watched.ensureUnusedCapacity(gpa, 1);
    removeFile(file, events);
    watched.appendAssumeCapacity(.{ .file = file, .events = events, .callback = callback });
}

pub fn removeFile(file: std.posix.fd_t, events: FileEvents) void {
    var i = watched.items.len;
    while (0 < i) {
        i -= 1;
        const w = &watched.items[i];
        if (w.file != file) continue;
        if (events.read) w.events.read = false;
        if (events.write) w.events.write = false;
        if (!w.events.read and !w.events.write) _ = watched.orderedRemove(i);
    }
}

/// For backends: what to wait for, after some of their own.
pub fn listFiles(own: []const std.posix.pollfd) error{OutOfMemory}![]std.posix.pollfd {
    const all = try gpa.alloc(std.posix.pollfd, own.len + watched.items.len);
    @memcpy(all[0..own.len], own);
    for (all[own.len..], watched.items) |*p, w| {
        var events: @FieldType(std.posix.pollfd, "events") = 0;
        if (w.events.read) events |= std.posix.POLL.IN;
        if (w.events.write) events |= std.posix.POLL.OUT;
        p.* = .{ .fd = w.file, .events = events, .revents = 0 };
    }
    return all;
}

/// For backends: calls back. Give it that part of the list from listFiles().
pub fn filesReady(list: []const std.posix.pollfd) void {
    const POLL = std.posix.POLL;
    for (list) |p| {
        if (p.revents == 0) continue;
        if (p.revents & POLL.NVAL != 0) {
            // It was closed, and would never let the program sleep again.
            removeFile(p.fd, .{ .read = true, .write = true });
            continue;
        }
        const failed = p.revents & (POLL.ERR | POLL.HUP) != 0;
        // Those before may have removed it.
        const w = for (watched.items) |w| {
            if (w.file != p.fd) continue;
            if (w.events.read and p.events & POLL.IN != 0 and (failed or p.revents & POLL.IN != 0)) break w;
            if (w.events.write and p.events & POLL.OUT != 0 and (failed or p.revents & POLL.OUT != 0)) break w;
        } else continue;
        w.callback.function(w.file, w.callback.data);
    }
}

fn lookAtFiles() Error!void {
    if (!can_watch_files) return;
    const list = try listFiles(&.{});
    defer gpa.free(list);
    _ = std.posix.poll(list, 0) catch return error.BackendFailed;
    filesReady(list);
}

// Which widgets have the focus, the mouse and so on

pub fn focus() ?*Widget {
    return focus_widget;
}
/// The widget that got the last push; it also gets the drags and the release.
pub fn pushed() ?*Widget {
    return pushed_widget;
}
pub fn belowMouse() ?*Widget {
    return below_mouse;
}
pub fn modal() ?*Widget {
    return modal_widget;
}

pub fn setFocus(target: ?*Widget) void {
    if (composed_in != null and target != focus_widget) {
        // The widget gets what is kept while it still has the focus, as it may finish something
        // when it loses that. This may call back.
        next_focus = target;
        endComposing();
        if (target != null and next_focus == null) return;
        next_focus = null;
    }
    // Last, as the callback may do anything.
    defer if (pending_callback != focus_widget) callPending();
    const old = focus_widget;
    if (target == old) return;
    focus_widget = target;
    var lost = old;
    while (lost) |w| : (lost = w.parentWidget()) {
        if (target) |t| if (w.contains(t)) break;
        w.flags.focused = false;
        _ = w.handle(.unfocus);
    }
    const w = target orelse return;
    // Widgets should not think that a key moved the focus.
    const key = current.key;
    current.key = .none;
    defer current.key = key;
    if (w.topWindow()) |window| raise(window);
    _ = w.handle(.focus);
    w.flags.focused = true;
    var parent = w.parentWidget();
    while (parent) |p| : (parent = p.parentWidget()) {
        p.flags.focused = true;
        _ = p.handle(.focus_change);
    }
}

/// The widget calls back when it loses the focus.
pub fn setPendingCallback(w: *Widget) void {
    if (pending_callback != w) callPending();
    pending_callback = w;
}
/// If the callback of a widget in here is still to come.
pub fn isCallbackPending(inside: *const Widget) bool {
    return inside.containsOptional(pending_callback);
}
/// True if it was waiting to call back.
pub fn cancelPendingCallback(w: *Widget) bool {
    if (pending_callback != w) return false;
    pending_callback = null;
    return true;
}
pub fn callPending() void {
    const w = pending_callback orelse return;
    pending_callback = null;
    w.doCallback();
}

pub fn setBelowMouse(target: ?*Widget) void {
    var old = below_mouse;
    if (target == old) return;
    below_mouse = target;
    while (old) |w| : (old = w.parentWidget()) {
        if (target) |t| if (w.contains(t)) break;
        w.flags.highlight = false;
        _ = w.handle(.leave);
    }
}

pub fn setPushed(target: ?*Widget) void {
    pushed_widget = target;
}

/// Events for anything outside of this widget will go to it instead.
pub fn setModal(target: ?*Widget) void {
    Tooltip.exit();
    modal_widget = target;
    exit_modal_flag = false;
    fixFocus();
}

/// Sends all events to the widget and leaves the focus alone. For menus.
/// Returns what endGrab() needs.
pub fn beginGrab(target: *Widget, handle: platform.Handle) ?*Widget {
    // The keys are not going to the input method then.
    endComposing();
    cancelDrag();
    Tooltip.dismiss();
    const saved = modal_widget;
    modal_widget = target;
    grabbed = true;
    backend.vtable.grab(backend.context, handle);
    return saved;
}
pub fn endGrab(saved: ?*Widget) void {
    backend.vtable.grab(backend.context, null);
    modal_widget = saved;
    grabbed = false;
    exit_modal_flag = false;
    fixFocus();
}

/// Makes Window.exec() return.
pub fn exitModal() void {
    exit_modal_flag = true;
}
pub fn exitingModal() bool {
    return exit_modal_flag;
}

/// Forgets a widget that is going away or was hidden.
pub fn forget(w: *Widget) void {
    Tooltip.forget(w);
    if (w.containsOptional(composed_in)) {
        const from = composed_in.?;
        composed_in = null;
        if (tellComposingEnds(from)) |text| gpa.free(text);
    }
    if (w.containsOptional(kept_for)) kept_for = null;
    if (w.containsOptional(next_focus)) next_focus = null;
    if (w.containsOptional(pushed_widget)) pushed_widget = null;
    if (w.containsOptional(below_mouse)) {
        below_mouse = null;
        current.is_click = false;
    }
    if (w.containsOptional(focus_widget)) focus_widget = null;
    if (w.containsOptional(paste_target)) paste_target = null;
    if (w.containsOptional(drop_target)) drop_target = null;
    if (w.containsOptional(drop_found)) drop_found = null;
    if (w.containsOptional(current.dragged_from)) current.dragged_from = null;
    if (drag) |*d| if (w.containsOptional(d.source)) {
        d.source = null;
    };
    if (w.asWindow()) |window| {
        if (drag) |*d| {
            if (d.over == window) d.over = null;
            // Nothing would tell when the button is released.
            if (d.window == window) cancelDrag();
        }
        if (focus_window == window) focus_window = null;
        if (event_window == window) event_window = null;
        if (pointer_window == window) pointer_window = null;
        if (sent_spot) |s| if (s.window == window) {
            sent_spot = null;
        };
        if (shown_cursor) |s| if (s.window == window) {
            shown_cursor = null;
        };
    }
    if (modal_widget == w) {
        modal_widget = null;
        exitModal();
    }
}

/// Moves the window to the front of the list.
fn raise(window: *Window) void {
    const i = std.mem.indexOfScalar(*Window, windows.items, window) orelse return;
    std.mem.copyBackwards(*Window, windows.items[1 .. i + 1], windows.items[0..i]);
    windows.items[0] = window;
}

fn fixFocus() void {
    if (grabbed) return;
    const window = focus_window orelse return setFocus(null);
    const w = modal_widget orelse window.widget();
    if (w.containsOptional(focus_widget)) return;
    const key = current.key;
    current.key = .none;
    defer current.key = key;
    if (!w.takeFocus()) setFocus(null);
}

fn outsideModal(target: ?*Widget) bool {
    const m = modal_widget orelse return false;
    var w = target;
    while (w) |v| {
        if (v == m) return false;
        w = v.parentWidget() orelse if (v.asWindow()) |window|
            (if (window.child_of) |o| o.widget() else null)
        else
            null;
    }
    return true;
}

// Events

/// Shows this one over all windows of the program, at once, until this is called
/// with null. For work that takes long: setCursor(.wait).
pub fn setCursor(cursor: ?platform.Cursor) void {
    cursor_override = cursor;
    updateCursor();
}

/// Tells the backend if the pointer should look different now.
pub fn updateCursor() void {
    const window = pointer_window orelse return;
    const handle = window.handle orelse return;
    var cursor = cursor_override orelse if (grabbed)
        .default
    else if (drag) |d|
        @as(platform.Cursor, if (d.accepted) .hand else .no)
    else
        cursorOf(pushed_widget orelse below_mouse);
    if (cursor == .picture and cursor.picture.isEmpty()) cursor = .default;
    if (shown_cursor) |s| if (s.window == window and s.cursor.eql(cursor)) return;
    shown_cursor = .{ .window = window, .cursor = cursor };
    backend.vtable.setCursor(backend.context, handle, cursor);
}

fn cursorOf(target: ?*Widget) platform.Cursor {
    var from = target;
    while (from) |w| : (from = w.parentWidget()) if (w.cursor) |cursor| {
        return if (w.reallyActive()) cursor else .default;
    };
    return .default;
}

/// Backends call this for each thing that happens.
pub fn dispatch(window: *Window, incoming: platform.Incoming) void {
    if (window.kind == .tooltip) switch (incoming) {
        .rect, .expose => {},
        else => return,
    };
    switch (incoming) {
        .button, .wheel, .key, .text, .composing, .focus_out => Tooltip.dismiss(),
        else => {},
    }
    const was_alone = alt_alone;
    switch (incoming) {
        .key => |k| {
            const m = k.modifiers;
            alt_alone = k.down and !k.repeated and k.key == .left_alt and current.buttons == 0 and !m.ctrl and !m.shift and !m.meta;
        },
        // A window manager that uses alt with the mouse takes the pointer away.
        .button, .wheel, .text, .composing, .focus_in, .focus_out, .pointer_leave, .rect => alt_alone = false,
        else => {},
    }
    defer updateCursor();
    if (incoming == .button and incoming.button.down and composed_in != null) {
        endComposing();
        // That may have called back.
        if (std.mem.indexOfScalar(*Window, windows.items, window) == null) return;
    }
    switch (incoming) {
        .close => if (!outsideModal(window.widget())) window.widget().doCallback(),
        .rect => |r| window.systemMoved(r),
        .state => |new| window.state = new,
        .expose => |r| window.exposed(r),
        .focus_in => {
            focus_window = window;
            fixFocus();
        },
        .focus_out => if (focus_window == window) {
            focus_window = null;
            fixFocus();
        },
        .pointer_enter => |p| {
            pointer(window, p);
            _ = send(.enter, window);
        },
        .pointer_leave => {
            _ = send(.leave, window);
            // The system shows its own elsewhere.
            if (drag == null) {
                pointer_window = null;
                shown_cursor = null;
            }
        },
        .pointer_move => |p| {
            pointer(window, p);
            _ = send(.move, window);
        },
        .button => |b| {
            pointer(window, b.at);
            if (1000 < b.time_ms -% last_push.time_ms) current.is_click = false;
            const bit = @as(u8, 1) << @backingInt(b.button);
            if (b.down) {
                const again = current.is_click and last_push.button == b.button;
                current.clicks = if (again) current.clicks + 1 else 0;
                current.is_click = true;
                last_push = .{ .x = current.x_root, .y = current.y_root, .time_ms = b.time_ms, .button = b.button };
                current.buttons |= bit;
            } else {
                current.buttons &= ~bit;
            }
            current.button = b.button;
            _ = send(if (b.down) .push else .release, window);
        },
        .wheel => |v| {
            pointer(window, v.at);
            current.dx = v.dx;
            current.dy = v.dy;
            _ = send(.mouse_wheel, window);
        },
        .key => |k| {
            current.key = k.key;
            current.key_repeated = k.repeated;
            current.modifiers = k.modifiers;
            current.text = k.text;
            current.is_click = false;
            const used = send(if (k.down) .key else .key_up, window);
            if (!used and !k.down and k.key == .left_alt and was_alone) _ = send(.menu_key, window);
            current.text = "";
            current.key = .none;
        },
        .text => |text| {
            current.key = .none;
            current.key_repeated = false;
            current.modifiers = .{};
            current.text = text;
            current.is_click = false;
            _ = send(.key, window);
            current.text = "";
        },
        .composing => |new| compose(window, new),
        .grab_lost => if (Popup.active) |p| p.cancel() else if (grabbed) exitModal(),
    }
}

/// Offers the current key to the shortcuts of all widgets.
pub fn tryShortcut() bool {
    const window = event_window orelse return false;
    const top = window.widget();
    return (if (outsideModal(top)) modal_widget.? else top).send(.shortcut);
}

// The clipboard

pub fn copy(text: []const u8, to: event.Clipboard) Error!void {
    try backend.vtable.setClipboard(backend.context, to, text);
}

/// The widget will get .paste, now or later, if there is any text.
pub fn paste(target: *Widget, source: event.Clipboard) void {
    paste_target = target;
    backend.vtable.requestClipboard(backend.context, source);
}

/// Backends call this with the text that was requested.
pub fn pasted(text: []const u8) void {
    const target = paste_target orelse return;
    paste_target = null;
    const saved = current.text;
    current.text = text;
    defer current.text = saved;
    _ = target.handle(.paste);
}

// Drag and drop

/// Lets the user drag this text to some other place, from now until the mouse
/// button is released. Call it for .drag, and return true. The widget gets no more
/// events for this push, not even .release.
pub fn startDrag(source: *Widget, text: []const u8) Error!void {
    if (0 < text.len) try beginDrag(source, .{ .text = text });
}

/// The same for files and directories. Other programs are only asked to copy them.
/// Widgets that take text get the paths, one in each line.
pub fn startDragFiles(source: *Widget, paths: []const []const u8) Error!void {
    try beginDrag(source, .{ .files = paths });
}

fn beginDrag(source: *Widget, what: Dropped) Error!void {
    if (drag != null or grabbed or current.buttons == 0) return;
    const window = event_window orelse return;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const copied: Dropped = switch (what) {
        .text => |text| .{ .text = try arena.allocator().dupe(u8, text) },
        .files => |paths| .{ .files = try absolutePaths(arena.allocator(), paths) },
    };
    if (copied == .files and copied.files.len == 0) return arena.deinit();
    if (backend.vtable.drag) |call| _ = try call(backend.context, .{ .start = copied });
    Tooltip.dismiss();
    pushed_widget = null;
    current.is_click = false;
    drag = .{ .window = window, .source = source, .what = copied, .arena = arena };
    setBelowMouse(null);
    dragTo();
}

/// Other programs are in other directories. Leaves out what is no path.
fn absolutePaths(arena: std.mem.Allocator, paths: []const []const u8) Error![]const []const u8 {
    var all: std.ArrayList([]const u8) = .empty;
    var here: ?[]const u8 = null;
    for (paths) |path| {
        if (path.len == 0) continue;
        if (std.fs.path.isAbsolute(path)) {
            try all.append(arena, try arena.dupe(u8, path));
            continue;
        }
        if (here == null) here = std.Io.Dir.cwd().realPathFileAlloc(io, ".", arena) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // It was removed, and then there is nothing in it.
            else => continue,
        };
        try all.append(arena, try std.fs.path.join(arena, &.{ here.?, path }));
    }
    return all.items;
}

pub fn cancelDrag() void {
    endDrag(false);
}

/// Widgets get no events of the mouse and keyboard until it is over.
fn dragging(e: Event) void {
    switch (e) {
        .enter, .move, .drag => dragTo(),
        .release => if (current.buttons == 0) {
            dragTo();
            endDrag(true);
        },
        .key => if (current.key == .escape) cancelDrag(),
        else => {},
    }
}

fn dragTo() void {
    const x = current.x_root;
    const y = current.y_root;
    const d = drag orelse return;
    const below: platform.Below = if (backend.vtable.drag) |call|
        call(backend.context, .{ .move = .{ .x = x, .y = y } }) catch |err| return fail(err)
    else if (windowAt(x, y)) |window|
        .{ .window = window }
    else
        .{ .elsewhere = false };
    const accepted = switch (below) {
        .window => |window| offer(window, x, y, kindOf(d.what), d.source),
        .elsewhere => |accepted| elsewhere: {
            dragLeave();
            break :elsewhere accepted;
        },
    };
    // The widgets may have ended it.
    if (drag) |*still| {
        still.over = if (below == .window and accepted) below.window else null;
        still.accepted = accepted;
    }
}

fn kindOf(what: Dropped) event.Dragged {
    return switch (what) {
        .text => .text,
        .files => .files,
    };
}

fn windowAt(x: i32, y: i32) ?*Window {
    for (windows.items) |window| {
        if (window.kind == .normal and window.widget().rect.contains(x, y)) return window;
    }
    return null;
}

fn endDrag(dropping: bool) void {
    var d = drag orelse return;
    drag = null;
    defer d.arena.deinit();
    if (backend.vtable.drag) |call| {
        const what: platform.Drag = if (dropping and d.over == null) .drop else .cancel;
        if (call(backend.context, what)) |_| {} else |err| fail(err);
    }
    const x = current.x_root;
    const y = current.y_root;
    const window = if (dropping) d.over else null;
    if (window) |over| {
        _ = give(over, x, y, d.what, d.source);
    } else dragLeave();
    // That it left the window was not told.
    if (pointer_window) |last| if (!last.widget().rect.contains(x, y)) {
        setBelowMouse(null);
        pointer_window = null;
        shown_cursor = null;
    };
    updateCursor();
}

/// Backends call this when another program changes its mind.
pub fn dragAccepted(accepted: bool) void {
    const d = if (drag) |*d| d else return;
    if (d.over != null) return;
    d.accepted = accepted;
    updateCursor();
}

/// Backends call this when something of another program is dragged over a window,
/// each time it moves. True if it could be dropped there. Relative to the window.
pub fn dragOver(window: *Window, x: i32, y: i32, dragged: event.Dragged) bool {
    const r = window.widget().rect;
    return offer(window, r.x + x, r.y + y, dragged, null);
}

/// Backends call this when it left the window or was dropped elsewhere.
pub fn dragLeave() void {
    const old = drop_target orelse return;
    drop_target = null;
    _ = old.handle(.dnd_leave);
}

/// Nothing can be dropped on this widget and what is in it any more.
pub fn leaveDropTarget(w: *Widget) void {
    if (w.containsOptional(drop_target)) dragLeave();
}

pub const Dropped = platform.Content;

/// Backends call this when it was dropped, without dragLeave(). True if a widget
/// took it.
pub fn dropped(window: *Window, x: i32, y: i32, what: Dropped) bool {
    const r = window.widget().rect;
    return give(window, r.x + x, r.y + y, what, null);
}

/// Widget.send() calls this for those that would take it, from the inside to the
/// outside.
pub fn foundDropTarget(w: *Widget) void {
    if (drop_found == null) drop_found = w;
}

fn offer(window: *Window, x: i32, y: i32, dragged: event.Dragged, source: ?*Widget) bool {
    const r = window.widget().rect;
    current.x_root = x;
    current.y_root = y;
    current.x = x - r.x;
    current.y = y - r.y;
    current.dragged = dragged;
    current.dragged_from = source;
    defer current.dragged_from = null;
    event_window = window;
    var to = window.widget();
    if (outsideModal(to)) to = modal_widget.?;
    drop_found = null;
    // Not while a menu is open, or if a dialog in another window has to be
    // answered first.
    if (!grabbed and to.topWindow() == window) _ = to.send(.dnd_drag);
    const old = drop_target;
    drop_target = drop_found;
    drop_found = null;
    if (old != drop_target) if (old) |w| {
        _ = w.handle(.dnd_leave);
    };
    return drop_target != null;
}

fn give(window: *Window, x: i32, y: i32, what: Dropped, source: ?*Widget) bool {
    if (!offer(window, x, y, kindOf(what), source)) return false;
    const target = drop_target orelse return false;
    drop_target = null;
    const joined: ?[]const u8 = switch (what) {
        .text => null,
        .files => |paths| std.mem.join(gpa, "\n", paths) catch |err| {
            fail(err);
            _ = target.handle(.dnd_leave);
            return false;
        },
    };
    defer if (joined) |j| gpa.free(j);
    const saved = current.text;
    current.text = joined orelse what.text;
    current.files = if (what == .files) what.files else &.{};
    current.dragged_from = source;
    defer {
        current.text = saved;
        current.files = &.{};
        current.dragged_from = null;
    }
    return target.send(.dnd_drop);
}

/// The part of the screen around this point that menus may cover.
pub fn screen(x: i32, y: i32) Rectangle {
    return backend.vtable.screen(backend.context, x, y);
}

fn pointer(window: *Window, p: platform.Incoming.Pointer) void {
    pointer_window = window;
    const r = window.widget().rect;
    current.x = p.x;
    current.y = p.y;
    current.x_root = r.x + p.x;
    current.y_root = r.y + p.y;
    current.modifiers = p.modifiers;
    if (3 < @abs(current.x_root - last_push.x) + @abs(current.y_root - last_push.y)) current.is_click = false;
}

/// Finds the widget that should get the event. True if one used it.
pub fn send(e: Event, window: *Window) bool {
    event_window = window;
    if (drag != null) {
        dragging(e);
        return true;
    }
    const top = window.widget();
    var to: ?*Widget = top;
    switch (e) {
        .push => if (pushed_widget) |w| {
            to = w;
        },
        .enter, .move, .drag => {
            if (pushed_widget) |w| return w.send(.drag);
            if (e == .enter and top.containsOptional(below_mouse)) return false;
            if (outsideModal(to)) to = modal_widget;
            const old = below_mouse;
            const used = to.?.send(.move);
            if (!grabbed and below_mouse != old) Tooltip.enterWidget(below_mouse);
            return used;
        },
        .release => {
            const was = pushed_widget;
            if (current.buttons == 0) pushed_widget = null;
            if (was) |w| return w.send(.release);
        },
        .leave => {
            if (pushed_widget == null) {
                setBelowMouse(null);
                Tooltip.exit();
            }
            return true;
        },
        .key => {
            to = focus_widget;
            if (outsideModal(to)) to = modal_widget;
            while (to) |w| : (to = w.parentWidget()) if (w.send(.key)) return true;
            to = top;
            if (outsideModal(to)) to = modal_widget;
            return to.?.send(.shortcut);
        },
        .key_up => to = focus_widget,
        else => {},
    }
    if (outsideModal(to)) to = modal_widget;
    return if (to) |w| w.send(e) else false;
}
