// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows windows with Xlib. All drawing has been done already, so this uses
//! no fonts, colors or graphics operations of the server.

const std = @import("std");
const app = @import("app.zig");
const event = @import("event.zig");
const platform = @import("platform.zig");
const GpuView = @import("GpuView.zig");
const files = @import("files.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Surface = @import("Surface.zig");
const Window = @import("Window.zig");
const X11 = @This();

const Error = platform.Error;

gpa: std.mem.Allocator,
display: *x.Display,
root: x.Id,
visual: *x.Visual,
depth: c_int,
gc: x.GC,
atoms: Atoms,
/// The same for all windows.
units: platform.Units,
/// Written to by wake().
pipe: [2]std.c.fd_t,
shown: std.ArrayList(Shown) = .empty,
views: std.ArrayList(View) = .empty,
/// Never visible. Owns the copied text and receives the pasted.
clip_window: x.Id,
copied: std.EnumArray(event.Clipboard, std.ArrayList(u8)) = .initFill(.empty),
pasting: Transfer = .{},
/// What is dragged from here to other programs.
dragged: std.ArrayList(u8) = .empty,
/// The same as addresses, if it is files. Else empty.
dragged_files: std.ArrayList(u8) = .empty,
drag_out: DragOut = .{},
drag_in: DragIn = .{},
dropping: Transfer = .{},
/// When the user last did something with the mouse.
time: x.Time = x.CurrentTime,
/// Which keys are down, to tell when one repeats.
keys_down: std.StaticBitSet(256) = .empty,
/// Presses and releases that an input method has taken. It may give them back later, after
/// others that it did not want.
taken: [2][256]Taken = @splat(@splat(.{})),

/// The input method, or Xlib's own for dead keys and the compose key. Null if there is neither.
im: ?*x.IM = null,
/// The one the user wants is not there, so this is Xlib's own.
im_is_substitute: bool = false,
/// It has ended, and another one is needed.
im_lost: bool = false,
/// That of the user, for the input method. See enterLocale().
im_locale: ?*x.Locale = null,
/// The way to work with it, an index into input_styles.
im_style: usize = 0,
/// Which of them it can do.
im_can: [input_styles.len]bool = @splat(false),
im_fonts: ?*x.FontSet = null,
/// The window that has the keyboard, or zero.
focused: x.Id = 0,
/// When a key or text last came, by app.now().
last_key: i96 = 0,
grabbed: bool = false,

/// Opened when a window first needs a shape, such that programs without one do
/// not depend on it. Never closed, as the display still uses it.
shape_function: ?*const x.ShapeCombineMask = null,
/// The same for separate monitors. Null inside if there is no libXinerama.
monitors_function: ??*const x.XineramaQueryScreens = null,

/// Made when they are first needed.
cursors: std.EnumArray(platform.Cursor.Kind, x.Id) = .initFill(0),
/// Opened for the first picture. Null inside if there is no libXcursor.
picture_functions: ??x.Xcursor = null,

/// The rectangle is as the toolkit knows it.
const Shown = struct {
    id: x.Id,
    window: *Window,
    kind: platform.Kind,
    rect: Rectangle,
    mapped: bool = false,
    /// Made when it first gets the keyboard.
    ic: ?*x.IC = null,
    /// Of the text cursor, in pixels: its left end at the bottom.
    spot: x.Point = .{ .x = 0, .y = 0 },
    spot_changed: bool = false,
    /// What the input method has told about the text that is being composed.
    composed: std.ArrayList(Composed) = .empty,
    /// Counted in characters.
    caret: usize = 0,
    /// The window does not know yet.
    composed_changed: bool = false,

    fn forgetComposed(s: *Shown) void {
        if (s.composed.items.len == 0) return;
        s.composed.clearRetainingCapacity();
        s.caret = 0;
        s.composed_changed = true;
    }

    /// Replaces a part of it.
    fn changeComposed(s: *Shown, gpa: std.mem.Allocator, change: *const x.ComposedChange) error{OutOfMemory}!void {
        const first = @min(s.composed.items.len, @as(usize, @intCast(@max(0, change.first))));
        const count = @min(s.composed.items.len - first, @as(usize, @intCast(@max(0, change.count))));
        s.composed_changed = true;
        defer s.caret = @min(s.composed.items.len, @as(usize, @intCast(@max(0, change.caret))));
        const new = change.text orelse return s.composed.replaceRangeAssumeCapacity(first, count, &.{});
        const looks: []const c_ulong = if (new.looks) |l| l[0..new.length] else &.{};
        const string = new.string orelse {
            // Only the looks are new.
            for (s.composed.items[first..][0..count], 0..) |*c, i| if (i < looks.len) {
                c.chosen = looks[i] & x.look_of_chosen != 0;
            };
            return;
        };
        var list: std.ArrayList(Composed) = .empty;
        defer list.deinit(gpa);
        if (new.is_wide != 0) {
            const wide: [*]const std.c.wchar_t = @ptrCast(@alignCast(string));
            for (wide[0..new.length]) |c| try list.append(gpa, .{ .character = std.math.cast(u21, c) orelse 0xfffd, .chosen = false });
        } else {
            const text = std.unicode.Utf8View.init(std.mem.span(@as([*:0]const u8, @ptrCast(string)))) catch return;
            var it = text.iterator();
            while (it.nextCodepoint()) |c| try list.append(gpa, .{ .character = c, .chosen = false });
        }
        for (list.items, 0..) |*c, i| c.chosen = i < looks.len and looks[i] & x.look_of_chosen != 0;
        try s.composed.replaceRange(gpa, first, count, list.items);
    }

    fn composedText(s: *const Shown, gpa: std.mem.Allocator, text: *std.ArrayList(u8)) error{OutOfMemory}!platform.Composed {
        var out: platform.Composed = .{};
        for (s.composed.items, 0..) |c, i| {
            const at_byte = text.items.len;
            if (i == s.caret) out.caret = at_byte;
            var buffer: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(c.character, &buffer) catch std.unicode.utf8Encode(0xfffd, &buffer) catch unreachable;
            try text.appendSlice(gpa, buffer[0..n]);
            // The first part, if there are several.
            if (c.chosen and out.chosen[1] == 0) out.chosen = .{ at_byte, at_byte };
            if (c.chosen and out.chosen[1] == at_byte) out.chosen[1] = text.items.len;
        }
        if (s.composed.items.len <= s.caret) out.caret = text.items.len;
        out.text = text.items;
        return out;
    }
};

const Composed = struct { character: u21, chosen: bool };

const Taken = struct { time: x.Time = 0, repeated: bool = false };

/// Text that arrives, maybe in pieces.
const Transfer = struct {
    bytes: std.ArrayList(u8) = .empty,
    in_pieces: bool = false,
};

/// To another program. After each position it answers if it would take it. The
/// next one is only sent after that, as programs may be slow.
const DragOut = struct {
    /// Zero if there is none that can take anything.
    target: x.Id = 0,
    x: i32 = 0,
    y: i32 = 0,
    waiting: bool = false,
    /// Since the last position that was sent.
    moved: bool = false,
    accepted: bool = false,
    /// The button is released, but there is no answer yet.
    dropped: bool = false,
};

/// From another program.
const DragIn = struct {
    source: x.Id = 0,
    /// What to ask for. Zero if it has nothing that is of use.
    type: x.Atom = 0,
    /// Ours.
    window: x.Id = 0,
    x: i32 = 0,
    y: i32 = 0,
};

/// The version of the protocol, see freedesktop.org.
const xdnd_version = 5;

const Atoms = struct {
    WM_PROTOCOLS: x.Atom,
    WM_DELETE_WINDOW: x.Atom,
    _NET_WM_NAME: x.Atom,
    UTF8_STRING: x.Atom,
    CLIPBOARD: x.Atom,
    TARGETS: x.Atom,
    INCR: x.Atom,
    /// Where other programs put what is pasted.
    _FLTK_PASTE: x.Atom,
    _FLTK_DROP: x.Atom,
    @"text/uri-list": x.Atom,
    @"text/plain;charset=utf-8": x.Atom,
    @"text/plain": x.Atom,
    XdndAware: x.Atom,
    XdndSelection: x.Atom,
    XdndEnter: x.Atom,
    XdndTypeList: x.Atom,
    XdndPosition: x.Atom,
    XdndStatus: x.Atom,
    XdndLeave: x.Atom,
    XdndDrop: x.Atom,
    XdndFinished: x.Atom,
    XdndActionCopy: x.Atom,
    _NET_WM_WINDOW_TYPE: x.Atom,
    _NET_WM_WINDOW_TYPE_POPUP_MENU: x.Atom,
    _NET_WM_WINDOW_TYPE_TOOLTIP: x.Atom,
    _MOTIF_WM_HINTS: x.Atom,
    WM_CLASS: x.Atom,
    WM_HINTS: x.Atom,
    _NET_WM_ICON: x.Atom,
    _NET_WM_STATE: x.Atom,
    _NET_WM_STATE_HIDDEN: x.Atom,
    _NET_WM_STATE_FULLSCREEN: x.Atom,
    _NET_WM_STATE_MAXIMIZED_VERT: x.Atom,
    _NET_WM_STATE_MAXIMIZED_HORZ: x.Atom,
};

pub fn create(gpa: std.mem.Allocator) app.InitError!platform.Backend {
    const b = try gpa.create(X11);
    errdefer gpa.destroy(b);
    const display = x.XOpenDisplay(null) orelse return error.NoDisplay;
    errdefer _ = x.XCloseDisplay(display);
    // The default is to end the program. But errors are normal: a program that
    // asks for the copied text may be gone before it gets the answer.
    _ = x.XSetErrorHandler(ignoreError);
    const screen = x.XDefaultScreen(display);
    const depth = x.XDefaultDepth(display, screen);
    const visual = x.XDefaultVisual(display, screen);
    if ((depth != 24 and depth != 32) or visual.red_mask != 0xff0000 or
        visual.green_mask != 0xff00 or visual.blue_mask != 0xff) return error.UnsupportedDisplay;
    const root = x.XRootWindow(display, screen);

    var atoms: Atoms = undefined;
    inline for (comptime std.meta.fieldNames(Atoms)) |name|
        @field(atoms, name) = x.XInternAtom(display, name, 0);

    var pipe: [2]std.c.fd_t = undefined;
    if (std.c.pipe(&pipe) != 0) return error.BackendFailed;
    errdefer for (pipe) |fd| {
        _ = std.c.close(fd);
    };
    // Neither end may ever block.
    for (pipe) |fd| {
        const flags = std.c.fcntl(fd, std.c.F.GETFL, @as(c_int, 0));
        const nonblock: c_int = @bitCast(std.c.O{ .NONBLOCK = true });
        if (flags < 0 or std.c.fcntl(fd, std.c.F.SETFL, flags | nonblock) < 0) return error.BackendFailed;
    }
    // Without this a held key looks like it is released all the time.
    _ = x.XkbSetDetectableAutoRepeat(display, 1, null);

    const clip_window = x.XCreateSimpleWindow(display, root, -10, -10, 1, 1, 0, 0, 0);
    _ = x.XSelectInput(display, clip_window, x.PropertyChangeMask);

    b.* = .{
        .units = .{ .scale = app.forced_scale orelse systemScale(display) },
        .clip_window = clip_window,
        .gpa = gpa,
        .display = display,
        .root = root,
        .visual = visual,
        .depth = depth,
        .gc = x.XCreateGC(display, root, 0, null) orelse return error.BackendFailed,
        .atoms = atoms,
        .pipe = pipe,
    };
    b.openInput();
    return .{ .context = b, .vtable = &.{
        .waits_for_files = true,
        .deinit = deinit,
        .create = createWindow,
        .destroy = destroyWindow,
        .show = show,
        .setTitle = setTitle,
        .setLimits = setLimits,
        .setRect = setRect,
        .scale = scaleOf,
        .present = present,
        .setClipboard = setClipboard,
        .requestClipboard = requestClipboard,
        .grab = grab,
        .setCursor = setCursor,
        .setShape = setShape,
        .setState = setState,
        .setIcon = setIcon,
        .setTextSpot = setTextSpot,
        .endComposing = endComposing,
        .drag = drag,
        .gpu = gpuOf,
        .screen = screenAt,
        .wait = wait,
        .wake = wake,
    } };
}

/// Desktops with a scale set this for programs that have to do it themselves.
fn systemScale(display: *x.Display) f32 {
    const text = x.XGetDefault(display, "Xft", "dpi") orelse return 1;
    const dpi = std.fmt.parseFloat(f32, std.mem.trim(u8, std.mem.span(text), " \t")) catch return 1;
    if (!std.math.isFinite(dpi)) return 1;
    // Some have the real density of the screen, which is not meant as a scale.
    return std.math.clamp(@round(dpi / 96 * 4) / 4, 1, 8);
}

fn scaleOf(context: *anyopaque, _: ?platform.Handle) f32 {
    return from(context).units.scale;
}

fn ignoreError(_: *x.Display, _: *anyopaque) callconv(.c) c_int {
    return 0;
}

fn from(context: *anyopaque) *X11 {
    return @ptrCast(@alignCast(context));
}

fn deinit(context: *anyopaque) void {
    const b = from(context);
    b.closeInput();
    if (b.im_fonts) |f| x.XFreeFontSet(b.display, f);
    if (b.im_locale) |l| x.freelocale(l);
    _ = x.XFreeGC(b.display, b.gc);
    _ = x.XCloseDisplay(b.display);
    for (b.pipe) |fd| _ = std.c.close(fd);
    for (b.shown.items) |*s| s.composed.deinit(b.gpa);
    b.shown.deinit(b.gpa);
    b.views.deinit(b.gpa);
    for (&b.copied.values) |*text| text.deinit(b.gpa);
    b.pasting.bytes.deinit(b.gpa);
    b.dropping.bytes.deinit(b.gpa);
    b.dragged.deinit(b.gpa);
    b.dragged_files.deinit(b.gpa);
    b.gpa.destroy(b);
}

const window_events: c_long = x.ExposureMask | x.StructureNotifyMask | x.FocusChangeMask | x.KeyPressMask |
    x.KeyReleaseMask | x.ButtonPressMask | x.ButtonReleaseMask | x.EnterWindowMask |
    x.LeaveWindowMask | x.PointerMotionMask | x.PropertyChangeMask;

/// For a GpuView: two windows, as the inner one may be cut off.
const View = struct { outer: x.Id, inner: x.Id, view: *GpuView };

fn gpuOf(_: *anyopaque) ?platform.Gpu {
    return .{ .windows = .{ .open = openView, .place = placeView, .close = closeView } };
}

fn openView(context: *anyopaque, handle: platform.Handle, view: *GpuView) Error!platform.Gpu.NativeWindow {
    const b = from(context);
    try b.views.ensureUnusedCapacity(b.gpa, 1);
    var attributes: x.SetWindowAttributes = .{ .bit_gravity = x.NorthWestGravity, .override_redirect = 0, .event_mask = 0 };
    const outer = x.XCreateWindow(b.display, @backingInt(handle), 0, 0, 1, 1, 0, b.depth, x.InputOutput, b.visual, x.CWEventMask, &attributes);
    if (outer == 0) return error.BackendFailed;
    attributes.event_mask = x.ExposureMask;
    // Black until the first picture is there, instead of what was in this place before.
    const inner = x.XCreateWindow(b.display, outer, 0, 0, 1, 1, 0, b.depth, x.InputOutput, b.visual, x.CWBackPixel | x.CWEventMask, &attributes);
    if (inner == 0) {
        _ = x.XDestroyWindow(b.display, outer);
        return error.BackendFailed;
    }
    _ = x.XMapRaised(b.display, inner);
    b.views.appendAssumeCapacity(.{ .outer = outer, .inner = inner, .view = view });
    return .{ .display = b.display, .id = inner, .visual = b.visual, .depth = b.depth };
}

fn placeView(context: *anyopaque, id: usize, whole: Rectangle, seen: Rectangle) void {
    const b = from(context);
    for (b.views.items) |v| if (v.inner == id) {
        if (seen.isEmpty()) {
            _ = x.XUnmapWindow(b.display, v.outer);
        } else {
            _ = x.XMoveResizeWindow(b.display, v.inner, whole.x - seen.x, whole.y - seen.y, size(whole.w), size(whole.h));
            _ = x.XMoveResizeWindow(b.display, v.outer, seen.x, seen.y, size(seen.w), size(seen.h));
            _ = x.XMapRaised(b.display, v.outer);
        }
        // Vulkan may ask for the size by another way than this one.
        _ = x.XSync(b.display, 0);
    };
}

fn closeView(context: *anyopaque, id: usize) void {
    const b = from(context);
    for (b.views.items, 0..) |v, i| if (v.inner == id) {
        _ = b.views.swapRemove(i);
        _ = x.XDestroyWindow(b.display, v.outer);
        return;
    };
}

fn createWindow(context: *anyopaque, options: platform.Options) Error!platform.Handle {
    const b = from(context);
    try b.shown.ensureUnusedCapacity(b.gpa, 1);
    const title = try b.gpa.dupeSentinel(u8, options.title, 0);
    defer b.gpa.free(title);
    const r = options.rect;
    const managed = options.kind == .normal;
    var attributes: x.SetWindowAttributes = .{
        // No background, or else it would flicker when resized.
        .bit_gravity = x.NorthWestGravity,
        .override_redirect = @intFromBool(!managed),
        .event_mask = window_events,
    };
    const id = x.XCreateWindow(
        b.display,
        b.root,
        if (options.position) |p| b.units.place(p.x) else 0,
        if (options.position) |p| b.units.place(p.y) else 0,
        size(b.units.length(r.w)),
        size(b.units.length(r.h)),
        0,
        b.depth,
        x.InputOutput,
        b.visual,
        x.CWBitGravity | x.CWOverrideRedirect | x.CWEventMask,
        &attributes,
    );
    if (id == 0) return error.BackendFailed;
    b.shown.appendAssumeCapacity(.{ .id = id, .window = options.window, .kind = options.kind, .rect = r });

    _ = x.XSetWMProtocols(b.display, id, &b.atoms.WM_DELETE_WINDOW, 1);
    if (managed) {
        const version: x.Atom = xdnd_version;
        _ = x.XChangeProperty(b.display, id, b.atoms.XdndAware, x.XA_ATOM, 32, 0, &version, 1);
    }
    if (options.parent) |p| _ = x.XSetTransientForHint(b.display, id, @backingInt(p));
    const type_atom: ?x.Atom = switch (options.kind) {
        .normal => null,
        .popup => b.atoms._NET_WM_WINDOW_TYPE_POPUP_MENU,
        .tooltip => b.atoms._NET_WM_WINDOW_TYPE_TOOLTIP,
    };
    if (type_atom) |atom| _ = x.XChangeProperty(b.display, id, b.atoms._NET_WM_WINDOW_TYPE, x.XA_ATOM, 32, 0, &atom, 1);
    b.writeClass(id) catch |err| {
        destroyWindow(b, @fromBackingInt(@intCast(id)));
        return err;
    };
    if (options.is_shaped or (managed and !options.has_frame)) {
        // Only the second one counts: no decorations.
        const hints = [5]c_long{ 2, 0, 0, 0, 0 };
        _ = x.XChangeProperty(b.display, id, b.atoms._MOTIF_WM_HINTS, b.atoms._MOTIF_WM_HINTS, 32, 0, &hints, hints.len);
    }
    b.writeTitle(id, title);
    b.writeLimits(id, options.limits, options.position != null);
    return @fromBackingInt(@intCast(id));
}

fn size(v: i32) c_uint {
    return @intCast(std.math.clamp(v, 1, 32767));
}

fn destroyWindow(context: *anyopaque, handle: platform.Handle) void {
    const b = from(context);
    for (b.shown.items, 0..) |s, i| if (s.id == @backingInt(handle)) {
        if (s.ic) |ic| x.XDestroyIC(ic);
        var gone = b.shown.swapRemove(i);
        gone.composed.deinit(b.gpa);
        break;
    };
    if (b.focused == @backingInt(handle)) b.focused = 0;
    _ = x.XDestroyWindow(b.display, @backingInt(handle));
    _ = x.XFlush(b.display);
}

fn show(context: *anyopaque, handle: platform.Handle) void {
    const b = from(context);
    for (b.shown.items) |*s| if (s.id == @backingInt(handle)) {
        s.mapped = true;
    };
    _ = x.XMapRaised(b.display, @backingInt(handle));
}

/// The name of the program and then its class, each with a zero at the end.
fn writeClass(b: *X11, id: x.Id) Error!void {
    const n = app.class.len + 1;
    const both = try b.gpa.alloc(u8, 2 * n);
    defer b.gpa.free(both);
    @memcpy(both[0..n], app.class[0..n]);
    @memcpy(both[n..], app.class[0..n]);
    _ = x.XChangeProperty(b.display, id, b.atoms.WM_CLASS, x.XA_STRING, 8, 0, both.ptr, @intCast(both.len));
}

/// Its longs have 32 bits of a pixel each.
fn setIcon(context: *anyopaque, handle: platform.Handle, icon: *const @import("image.zig").Image) Error!void {
    const b = from(context);
    const count = @as(usize, icon.width) * icon.height;
    // More than the server takes in one request would end in an error.
    if (512 * 512 < count or 4 * @max(x.XMaxRequestSize(b.display), x.XExtendedMaxRequestSize(b.display)) < 4 * (count + 32)) return;
    const data = try b.gpa.alloc(c_ulong, count + 2);
    defer b.gpa.free(data);
    data[0] = icon.width;
    data[1] = icon.height;
    for (data[2..], 0..) |*v, i| {
        const p = icon.rgba[4 * i ..][0..4];
        v.* = @as(c_ulong, p[3]) << 24 | @as(c_ulong, p[0]) << 16 | @as(c_ulong, p[1]) << 8 | p[2];
    }
    _ = x.XChangeProperty(b.display, @backingInt(handle), b.atoms._NET_WM_ICON, x.XA_CARDINAL, 32, 0, data.ptr, @intCast(data.len));
}

fn setState(context: *anyopaque, handle: platform.Handle, state: platform.State) void {
    const b = from(context);
    const id = @backingInt(handle);
    const mapped = for (b.shown.items) |s| {
        if (s.id == id) break s.mapped;
    } else return;
    const a = &b.atoms;
    if (!mapped) {
        // The window manager reads this when it is shown.
        const all = [_]x.Atom{ a._NET_WM_STATE_FULLSCREEN, a._NET_WM_STATE_MAXIMIZED_VERT, a._NET_WM_STATE_MAXIMIZED_HORZ };
        const wanted = switch (state) {
            .fullscreen => all[0..1],
            .maximized => all[1..3],
            .normal, .minimized => all[0..0],
        };
        _ = x.XChangeProperty(b.display, id, a._NET_WM_STATE, x.XA_ATOM, 32, 0, wanted.ptr, @intCast(wanted.len));
        // It has an initial state, which is an icon or normal.
        const hints = [9]c_long{ 2, 0, if (state == .minimized) 3 else 1, 0, 0, 0, 0, 0, 0 };
        _ = x.XChangeProperty(b.display, id, a.WM_HINTS, a.WM_HINTS, 32, 0, &hints, hints.len);
        return;
    }
    if (state == .minimized) {
        _ = x.XIconifyWindow(b.display, id, x.XDefaultScreen(b.display));
    } else {
        // Out of the icon, if it is one.
        _ = x.XMapRaised(b.display, id);
        b.askState(id, state == .fullscreen, a._NET_WM_STATE_FULLSCREEN, 0);
        if (state != .fullscreen) b.askState(id, state == .maximized, a._NET_WM_STATE_MAXIMIZED_VERT, a._NET_WM_STATE_MAXIMIZED_HORZ);
    }
    _ = x.XFlush(b.display);
}

fn askState(b: *X11, id: x.Id, on: bool, first: x.Atom, second: x.Atom) void {
    var e: x.Event = .{
        .client = .{
            .type = x.ClientMessage,
            .serial = 0,
            .send_event = 1,
            .display = b.display,
            .window = id,
            .message_type = b.atoms._NET_WM_STATE,
            .format = 32,
            // The last one says that it is a program and not a pager.
            .data = .{ @intFromBool(on), long(first), long(second), 1, 0 },
        },
    };
    _ = x.XSendEvent(b.display, b.root, 0, x.SubstructureNotifyMask | x.SubstructureRedirectMask, &e);
}

fn stateOf(b: *X11, id: x.Id) platform.State {
    var buffer: [32]x.Atom = undefined;
    const all = b.readAtoms(id, b.atoms._NET_WM_STATE, &buffer);
    const a = &b.atoms;
    if (std.mem.indexOfScalar(x.Atom, all, a._NET_WM_STATE_HIDDEN) != null) return .minimized;
    if (std.mem.indexOfScalar(x.Atom, all, a._NET_WM_STATE_FULLSCREEN) != null) return .fullscreen;
    const high = std.mem.indexOfScalar(x.Atom, all, a._NET_WM_STATE_MAXIMIZED_VERT) != null;
    const wide = std.mem.indexOfScalar(x.Atom, all, a._NET_WM_STATE_MAXIMIZED_HORZ) != null;
    return if (high and wide) .maximized else .normal;
}

fn setShape(context: *anyopaque, handle: platform.Handle, mask: platform.Mask) Error!void {
    const b = from(context);
    const combine = b.shape_function orelse find: {
        var library = for ([_][]const u8{ "libXext.so.6", "libXext.so" }) |name| {
            break std.DynLib.open(name) catch continue;
        } else return;
        b.shape_function = library.lookup(*const x.ShapeCombineMask, "XShapeCombineMask");
        break :find b.shape_function orelse return;
    };
    const stride = (mask.width + 7) / 8;
    const bits = try b.gpa.alloc(u8, stride * mask.height);
    defer b.gpa.free(bits);
    @memset(bits, 0);
    for (mask.pixels, 0..) |on, i| if (on) {
        const column = i % mask.width;
        bits[i / mask.width * stride + column / 8] |= @as(u8, 1) << @intCast(column % 8);
    };
    const id = @backingInt(handle);
    const bitmap = x.XCreateBitmapFromData(b.display, id, bits.ptr, mask.width, mask.height);
    if (bitmap == 0) return;
    // Bounding and set are both zero.
    combine(b.display, id, 0, 0, 0, bitmap, 0);
    _ = x.XFreePixmap(b.display, bitmap);
}

fn setTitle(context: *anyopaque, handle: platform.Handle, title: []const u8) Error!void {
    const b = from(context);
    const copy = try b.gpa.dupeSentinel(u8, title, 0);
    defer b.gpa.free(copy);
    b.writeTitle(@backingInt(handle), copy);
}

fn writeTitle(b: *X11, id: x.Id, title: [:0]const u8) void {
    _ = x.XStoreName(b.display, id, title);
    _ = x.XChangeProperty(b.display, id, b.atoms._NET_WM_NAME, b.atoms.UTF8_STRING, 8, 0, title.ptr, @intCast(title.len));
}

fn setLimits(context: *anyopaque, handle: platform.Handle, limits: platform.SizeLimits) void {
    from(context).writeLimits(@backingInt(handle), limits, false);
}

fn writeLimits(b: *X11, id: x.Id, given: platform.SizeLimits, positioned: bool) void {
    const limits = b.units.limits(given);
    var hints: x.SizeHints = .{
        .flags = x.PMinSize,
        .min_width = @max(1, limits.min_w),
        .min_height = @max(1, limits.min_h),
    };
    if (positioned) hints.flags |= x.USPosition;
    if (0 < limits.max_w or 0 < limits.max_h) {
        hints.flags |= x.PMaxSize;
        hints.max_width = if (0 < limits.max_w) limits.max_w else 32767;
        hints.max_height = if (0 < limits.max_h) limits.max_h else 32767;
    }
    x.XSetWMNormalHints(b.display, id, &hints);
}

fn setRect(context: *anyopaque, handle: platform.Handle, r: Rectangle) void {
    const b = from(context);
    const id = @backingInt(handle);
    const u = b.units;
    const s = for (b.shown.items) |*s| {
        if (s.id == id) break s;
    } else return;
    const stays = u.scale != 1 and r.x == s.rect.x and r.y == s.rect.y;
    s.rect = r;
    // It may be between two units, and should not jump to one.
    if (stays) {
        _ = x.XResizeWindow(b.display, id, size(u.length(r.w)), size(u.length(r.h)));
    } else {
        _ = x.XMoveResizeWindow(b.display, id, u.place(r.x), u.place(r.y), size(u.length(r.w)), size(u.length(r.h)));
    }
}

fn present(context: *anyopaque, handle: platform.Handle, surface: *const Surface, r: Rectangle) Error!void {
    const b = from(context);
    const image = x.XCreateImage(
        b.display,
        b.visual,
        @intCast(b.depth),
        x.ZPixmap,
        0,
        @ptrCast(surface.pixels.ptr),
        surface.width,
        surface.height,
        32,
        @intCast(surface.width * 4),
    ) orelse return error.OutOfMemory;
    // Only the description: the pixels are ours.
    defer _ = x.XFree(image);
    _ = x.XPutImage(b.display, @backingInt(handle), b.gc, image, r.x, r.y, r.x, r.y, size(r.w), size(r.h));
}

fn wake(context: *anyopaque) void {
    // If the pipe is full there is a wakeup in it already.
    _ = std.c.write(from(context).pipe[1], "!", 1);
}

fn wait(context: *anyopaque, timeout_ns: ?u64) Error!void {
    const b = from(context);
    const until_pause = b.sendSpots();
    b.sendComposed();
    const fds = try app.listFiles(&.{
        .{ .fd = x.XConnectionNumber(b.display), .events = std.posix.POLL.IN, .revents = 0 },
        .{ .fd = b.pipe[0], .events = std.posix.POLL.IN, .revents = 0 },
    });
    defer app.gpa.free(fds);
    // Rounded up, or else it would spin until the time is over.
    var limit = if (until_pause) |p| @min(p, timeout_ns orelse p) else timeout_ns;
    // While a picture is about to be shown a thread of Vulkan may take events from the connection. They are
    // kept for us, but then poll() does not notice them.
    if (0 < b.views.items.len) if (GpuView.last_drawn) |drawn| if (app.now() - drawn < 2 * std.time.ns_per_s) {
        const often = 10 * std.time.ns_per_ms;
        limit = @min(limit orelse often, often);
    };
    var ms: i32 = if (limit) |ns| std.math.lossyCast(i32, (ns +| 999_999) / 1_000_000) else -1;
    // This also flushes the requests made so far.
    if (0 < x.XPending(b.display)) ms = 0;
    _ = std.posix.poll(fds, ms) catch return error.BackendFailed;
    var buffer: [64]u8 = undefined;
    if (fds[1].revents != 0) while (0 < std.c.read(b.pipe[0], &buffer, buffer.len)) {};
    app.filesReady(fds[2..]);
    // Not those that arrive meanwhile, so that drawing gets its turn.
    var left = x.XPending(b.display);
    while (0 < left) : (left -= 1) {
        // A menu or dialog has its own loop, which may have handled them.
        if (x.XEventsQueued(b.display, x.QueuedAlready) == 0) break;
        var e: x.Event = undefined;
        _ = x.XNextEvent(b.display, &e);
        const taken = b.takenByInput(&e);
        b.sendComposed();
        if (!taken) b.dispatch(&e);
        if (b.im_lost) {
            b.im_lost = false;
            b.sendComposed();
            b.openInput();
            b.focusInput(b.focused, true);
        }
    }
}

// Input methods

/// They depend on the locale, which this changes only for a moment: the rest of the program
/// may count on numbers and texts being those of C.
fn openInput(b: *X11) void {
    const old = useLocale(b.gpa) catch return;
    defer restoreLocale(b.gpa, old);
    if (x.XSupportsLocale() == 0) return;
    if (b.im_locale == null) b.im_locale = x.newlocale(x.LC_CTYPE_MASK, x.setlocale(x.LC_CTYPE, null) orelse "C", null);
    // This one comes from XMODIFIERS in the environment.
    for ([_][*:0]const u8{ "", "@im=none" }, [_]bool{ false, true }) |modifiers_text, substitute| {
        _ = x.XSetLocaleModifiers(modifiers_text);
        const im = x.XOpenIM(b.display, null, null, null) orelse continue;
        if (b.useInput(im)) {
            b.im_is_substitute = substitute;
            return;
        }
        _ = x.XCloseIM(im);
    }
}

fn useLocale(gpa: std.mem.Allocator) error{OutOfMemory}!?[:0]u8 {
    const old: ?[:0]u8 = if (x.setlocale(x.LC_CTYPE, null)) |name| try gpa.dupeSentinel(u8, std.mem.span(name), 0) else null;
    const new = x.setlocale(x.LC_CTYPE, "");
    // In these there are only letters without accents, and no dead keys.
    const is_plain = if (new) |name| std.mem.eql(u8, std.mem.span(name), "C") or std.mem.eql(u8, std.mem.span(name), "POSIX") else true;
    if (is_plain) for ([_][*:0]const u8{ "C.UTF-8", "en_US.UTF-8" }) |name| {
        if (x.setlocale(x.LC_CTYPE, name) != null and x.XSupportsLocale() != 0) break;
    };
    return old;
}

fn restoreLocale(gpa: std.mem.Allocator, old: ?[:0]u8) void {
    const name = old orelse return;
    _ = x.setlocale(x.LC_CTYPE, name);
    gpa.free(name);
}

/// The best ones first: the text is shown in the field while it is composed, in a small window
/// next to the cursor, or somewhere.
const input_styles = [_]c_ulong{
    x.IMPreeditCallbacks | x.IMStatusNothing,
    x.IMPreeditPosition | x.IMStatusNothing,
    x.IMPreeditNothing | x.IMStatusNothing,
    x.IMPreeditNone | x.IMStatusNone,
};

/// Finds the best way to work with it.
fn useInput(b: *X11, im: *x.IM) bool {
    var styles: ?*x.IMStyles = null;
    if (x.XGetIMValues(im, "queryInputStyle", &styles, end_of_list) != null) return false;
    const list = styles orelse return false;
    defer _ = x.XFree(list);
    if (b.im_fonts == null) {
        // Xlib wants it for the first style, though the input method uses its own fonts.
        var missing: ?[*]?[*:0]u8 = null;
        var count: c_int = 0;
        var default: ?[*:0]u8 = null;
        b.im_fonts = x.XCreateFontSet(b.display, "-*-fixed-medium-r-normal--14-*,-*-*-*-r-*--*,*", &missing, &count, &default);
        if (missing) |m| x.XFreeStringList(m);
    }
    for (input_styles, &b.im_can) |style, *can| can.* = std.mem.indexOfScalar(c_ulong, list.supported[0..list.count], style) != null;
    // The text comes in the encoding of the locale.
    if (!isUtf8(std.mem.span(x.XLocaleOfIM(im) orelse ""))) b.im_can[0] = false;
    if (b.im_fonts == null) b.im_can[1] = false;
    const style = std.mem.indexOfScalar(bool, &b.im_can, true) orelse return false;
    const gone: x.IMCallback = .{ .data = b, .function = inputGone };
    _ = x.XSetIMValues(im, "destroyCallback", &gone, end_of_list);
    b.im = im;
    b.im_style = style;
    return true;
}

fn isUtf8(locale: []const u8) bool {
    return std.ascii.findIgnoreCase(locale, "utf-8") != null or std.ascii.findIgnoreCase(locale, "utf8") != null;
}

const end_of_list: ?*const anyopaque = null;

/// The server of the input method has ended. All of its things are gone already.
fn inputGone(_: ?*x.IM, data: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    const b = from(data.?);
    b.im = null;
    for (b.shown.items) |*s| {
        s.ic = null;
        s.forgetComposed();
    }
    b.im_lost = true;
}

fn closeInput(b: *X11) void {
    for (b.shown.items) |*s| {
        if (s.ic) |ic| x.XDestroyIC(ic);
        s.ic = null;
        s.forgetComposed();
    }
    if (b.im) |im| _ = x.XCloseIM(im);
    b.im = null;
    b.im_lost = false;
}

/// It may have been started, or started again, after the program.
fn findInputAgain(b: *X11) void {
    const old = useLocale(b.gpa) catch return;
    defer restoreLocale(b.gpa, old);
    _ = x.XSetLocaleModifiers("");
    const im = x.XOpenIM(b.display, null, null, null) orelse return;
    b.closeInput();
    b.im_is_substitute = false;
    if (!b.useInput(im)) _ = x.XCloseIM(im);
}

fn focusInput(b: *X11, id: x.Id, on: bool) void {
    if (on) b.focused = id else if (b.focused == id) b.focused = 0;
    if (on and b.im_is_substitute) b.findInputAgain();
    const s = for (b.shown.items) |*s| {
        if (s.id == id) break s;
    } else return;
    if (!on) return if (s.ic) |ic| x.XUnsetICFocus(ic);
    if (s.ic == null) b.makeContext(s);
    if (s.ic) |ic| x.XSetICFocus(ic);
}

fn makeContext(b: *X11, s: *Shown) void {
    if (s.kind != .normal) return;
    // Xlib only copies these when it makes the context.
    const start: x.ICCallback = .{ .data = b, .function = composingStarts };
    const done: x.ICCallback = .{ .data = b, .function = composingEnds };
    const change: x.ICCallback = .{ .data = b, .function = composedChanges };
    const caret: x.ICCallback = .{ .data = b, .function = caretMoves };
    while (true) {
        const im = b.im orelse return;
        const style = input_styles[b.im_style];
        const list = switch (b.im_style) {
            0 => x.XVaCreateNestedList(0, "preeditStartCallback", &start, "preeditDoneCallback", &done, "preeditDrawCallback", &change, "preeditCaretCallback", &caret, "spotLocation", &s.spot, end_of_list),
            1 => x.XVaCreateNestedList(0, "spotLocation", &s.spot, "fontSet", b.im_fonts, end_of_list),
            else => null,
        };
        if (list) |attributes| {
            defer _ = x.XFree(attributes);
            s.ic = x.XCreateIC(im, "inputStyle", style, "clientWindow", s.id, "focusWindow", s.id, "preeditAttributes", attributes, end_of_list);
        } else if (1 < b.im_style) s.ic = x.XCreateIC(im, "inputStyle", style, "clientWindow", s.id, "focusWindow", s.id, end_of_list);
        if (s.ic != null) break;
        // Older versions of Xlib do not take the place of the cursor in the first style, and
        // without that the window with the characters to choose from would be somewhere.
        b.im_style = std.mem.indexOfScalarPos(bool, &b.im_can, b.im_style + 1, true) orelse return;
    }
    var events: c_long = 0;
    if (x.XGetICValues(s.ic orelse return, "filterEvents", &events, end_of_list) == null)
        _ = x.XSelectInput(b.display, s.id, window_events | events);
}

// While composing, Xlib calls these from within functions that wait for the input method. So they
// only take notes, and sendComposed() tells the window.

fn composing(data: ?*anyopaque, ic: ?*x.IC) ?*Shown {
    for (from(data.?).shown.items) |*s| if (s.ic != null and s.ic == ic) return s;
    return null;
}

fn composingStarts(ic: ?*x.IC, data: ?*anyopaque, _: ?*anyopaque) callconv(.c) c_int {
    if (composing(data, ic)) |s| s.forgetComposed();
    // As long as it likes.
    return -1;
}

fn composingEnds(ic: ?*x.IC, data: ?*anyopaque, _: ?*anyopaque) callconv(.c) c_int {
    if (composing(data, ic)) |s| s.forgetComposed();
    return 0;
}

fn composedChanges(ic: ?*x.IC, data: ?*anyopaque, details: ?*anyopaque) callconv(.c) c_int {
    const s = composing(data, ic) orelse return 0;
    const change: *const x.ComposedChange = @ptrCast(@alignCast(details orelse return 0));
    s.changeComposed(from(data.?).gpa, change) catch |err| app.fail(err);
    return 0;
}

fn caretMoves(ic: ?*x.IC, data: ?*anyopaque, details: ?*anyopaque) callconv(.c) c_int {
    const s = composing(data, ic) orelse return 0;
    const m: *x.CaretMove = @ptrCast(@alignCast(details orelse return 0));
    const len = s.composed.items.len;
    s.caret = switch (m.direction) {
        x.CaretForward => @min(len, s.caret + 1),
        x.CaretBackward => s.caret -| 1,
        x.CaretToStart => 0,
        x.CaretToEnd => len,
        x.CaretTo => @min(len, @as(usize, @intCast(@max(0, m.position)))),
        else => s.caret,
    };
    // It wants to know.
    m.position = @intCast(s.caret);
    s.composed_changed = true;
    return 0;
}

fn sendComposed(b: *X11) void {
    while (true) {
        const s = for (b.shown.items) |*s| {
            if (s.composed_changed) break s;
        } else return;
        s.composed_changed = false;
        const window = s.window;
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(b.gpa);
        const new = s.composedText(b.gpa, &text) catch |err| return app.fail(err);
        // The window may be gone after this.
        app.dispatch(window, .{ .composing = new });
    }
}

fn endComposing(context: *anyopaque, handle: platform.Handle) error{OutOfMemory}!?[]u8 {
    const b = from(context);
    const s = for (b.shown.items) |*s| {
        if (s.id == @backingInt(handle)) break s;
    } else return null;
    var kept: std.ArrayList(u8) = .empty;
    errdefer kept.deinit(b.gpa);
    const old = b.enterLocale();
    defer leaveLocale(old);
    const rest = x.Xutf8ResetIC(s.ic orelse return null);
    defer if (rest) |r| {
        _ = x.XFree(r);
    };
    s.forgetComposed();
    s.composed_changed = false;
    // Some type it instead. Then that is at the front of the queue by now.
    while (0 < x.XEventsQueued(b.display, x.QueuedAlready)) {
        var e: x.Event = undefined;
        _ = x.XPeekEvent(b.display, &e);
        if (e.type != x.KeyPress or e.key.keycode != 0 or e.key.window != s.id) break;
        _ = x.XNextEvent(b.display, &e);
        if (b.filter(&e)) continue;
        var typed: x.KeySym = 0;
        var small: [64]u8 = undefined;
        var large: []u8 = &.{};
        defer b.gpa.free(large);
        try kept.appendSlice(b.gpa, try b.lookUp(s.ic orelse break, &e.key, &typed, &small, &large));
    }
    if (rest) |r| if (std.unicode.utf8ValidateSlice(std.mem.span(r))) try kept.appendSlice(b.gpa, std.mem.span(r));
    return if (0 < kept.items.len) try kept.toOwnedSlice(b.gpa) else null;
}

fn setTextSpot(context: *anyopaque, handle: platform.Handle, r: Rectangle) void {
    const b = from(context);
    const s = for (b.shown.items) |*s| {
        if (s.id == @backingInt(handle)) break s;
    } else return;
    s.spot = .{ .x = std.math.lossyCast(c_short, b.units.length(r.x)), .y = std.math.lossyCast(c_short, b.units.length(r.bottom())) };
    s.spot_changed = true;
}

/// Xlib mixes up keys that arrive while it does this, as it waits for an answer. So this is only
/// for pauses in typing. The result is how long to wait until then, if there is something to do.
fn sendSpots(b: *X11) ?u64 {
    if (1 < b.im_style) return null;
    const old = b.enterLocale();
    defer leaveLocale(old);
    for (b.shown.items) |*s| {
        if (!s.spot_changed) continue;
        const ic = s.ic orelse continue;
        const pause = 100 * std.time.ns_per_ms;
        const passed = app.now() - b.last_key;
        if (passed < pause) return @intCast(pause - @max(passed, 0));
        if (0 < x.XPending(b.display)) return 0;
        s.spot_changed = false;
        const list = x.XVaCreateNestedList(0, "spotLocation", &s.spot, end_of_list) orelse return null;
        defer _ = x.XFree(list);
        _ = x.XSetICValues(ic, "preeditAttributes", list, end_of_list);
    }
    return null;
}

/// Xlib counts the characters that are being composed with the locale of this thread.
fn enterLocale(b: *const X11) ?*x.Locale {
    return x.uselocale(b.im_locale orelse return null);
}

fn leaveLocale(old: ?*x.Locale) void {
    if (old) |l| _ = x.uselocale(l);
}

fn filter(b: *X11, e: *x.Event) bool {
    const old = b.enterLocale();
    defer leaveLocale(old);
    return x.XFilterEvent(e, 0) != 0;
}

/// Offers it to the input method, which also needs messages to windows of its own.
fn takenByInput(b: *X11, e: *x.Event) bool {
    const is_key = e.type == x.KeyPress or e.type == x.KeyRelease;
    if (is_key) b.last_key = app.now();
    // Letters choose from a menu then.
    if (is_key and b.grabbed) return false;
    if (!b.filter(e)) return false;
    if (is_key and e.key.keycode != 0) {
        const code: u8 = @truncate(e.key.keycode);
        const down = e.type == x.KeyPress;
        b.taken[@intFromBool(down)][code] = .{ .time = e.key.time, .repeated = down and b.keys_down.isSet(code) };
        b.keys_down.setValue(code, down);
    }
    return true;
}

fn find(b: *const X11, id: x.Id) ?Shown {
    for (b.shown.items) |s| if (s.id == id) return s;
    return null;
}

fn dispatch(b: *X11, e: *x.Event) void {
    if (e.type == x.MappingNotify) {
        _ = x.XRefreshKeyboardMapping(&e.mapping);
        return;
    }
    if (e.any.window == b.clip_window) return b.dispatchClipboard(e);
    if (e.type == x.Expose) for (b.views.items) |v| if (v.inner == e.any.window) {
        if (e.expose.count == 0) v.view.redraw();
        return;
    };
    const shown = b.find(e.any.window) orelse return;
    switch (e.type) {
        x.MotionNotify => b.time = e.motion.time,
        x.ButtonPress, x.ButtonRelease => b.time = e.button.time,
        else => {},
    }
    const incoming: platform.Incoming = switch (e.type) {
        x.Expose => .{ .expose = b.units.areaBack(.init(e.expose.x, e.expose.y, e.expose.width, e.expose.height)) },
        x.ConfigureNotify => configure: {
            // Several may be waiting, and they are relative to the frame that
            // the window manager made. Ask for the final place instead.
            var last = e.*;
            while (x.XCheckTypedWindowEvent(b.display, shown.id, x.ConfigureNotify, &last) != 0) {}
            var left: c_int = 0;
            var top: c_int = 0;
            var child: x.Id = 0;
            _ = x.XTranslateCoordinates(b.display, shown.id, b.root, 0, 0, &left, &top, &child);
            const u = b.units;
            const r: Rectangle = .init(u.placeBack(left), u.placeBack(top), u.lengthBack(last.configure.width), u.lengthBack(last.configure.height));
            for (b.shown.items) |*s| if (s.id == shown.id) {
                s.rect = r;
            };
            break :configure .{ .rect = r };
        },
        x.ClientMessage => message: {
            const is_close = e.client.message_type == b.atoms.WM_PROTOCOLS and
                e.client.data[0] == @as(c_long, @bitCast(b.atoms.WM_DELETE_WINDOW));
            if (!is_close) return b.dispatchDrag(shown, &e.client);
            break :message .close;
        },
        x.PropertyNotify => state: {
            if (e.property.atom != b.atoms._NET_WM_STATE or shown.kind != .normal) return;
            break :state .{ .state = b.stateOf(shown.id) };
        },
        x.FocusIn, x.FocusOut => {
            // Grabs, for instance by the window manager, are none of our business.
            if (e.focus.mode == x.NotifyGrab or e.focus.mode == x.NotifyUngrab or
                e.focus.detail == x.NotifyPointer) return;
            // A key that is held already, such as the escape that closed
            // another window, must not count as pressed here.
            var held: [32]u8 = @splat(0);
            if (e.type == x.FocusIn) _ = x.XQueryKeymap(b.display, &held);
            for (0..256) |i| b.keys_down.setValue(i, held[i / 8] >> @intCast(i % 8) & 1 != 0);
            // What is being composed ends before the input method loses the window.
            if (e.type == x.FocusOut) app.dispatch(shown.window, .focus_out);
            b.focusInput(shown.id, e.type == x.FocusIn);
            if (e.type == x.FocusIn) app.dispatch(shown.window, .focus_in);
            return;
        },
        x.EnterNotify => .{ .pointer_enter = b.at(e.crossing.x, e.crossing.y, e.crossing.state) },
        x.LeaveNotify => if (e.crossing.detail == x.NotifyInferior) return else .pointer_leave,
        x.MotionNotify => .{ .pointer_move = b.at(e.motion.x, e.motion.y, e.motion.state) },
        x.ButtonPress, x.ButtonRelease => press: {
            const p = b.at(e.button.x, e.button.y, e.button.state);
            const down = e.type == x.ButtonPress;
            const button: event.Button = switch (e.button.button) {
                1 => .left,
                2 => .middle,
                3 => .right,
                4...7 => |n| {
                    if (!down) return;
                    const step: f32 = if (n % 2 == 0) -1 else 1;
                    break :press .{ .wheel = .{ .at = p, .dx = if (5 < n) step else 0, .dy = if (n < 6) step else 0 } };
                },
                8 => .back,
                9 => .forward,
                else => return,
            };
            break :press .{ .button = .{ .at = p, .button = button, .down = down, .time_ms = e.button.time } };
        },
        x.KeyPress, x.KeyRelease => return b.dispatchKey(shown, &e.key),
        else => return,
    };
    if (shown.kind == .tooltip) switch (incoming) {
        .expose, .rect => {},
        else => return,
    };
    app.dispatch(shown.window, incoming);
}

// Copy and paste

fn selectionAtom(b: *const X11, which: event.Clipboard) x.Atom {
    return switch (which) {
        .clipboard => b.atoms.CLIPBOARD,
        .primary => x.XA_PRIMARY,
    };
}

fn setClipboard(context: *anyopaque, which: event.Clipboard, text: []const u8) Error!void {
    const b = from(context);
    const kept = b.copied.getPtr(which);
    kept.clearRetainingCapacity();
    try kept.appendSlice(b.gpa, text);
    _ = x.XSetSelectionOwner(b.display, b.selectionAtom(which), b.clip_window, x.CurrentTime);
}

fn requestClipboard(context: *anyopaque, which: event.Clipboard) void {
    const b = from(context);
    const selection = b.selectionAtom(which);
    if (x.XGetSelectionOwner(b.display, selection) == b.clip_window)
        return app.pasted(b.copied.get(which).items);
    b.pasting.in_pieces = false;
    _ = x.XConvertSelection(b.display, selection, b.atoms.UTF8_STRING, b.atoms._FLTK_PASTE, b.clip_window, x.CurrentTime);
}

fn dispatchClipboard(b: *X11, e: *x.Event) void {
    switch (e.type) {
        x.SelectionRequest => b.answerRequest(&e.selection_request),
        x.SelectionNotify => {
            const n = e.selection;
            if (n.selection == b.atoms.XdndSelection) {
                if (n.property == 0) return b.finishDrop(null);
                return b.receiveDrop(false);
            }
            if (n.property != 0) return b.receivePaste(false);
            // Old programs have only Latin 1.
            if (n.target == b.atoms.UTF8_STRING)
                _ = x.XConvertSelection(b.display, n.selection, x.XA_STRING, b.atoms._FLTK_PASTE, b.clip_window, x.CurrentTime);
        },
        x.PropertyNotify => {
            const n = e.property;
            if (n.state != x.PropertyNewValue) return;
            if (b.pasting.in_pieces and n.atom == b.atoms._FLTK_PASTE) b.receivePaste(true);
            if (b.dropping.in_pieces and n.atom == b.atoms._FLTK_DROP) b.receiveDrop(true);
        },
        x.ClientMessage => if (e.client.message_type == b.atoms.XdndStatus) b.dragAnswered(&e.client),
        else => {},
    }
}

fn receivePaste(b: *X11, piece: bool) void {
    const done = b.receive(&b.pasting, b.atoms._FLTK_PASTE, piece) catch |err| return app.fail(err);
    if (done and 0 < b.pasting.bytes.items.len) app.pasted(b.pasting.bytes.items);
}

fn receiveDrop(b: *X11, piece: bool) void {
    const done = b.receive(&b.dropping, b.atoms._FLTK_DROP, piece) catch |err| {
        app.fail(err);
        return b.finishDrop(null);
    };
    if (done) b.finishDrop(b.dropping.bytes.items);
}

/// Large texts arrive in pieces, ended by an empty one. True if it is complete.
fn receive(b: *X11, t: *Transfer, property: x.Atom, piece: bool) error{OutOfMemory}!bool {
    var kind: x.Atom = 0;
    var format: c_int = 0;
    var count: c_ulong = 0;
    var after: c_ulong = 0;
    var data: ?[*]u8 = null;
    // Deleting it asks for the next piece.
    const status = x.XGetWindowProperty(b.display, b.clip_window, property, 0, 1 << 28, 1, 0, &kind, &format, &count, &after, &data);
    defer if (data) |d| {
        _ = x.XFree(d);
    };
    if (status != 0) {
        t.bytes.clearRetainingCapacity();
        t.in_pieces = false;
        return true;
    }
    if (kind == b.atoms.INCR) {
        t.bytes.clearRetainingCapacity();
        t.in_pieces = true;
        return false;
    }
    const bytes: []const u8 = if (format == 8 and data != null) data.?[0..count] else "";
    if (!piece) {
        t.bytes.clearRetainingCapacity();
        t.in_pieces = false;
    }
    if (kind == x.XA_STRING) {
        for (bytes) |byte| {
            var utf8: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(byte, &utf8) catch unreachable;
            try t.bytes.appendSlice(b.gpa, utf8[0..n]);
        }
    } else try t.bytes.appendSlice(b.gpa, bytes);
    if (piece and 0 < bytes.len) return false;
    t.in_pieces = false;
    return true;
}

fn answerRequest(b: *X11, r: *const x.SelectionRequestEvent) void {
    // Very old programs give no property.
    const property = if (r.property != 0) r.property else r.target;
    const has_files = r.selection == b.atoms.XdndSelection and 0 < b.dragged_files.items.len;
    const is_files = has_files and r.target == b.atoms.@"text/uri-list";
    const text = if (is_files)
        b.dragged_files.items
    else if (r.selection == b.atoms.XdndSelection)
        b.dragged.items
    else
        b.copied.get(if (r.selection == x.XA_PRIMARY) .primary else .clipboard).items;
    const plain = b.atoms.@"text/plain;charset=utf-8";
    const is_utf8 = r.target == b.atoms.UTF8_STRING or r.target == plain or r.target == b.atoms.@"text/plain";
    const is_ascii = for (text) |c| {
        if (128 <= c) break false;
    } else true;
    var given = true;
    if (r.target == b.atoms.TARGETS) {
        var buffer: [6]x.Atom = undefined;
        var targets: std.ArrayList(x.Atom) = .initBuffer(&buffer);
        targets.appendAssumeCapacity(b.atoms.TARGETS);
        if (has_files) targets.appendAssumeCapacity(b.atoms.@"text/uri-list");
        targets.appendSliceAssumeCapacity(&.{ b.atoms.UTF8_STRING, plain, b.atoms.@"text/plain" });
        if (is_ascii) targets.appendAssumeCapacity(x.XA_STRING);
        _ = x.XChangeProperty(b.display, r.requestor, property, x.XA_ATOM, 32, 0, targets.items.ptr, @intCast(targets.items.len));
    } else if ((is_files or is_utf8 or (r.target == x.XA_STRING and is_ascii)) and
        text.len < 4 * @max(x.XMaxRequestSize(b.display), x.XExtendedMaxRequestSize(b.display)) - 100)
    {
        _ = x.XChangeProperty(b.display, r.requestor, property, r.target, 8, 0, text.ptr, @intCast(text.len));
    } else given = false;
    var answer: x.Event = .{ .selection = .{
        .type = x.SelectionNotify,
        .serial = 0,
        .send_event = 1,
        .display = b.display,
        .window = r.requestor,
        .selection = r.selection,
        .target = r.target,
        .property = if (given) property else 0,
        .time = r.time,
    } };
    _ = x.XSendEvent(b.display, r.requestor, 0, 0, &answer);
}

// Drag and drop to other programs. The messages are those of XDND.

fn sendMessage(b: *X11, to: x.Id, kind: x.Atom, data: [5]c_long) void {
    var e: x.Event = .{ .client = .{
        .type = x.ClientMessage,
        .serial = 0,
        .send_event = 1,
        .display = b.display,
        .window = to,
        .message_type = kind,
        .format = 32,
        .data = data,
    } };
    _ = x.XSendEvent(b.display, to, 0, 0, &e);
    _ = x.XFlush(b.display);
}

fn long(v: c_ulong) c_long {
    return @bitCast(v);
}

fn drag(context: *anyopaque, what: platform.Drag) Error!platform.Below {
    const b = from(context);
    const o = &b.drag_out;
    switch (what) {
        .start => |content| {
            // The last one may still wait for an answer.
            b.leaveTarget();
            b.dragged.clearRetainingCapacity();
            b.dragged_files.clearRetainingCapacity();
            switch (content) {
                .text => |text| try b.dragged.appendSlice(b.gpa, text),
                .files => |paths| {
                    for (paths, 0..) |path, i| {
                        if (0 < i) try b.dragged.append(b.gpa, '\n');
                        try b.dragged.appendSlice(b.gpa, path);
                    }
                    try files.appendAddresses(b.gpa, &b.dragged_files, paths);
                    // For more than the three that fit into the message.
                    const all = b.dragTypes();
                    _ = x.XChangeProperty(b.display, b.clip_window, b.atoms.XdndTypeList, x.XA_ATOM, 32, 0, &all, all.len);
                },
            }
            _ = x.XSetSelectionOwner(b.display, b.atoms.XdndSelection, b.clip_window, b.time);
        },
        .move => |p| {
            const px = b.units.place(p.x);
            const py = b.units.place(p.y);
            const target = switch (b.windowBelow(px, py)) {
                .own => |window| {
                    b.leaveTarget();
                    return .{ .window = window };
                },
                .other => |id| id,
            };
            if (target != o.target) {
                b.leaveTarget();
                o.target = target;
                const has_files = 0 < b.dragged_files.items.len;
                const all = b.dragTypes();
                const first = if (has_files) all[0..3] else all[1..4];
                if (target != 0) b.sendMessage(target, b.atoms.XdndEnter, .{
                    long(b.clip_window),
                    @as(c_long, @min(xdnd_version, b.versionOf(target))) << 24 | @intFromBool(has_files),
                    long(first[0]),
                    long(first[1]),
                    long(first[2]),
                });
            }
            if (target == 0) return .{ .elsewhere = false };
            o.x = px;
            o.y = py;
            o.moved = true;
            if (!o.waiting) b.sendPosition();
        },
        .drop => if (o.target != 0) {
            o.dropped = true;
            if (!o.waiting) b.sendDrop();
        },
        .cancel => b.leaveTarget(),
    }
    return .{ .elsewhere = o.accepted };
}

/// The first one is only for files.
fn dragTypes(b: *const X11) [4]x.Atom {
    return .{ b.atoms.@"text/uri-list", b.atoms.UTF8_STRING, b.atoms.@"text/plain;charset=utf-8", b.atoms.@"text/plain" };
}

/// Zero if the other one does not know the protocol.
fn windowBelow(b: *X11, px: i32, py: i32) union(enum) { own: *Window, other: x.Id } {
    var id = b.root;
    while (true) {
        var cx: c_int = 0;
        var cy: c_int = 0;
        var child: x.Id = 0;
        if (x.XTranslateCoordinates(b.display, b.root, id, px, py, &cx, &cy, &child) == 0 or child == 0) return .{ .other = 0 };
        id = child;
        if (b.find(id)) |s| return if (s.kind == .normal) .{ .own = s.window } else .{ .other = 0 };
        if (0 < b.versionOf(id)) return .{ .other = id };
    }
}

fn versionOf(b: *X11, id: x.Id) x.Atom {
    var found: [1]x.Atom = .{0};
    return if (0 < b.readAtoms(id, b.atoms.XdndAware, &found).len) found[0] else 0;
}

fn readAtoms(b: *X11, id: x.Id, property: x.Atom, buffer: []x.Atom) []x.Atom {
    var kind: x.Atom = 0;
    var format: c_int = 0;
    var count: c_ulong = 0;
    var after: c_ulong = 0;
    var data: ?[*]u8 = null;
    const status = x.XGetWindowProperty(b.display, id, property, 0, @intCast(buffer.len), 0, x.XA_ATOM, &kind, &format, &count, &after, &data);
    defer if (data) |d| {
        _ = x.XFree(d);
    };
    if (status != 0 or kind != x.XA_ATOM or format != 32) return &.{};
    const all: [*]const x.Atom = @ptrCast(@alignCast(data orelse return &.{}));
    const n = @min(count, buffer.len);
    @memcpy(buffer[0..n], all[0..n]);
    return buffer[0..n];
}

fn leaveTarget(b: *X11) void {
    const target = b.drag_out.target;
    b.drag_out = .{};
    if (target != 0) b.sendMessage(target, b.atoms.XdndLeave, .{ long(b.clip_window), 0, 0, 0, 0 });
}

fn sendPosition(b: *X11) void {
    const o = &b.drag_out;
    o.moved = false;
    o.waiting = true;
    const place = @as(c_long, o.x & 0xffff) << 16 | (o.y & 0xffff);
    b.sendMessage(o.target, b.atoms.XdndPosition, .{ long(b.clip_window), 0, place, long(b.time), long(b.atoms.XdndActionCopy) });
}

fn sendDrop(b: *X11) void {
    if (!b.drag_out.accepted) return b.leaveTarget();
    b.sendMessage(b.drag_out.target, b.atoms.XdndDrop, .{ long(b.clip_window), 0, long(b.time), 0, 0 });
    // The text is kept, as the other program is going to ask for it.
    b.drag_out = .{};
}

fn dragAnswered(b: *X11, m: *const x.ClientMessageEvent) void {
    const o = &b.drag_out;
    if (o.target == 0 or m.data[0] != long(o.target)) return;
    o.waiting = false;
    o.accepted = m.data[1] & 1 != 0;
    if (o.moved) {
        b.sendPosition();
    } else if (o.dropped) return b.sendDrop();
    if (!o.dropped) app.dragAccepted(o.accepted);
}

// Drag and drop from other programs

fn dispatchDrag(b: *X11, shown: Shown, m: *const x.ClientMessageEvent) void {
    const d = &b.drag_in;
    const kind = m.message_type;
    const source: x.Id = @bitCast(m.data[0]);
    if (kind == b.atoms.XdndEnter) {
        // The last one may have ended without a word.
        app.dragLeave();
        d.* = .{ .source = source, .type = b.chooseType(source, m), .window = shown.id };
        return;
    }
    if (source != d.source or source == 0) return;
    if (kind == b.atoms.XdndPosition) {
        const r = shown.window.widget().rect;
        const place = m.data[2];
        d.x = b.units.pointBack(@floatFromInt(@as(i16, @truncate(place >> 16)))) - r.x;
        d.y = b.units.pointBack(@floatFromInt(@as(i16, @truncate(place)))) - r.y;
        const dragged: event.Dragged = if (d.type == b.atoms.@"text/uri-list") .files else .text;
        const accepted = d.type != 0 and app.dragOver(shown.window, d.x, d.y, dragged);
        // The 2 asks for all positions, not only those outside of the rectangle.
        b.sendMessage(source, b.atoms.XdndStatus, .{
            long(shown.id),
            if (accepted) 3 else 2,
            0,
            0,
            if (accepted) long(b.atoms.XdndActionCopy) else 0,
        });
    } else if (kind == b.atoms.XdndLeave) {
        d.* = .{};
        app.dragLeave();
    } else if (kind == b.atoms.XdndDrop) {
        if (d.type == 0) return b.finishDrop(null);
        b.dropping.in_pieces = false;
        _ = x.XConvertSelection(b.display, b.atoms.XdndSelection, d.type, b.atoms._FLTK_DROP, b.clip_window, @bitCast(m.data[2]));
    }
}

fn chooseType(b: *X11, source: x.Id, m: *const x.ClientMessageEvent) x.Atom {
    var buffer: [100]x.Atom = undefined;
    // The message has room for three.
    const offered = if (m.data[1] & 1 != 0) b.readAtoms(source, b.atoms.XdndTypeList, &buffer) else few: {
        for (buffer[0..3], m.data[2..5]) |*to, v| to.* = @bitCast(v);
        break :few buffer[0..3];
    };
    const wanted = [_]x.Atom{
        b.atoms.@"text/uri-list",
        b.atoms.UTF8_STRING,
        b.atoms.@"text/plain;charset=utf-8",
        b.atoms.@"text/plain",
        x.XA_STRING,
    };
    for (wanted) |v| if (std.mem.indexOfScalar(x.Atom, offered, v) != null) return v;
    return 0;
}

/// Null if there is nothing after all.
fn finishDrop(b: *X11, bytes: ?[]const u8) void {
    const d = b.drag_in;
    if (d.source == 0) return;
    // Something else may be dragged here before this returns.
    b.drag_in = .{};
    const taken = if (bytes) |v| b.deliver(d, v) catch |err| failed: {
        app.fail(err);
        break :failed false;
    } else false;
    if (!taken) app.dragLeave();
    b.sendMessage(d.source, b.atoms.XdndFinished, .{
        long(d.window),
        @intFromBool(taken),
        if (taken) long(b.atoms.XdndActionCopy) else 0,
        0,
        0,
    });
}

fn deliver(b: *X11, d: DragIn, bytes: []const u8) error{OutOfMemory}!bool {
    var arena: std.heap.ArenaAllocator = .init(b.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const window = (b.find(d.window) orelse return false).window;
    if (d.type == b.atoms.@"text/uri-list") if (try files.fromAddresses(a, bytes)) |paths|
        return app.dropped(window, d.x, d.y, .{ .files = paths });
    var text = std.mem.trimEnd(u8, bytes, "\x00");
    // Those of web pages.
    if (d.type == b.atoms.@"text/uri-list") text = std.mem.trimEnd(u8, text, "\r\n");
    if (text.len == 0) return false;
    if (!std.unicode.utf8ValidateSlice(text)) {
        var utf8: std.ArrayList(u8) = .empty;
        for (text) |byte| {
            var buffer: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(byte, &buffer) catch unreachable;
            try utf8.appendSlice(a, buffer[0..n]);
        }
        text = utf8.items;
    }
    return app.dropped(window, d.x, d.y, .{ .text = try a.dupe(u8, text) });
}

// Menus

fn grab(context: *anyopaque, handle: ?platform.Handle) void {
    const b = from(context);
    b.grabbed = handle != null;
    if (handle) |h| {
        const id: x.Id = @backingInt(h);
        const mask = x.ButtonPressMask | x.ButtonReleaseMask | x.PointerMotionMask | x.EnterWindowMask | x.LeaveWindowMask;
        // If another program has a grab the menu works anyway, but does not
        // notice clicks elsewhere.
        _ = x.XGrabPointer(b.display, id, 1, mask, x.GrabModeAsync, x.GrabModeAsync, 0, 0, x.CurrentTime);
        _ = x.XGrabKeyboard(b.display, id, 1, x.GrabModeAsync, x.GrabModeAsync, x.CurrentTime);
    } else {
        _ = x.XUngrabKeyboard(b.display, x.CurrentTime);
        _ = x.XUngrabPointer(b.display, x.CurrentTime);
    }
    _ = x.XFlush(b.display);
}

fn setCursor(context: *anyopaque, handle: platform.Handle, cursor: platform.Cursor) void {
    const b = from(context);
    if (cursor == .picture) {
        const id = b.pictureCursor(cursor.picture) catch 0;
        _ = x.XDefineCursor(b.display, @backingInt(handle), id);
        // The window keeps it.
        if (id != 0) _ = x.XFreeCursor(b.display, id);
        _ = x.XFlush(b.display);
        return;
    }
    const kept = b.cursors.getPtr(cursor);
    if (kept.* == 0 and cursor != .default) kept.* = b.makeCursor(cursor);
    // Zero stands for that of the parent.
    _ = x.XDefineCursor(b.display, @backingInt(handle), kept.*);
    _ = x.XFlush(b.display);
}

/// Zero if this system has no such cursors.
fn pictureCursor(b: *X11, picture: *const platform.CursorPicture) error{OutOfMemory}!x.Id {
    const functions = b.picture_functions orelse find: {
        b.picture_functions = @as(?x.Xcursor, null);
        var library = for ([_][]const u8{ "libXcursor.so.1", "libXcursor.so" }) |name| {
            break std.DynLib.open(name) catch continue;
        } else return 0;
        b.picture_functions = @as(?x.Xcursor, .{
            .create = library.lookup(*const x.XcursorImageCreate, "XcursorImageCreate") orelse return 0,
            .load = library.lookup(*const x.XcursorImageLoadCursor, "XcursorImageLoadCursor") orelse return 0,
            .destroy = library.lookup(*const x.XcursorImageDestroy, "XcursorImageDestroy") orelse return 0,
        });
        break :find b.picture_functions.?;
    } orelse return 0;
    const p = try picture.scaled(b.gpa, b.units.scale);
    defer p.image.deinit(b.gpa);
    const image = functions.create(@intCast(p.image.width), @intCast(p.image.height)) orelse return error.OutOfMemory;
    defer functions.destroy(image);
    image.xhot = p.x;
    image.yhot = p.y;
    for (image.pixels[0 .. p.image.rgba.len / 4], 0..) |*to, i| {
        const s = p.image.rgba[4 * i ..][0..4];
        to.* = @as(u32, s[3]) << 24 | premultiplied(s[0], s[3]) << 16 | premultiplied(s[1], s[3]) << 8 | premultiplied(s[2], s[3]);
    }
    return functions.load(b.display, image);
}

fn premultiplied(v: u8, alpha: u8) u32 {
    return (@as(u32, v) * alpha + 127) / 255;
}

fn makeCursor(b: *X11, cursor: platform.Cursor.Kind) x.Id {
    // The names are those in X11/cursorfont.h. Themes replace them.
    const shape: c_uint = switch (cursor) {
        .default, .picture => return 0,
        .arrow => 68, // left_ptr
        .cross => 130, // tcross
        .wait => 150, // watch
        .insert => 152, // xterm
        .hand => 60, // hand2
        .help => 92, // question_arrow
        .move => 52, // fleur
        .ns => 116, // sb_v_double_arrow
        .we => 108, // sb_h_double_arrow
        .nwse => return b.drawnCursor(&CursorPicture.nwse),
        .nesw => return b.drawnCursor(&CursorPicture.nesw),
        .no => return b.drawnCursor(&CursorPicture.no),
        .none => return b.drawnCursor(&CursorPicture.none),
    };
    return x.XCreateFontCursor(b.display, shape);
}

fn drawnCursor(b: *X11, picture: *const CursorPicture) x.Id {
    const bits = x.XCreateBitmapFromData(b.display, b.root, &picture.bits, 16, 16);
    defer _ = x.XFreePixmap(b.display, bits);
    const mask = x.XCreateBitmapFromData(b.display, b.root, &picture.mask, 16, 16);
    defer _ = x.XFreePixmap(b.display, mask);
    const black: x.Color = .{ .red = 0, .green = 0, .blue = 0 };
    const white: x.Color = .{ .red = 0xffff, .green = 0xffff, .blue = 0xffff };
    return x.XCreatePixmapCursor(b.display, bits, mask, &black, &white, 8, 8);
}

/// 16 by 16 pixels. There are no such cursors in the font.
const CursorPicture = struct {
    bits: [32]u8,
    mask: [32]u8,

    const none: CursorPicture = .{ .bits = @splat(0), .mask = @splat(0) };
    const nwse: CursorPicture = .{
        .bits = .{
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x78, 0x00, 0x38, 0x00, 0x78, 0x00, 0xe8, 0x00, 0xc0, 0x01,
            0x80, 0x03, 0x00, 0x17, 0x00, 0x1e, 0x00, 0x1c, 0x00, 0x1e, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        },
        .mask = .{
            0x00, 0x00, 0x00, 0x00, 0xfc, 0x00, 0xfc, 0x00, 0x7c, 0x00, 0xfc, 0x00, 0xfc, 0x01, 0xec, 0x03,
            0xc0, 0x37, 0x80, 0x3f, 0x00, 0x3f, 0x00, 0x3e, 0x00, 0x3f, 0x00, 0x3f, 0x00, 0x00, 0x00, 0x00,
        },
    };
    const nesw: CursorPicture = .{
        .bits = .{
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1e, 0x00, 0x1c, 0x00, 0x1e, 0x00, 0x17, 0x80, 0x03,
            0xc0, 0x01, 0xe8, 0x00, 0x78, 0x00, 0x38, 0x00, 0x78, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        },
        .mask = .{
            0x00, 0x00, 0x00, 0x00, 0x00, 0x3f, 0x00, 0x3f, 0x00, 0x3e, 0x00, 0x3f, 0x80, 0x3f, 0xc0, 0x37,
            0xec, 0x03, 0xfc, 0x01, 0xfc, 0x00, 0x7c, 0x00, 0xfc, 0x00, 0xfc, 0x00, 0x00, 0x00, 0x00, 0x00,
        },
    };
    const no: CursorPicture = .{
        .bits = .{
            0x00, 0x00, 0xc0, 0x03, 0xf0, 0x0f, 0x38, 0x1c, 0x3c, 0x30, 0x7c, 0x30, 0xe6, 0x60, 0xc6, 0x61,
            0x86, 0x63, 0x06, 0x67, 0x0c, 0x3e, 0x0c, 0x3c, 0x38, 0x1c, 0xf0, 0x0f, 0xc0, 0x03, 0x00, 0x00,
        },
        .mask = .{
            0xc0, 0x03, 0xf0, 0x0f, 0xf8, 0x1f, 0xfc, 0x3f, 0x7e, 0x7c, 0xfe, 0x78, 0xff, 0xf1, 0xef, 0xf3,
            0xcf, 0xf7, 0x8f, 0xff, 0x1e, 0x7f, 0x3e, 0x7e, 0xfc, 0x3f, 0xf8, 0x1f, 0xf0, 0x0f, 0xc0, 0x03,
        },
    };
};

/// The monitor there, or all of them together without libXinerama.
fn screenAt(context: *anyopaque, px: i32, py: i32) Rectangle {
    const b = from(context);
    const n = x.XDefaultScreen(b.display);
    const u = b.units;
    const all: Rectangle = .sized(x.XDisplayWidth(b.display, n), x.XDisplayHeight(b.display, n));
    const r = b.monitorAt(u.place(px), u.place(py)) orelse all;
    // Only what is there as a whole.
    const left = u.lengthBack(r.x);
    const top = u.lengthBack(r.y);
    return .init(left, top, u.pointBack(@floatFromInt(r.right())) - left, u.pointBack(@floatFromInt(r.bottom())) - top);
}

/// Asks each time, as they may change. In pixels. If the point is between them it is the
/// nearest one.
fn monitorAt(b: *X11, px: i32, py: i32) ?Rectangle {
    const query = b.monitors_function orelse find: {
        b.monitors_function = @as(?*const x.XineramaQueryScreens, null);
        var library = for ([_][]const u8{ "libXinerama.so.1", "libXinerama.so" }) |name| {
            break std.DynLib.open(name) catch continue;
        } else return null;
        b.monitors_function = library.lookup(*const x.XineramaQueryScreens, "XineramaQueryScreens");
        break :find b.monitors_function.?;
    };
    var count: c_int = 0;
    const list = (query orelse return null)(b.display, &count) orelse return null;
    defer _ = x.XFree(list);
    var best: ?Rectangle = null;
    var least: i64 = std.math.maxInt(i64);
    for (list[0..@intCast(count)]) |m| {
        const r: Rectangle = .init(m.x, m.y, m.width, m.height);
        if (r.isEmpty()) continue;
        const dx: i64 = @max(r.x - px, px - (r.right() - 1), 0);
        const dy: i64 = @max(r.y - py, py - (r.bottom() - 1), 0);
        if (least <= dx * dx + dy * dy) continue;
        least = dx * dx + dy * dy;
        best = r;
    }
    return best;
}

fn at(b: *const X11, px: c_int, py: c_int, state: c_uint) platform.Incoming.Pointer {
    return .{ .x = b.units.pointBack(@floatFromInt(px)), .y = b.units.pointBack(@floatFromInt(py)), .modifiers = modifiers(state) };
}

fn modifiers(state: c_uint) event.Modifiers {
    return .{
        .shift = state & 1 != 0,
        .caps_lock = state & 2 != 0,
        .ctrl = state & 4 != 0,
        .alt = state & 8 != 0,
        .num_lock = state & 16 != 0,
        .meta = state & 64 != 0,
    };
}

fn dispatchKey(b: *X11, shown: Shown, e: *x.KeyEvent) void {
    const window = shown.window;
    const down = e.type == x.KeyPress;
    const code: u8 = @truncate(e.keycode);

    var bytes: [64]u8 = undefined;
    var typed: x.KeySym = 0;
    var utf8: [4]u8 = undefined;
    var text: []const u8 = "";
    var large: []u8 = &.{};
    defer b.gpa.free(large);
    if (down and shown.ic != null) {
        text = b.lookUp(shown.ic.?, e, &typed, &bytes, &large) catch |err| return app.fail(err);
    } else {
        const len = x.XLookupString(e, &bytes, bytes.len, &typed, null);
        if (e.state & 4 != 0 and len == 1) {
            // Control characters, which have no keysym of their own.
            text = bytes[0..1];
        } else if (character(typed)) |c| {
            const n = std.unicode.utf8Encode(c, &utf8) catch 0;
            text = utf8[0..n];
        }
    }
    // What comes from an input method, dead keys or the compose key belongs to no key.
    if (code == 0) {
        if (0 < text.len) app.dispatch(window, .{ .text = text });
        return;
    }

    const taken = b.taken[@intFromBool(down)][code];
    const is_back = taken.time != 0 and taken.time == e.time;
    const repeated = if (is_back) taken.repeated else down and b.keys_down.isSet(code);
    if (!is_back) b.keys_down.setValue(code, down);

    // The key without shift, so that shortcuts work the same everywhere.
    var key = x.XkbKeycodeToKeysym(b.display, code, 0, 0);
    if (0xff95 <= key and key <= 0xff9f) {
        // The keypad gives digits or moves the cursor, depending on num lock.
        const cursor = [_]event.Key{ .home, .left, .up, .right, .down, .page_up, .page_down, .end, .clear, .insert, .delete };
        if (typed != key) key = typed else {
            key = @backingInt(cursor[key - 0xff95]);
            text = "";
        }
    }
    key = switch (key) {
        0xffeb => @backingInt(event.Key.left_meta),
        0xffec => @backingInt(event.Key.right_meta),
        0xfe03, 0xff7e => @backingInt(event.Key.right_alt),
        // Shift and tab.
        0xfe20 => @backingInt(event.Key.tab),
        else => key,
    };
    app.dispatch(window, .{ .key = .{
        .key = @fromBackingInt(@intCast(@as(u32, @truncate(key)))),
        .down = down,
        .repeated = repeated,
        .modifiers = modifiers(e.state),
        .text = if (down) text else "",
    } });
}

/// What the input method makes of a key, in one of the two buffers. Free the large one.
fn lookUp(b: *X11, ic: *x.IC, e: *x.KeyEvent, typed: *x.KeySym, small: []u8, large: *[]u8) error{OutOfMemory}![]const u8 {
    var status: c_int = 0;
    var len = x.Xutf8LookupString(ic, e, small.ptr, @intCast(small.len), typed, &status);
    var buffer = small;
    if (status == x.BufferOverflow) {
        large.* = try b.gpa.alloc(u8, @intCast(len));
        buffer = large.*;
        len = x.Xutf8LookupString(ic, e, buffer.ptr, len, typed, &status);
    }
    if (status != x.LookupChars and status != x.LookupBoth) return "";
    const text = buffer[0..@intCast(len)];
    return if (std.unicode.utf8ValidateSlice(text)) text else "";
}

/// What a key types, for when there is no input method.
fn character(key: x.KeySym) ?u21 {
    return switch (key) {
        0x20...0x7e, 0xa0...0xff => @intCast(key),
        0x01000100...0x0110ffff => @intCast(key - 0x01000000),
        0x20ac => 0x20ac,
        0xff08, 0xff09, 0xff0d, 0xff1b => @intCast(key & 0x7f),
        0xff8d => '\r',
        0xffaa...0xffaf, 0xffb0...0xffb9 => @intCast(key - 0xff80),
        0xffff => 127,
        else => null,
    };
}

/// The few parts of Xlib that are used.
const x = struct {
    const Id = c_ulong;
    const Atom = c_ulong;
    const KeySym = c_ulong;
    const Time = c_ulong;
    const Bool = c_int;
    const Display = opaque {};
    const Image = opaque {};
    const GC = *opaque {};
    const Color = extern struct { pixel: c_ulong = 0, red: c_ushort, green: c_ushort, blue: c_ushort, flags: u8 = 0, pad: u8 = 0 };
    const Visual = extern struct {
        ext_data: ?*anyopaque,
        visualid: c_ulong,
        class: c_int,
        red_mask: c_ulong,
        green_mask: c_ulong,
        blue_mask: c_ulong,
        bits_per_rgb: c_int,
        map_entries: c_int,
    };

    const SetWindowAttributes = extern struct {
        background_pixmap: Id = 0,
        background_pixel: c_ulong = 0,
        border_pixmap: Id = 0,
        border_pixel: c_ulong = 0,
        bit_gravity: c_int = 0,
        win_gravity: c_int = 0,
        backing_store: c_int = 0,
        backing_planes: c_ulong = 0,
        backing_pixel: c_ulong = 0,
        save_under: Bool = 0,
        event_mask: c_long = 0,
        do_not_propagate_mask: c_long = 0,
        override_redirect: Bool = 0,
        colormap: Id = 0,
        cursor: Id = 0,
    };

    const SizeHints = extern struct {
        flags: c_long = 0,
        x: c_int = 0,
        y: c_int = 0,
        width: c_int = 0,
        height: c_int = 0,
        min_width: c_int = 0,
        min_height: c_int = 0,
        max_width: c_int = 0,
        max_height: c_int = 0,
        width_inc: c_int = 0,
        height_inc: c_int = 0,
        min_aspect: [2]c_int = .{ 0, 0 },
        max_aspect: [2]c_int = .{ 0, 0 },
        base_width: c_int = 0,
        base_height: c_int = 0,
        win_gravity: c_int = 0,
    };

    const AnyEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        window: Id,
    };
    const KeyEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        window: Id,
        root: Id,
        subwindow: Id,
        time: Time,
        x: c_int,
        y: c_int,
        x_root: c_int,
        y_root: c_int,
        state: c_uint,
        keycode: c_uint,
        same_screen: Bool,
    };
    const ButtonEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        window: Id,
        root: Id,
        subwindow: Id,
        time: Time,
        x: c_int,
        y: c_int,
        x_root: c_int,
        y_root: c_int,
        state: c_uint,
        button: c_uint,
        same_screen: Bool,
    };
    const MotionEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        window: Id,
        root: Id,
        subwindow: Id,
        time: Time,
        x: c_int,
        y: c_int,
        x_root: c_int,
        y_root: c_int,
        state: c_uint,
        is_hint: u8,
        same_screen: Bool,
    };
    const CrossingEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        window: Id,
        root: Id,
        subwindow: Id,
        time: Time,
        x: c_int,
        y: c_int,
        x_root: c_int,
        y_root: c_int,
        mode: c_int,
        detail: c_int,
        same_screen: Bool,
        focus: Bool,
        state: c_uint,
    };
    const FocusEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        window: Id,
        mode: c_int,
        detail: c_int,
    };
    const ExposeEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        window: Id,
        x: c_int,
        y: c_int,
        width: c_int,
        height: c_int,
        count: c_int,
    };
    const ConfigureEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        event: Id,
        window: Id,
        x: c_int,
        y: c_int,
        width: c_int,
        height: c_int,
        border_width: c_int,
        above: Id,
        override_redirect: Bool,
    };
    const ClientMessageEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        window: Id,
        message_type: Atom,
        format: c_int,
        data: [5]c_long,
    };
    const MappingEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        window: Id,
        request: c_int,
        first_keycode: c_int,
        count: c_int,
    };
    const SelectionRequestEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        owner: Id,
        requestor: Id,
        selection: Atom,
        target: Atom,
        property: Atom,
        time: Time,
    };
    const SelectionEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        /// Really the requestor.
        window: Id,
        selection: Atom,
        target: Atom,
        property: Atom,
        time: Time,
    };
    const PropertyEvent = extern struct {
        type: c_int,
        serial: c_ulong,
        send_event: Bool,
        display: ?*Display,
        window: Id,
        atom: Atom,
        time: Time,
        state: c_int,
    };
    const Event = extern union {
        selection_request: SelectionRequestEvent,
        selection: SelectionEvent,
        property: PropertyEvent,
        type: c_int,
        any: AnyEvent,
        key: KeyEvent,
        button: ButtonEvent,
        motion: MotionEvent,
        crossing: CrossingEvent,
        focus: FocusEvent,
        expose: ExposeEvent,
        configure: ConfigureEvent,
        client: ClientMessageEvent,
        mapping: MappingEvent,
        pad: [24]c_long,
    };

    const KeyPress = 2;
    const KeyRelease = 3;
    const ButtonPress = 4;
    const ButtonRelease = 5;
    const MotionNotify = 6;
    const EnterNotify = 7;
    const LeaveNotify = 8;
    const FocusIn = 9;
    const FocusOut = 10;
    const Expose = 12;
    const ConfigureNotify = 22;
    const PropertyNotify = 28;
    const SelectionRequest = 30;
    const SelectionNotify = 31;
    const ClientMessage = 33;
    const MappingNotify = 34;

    const KeyPressMask = 1 << 0;
    const KeyReleaseMask = 1 << 1;
    const ButtonPressMask = 1 << 2;
    const ButtonReleaseMask = 1 << 3;
    const EnterWindowMask = 1 << 4;
    const LeaveWindowMask = 1 << 5;
    const PointerMotionMask = 1 << 6;
    const ExposureMask = 1 << 15;
    const StructureNotifyMask = 1 << 17;
    const FocusChangeMask = 1 << 21;
    const PropertyChangeMask = 1 << 22;
    const SubstructureNotifyMask = 1 << 19;
    const SubstructureRedirectMask = 1 << 20;
    const PropertyNewValue = 0;
    const QueuedAlready = 0;
    const CurrentTime = 0;
    const GrabModeAsync = 1;

    const NotifyGrab = 1;
    const NotifyUngrab = 2;
    const NotifyInferior = 2;
    const NotifyPointer = 5;

    const InputOutput = 1;
    const NorthWestGravity = 1;
    const CWBackPixel = 1 << 1;
    const CWBitGravity = 1 << 4;
    const CWOverrideRedirect = 1 << 9;
    const CWEventMask = 1 << 11;
    const ZPixmap = 2;
    const XA_PRIMARY = 1;
    const XA_ATOM = 4;
    const XA_CARDINAL = 6;
    const XA_STRING = 31;
    const USPosition = 1 << 0;
    const PMinSize = 1 << 4;
    const PMaxSize = 1 << 5;

    extern fn XOpenDisplay(?[*:0]const u8) ?*Display;
    extern fn XCloseDisplay(*Display) c_int;
    extern fn XDefaultScreen(*Display) c_int;
    extern fn XDefaultDepth(*Display, c_int) c_int;
    extern fn XDefaultVisual(*Display, c_int) *Visual;
    extern fn XRootWindow(*Display, c_int) Id;
    extern fn XConnectionNumber(*Display) c_int;
    extern fn XInternAtom(*Display, [*:0]const u8, Bool) Atom;
    extern fn XCreateGC(*Display, Id, c_ulong, ?*anyopaque) ?GC;
    extern fn XFreeGC(*Display, GC) c_int;
    extern fn XCreateWindow(*Display, Id, c_int, c_int, c_uint, c_uint, c_uint, c_int, c_uint, *Visual, c_ulong, *SetWindowAttributes) Id;
    extern fn XDestroyWindow(*Display, Id) c_int;
    extern fn XMapRaised(*Display, Id) c_int;
    extern fn XUnmapWindow(*Display, Id) c_int;
    extern fn XSync(*Display, Bool) c_int;
    extern fn XIconifyWindow(*Display, Id, c_int) c_int;
    extern fn XGetDefault(*Display, [*:0]const u8, [*:0]const u8) ?[*:0]const u8;
    extern fn XResizeWindow(*Display, Id, c_uint, c_uint) c_int;
    extern fn XMoveResizeWindow(*Display, Id, c_int, c_int, c_uint, c_uint) c_int;
    extern fn XTranslateCoordinates(*Display, Id, Id, c_int, c_int, *c_int, *c_int, *Id) Bool;
    extern fn XStoreName(*Display, Id, [*:0]const u8) c_int;
    extern fn XChangeProperty(*Display, Id, Atom, Atom, c_int, c_int, *const anyopaque, c_int) c_int;
    extern fn XSetWMProtocols(*Display, Id, *Atom, c_int) c_int;
    extern fn XSetWMNormalHints(*Display, Id, *SizeHints) void;
    extern fn XSetTransientForHint(*Display, Id, Id) c_int;
    extern fn XCreateImage(*Display, *Visual, c_uint, c_int, c_int, [*]const u8, c_uint, c_uint, c_int, c_int) ?*Image;
    extern fn XPutImage(*Display, Id, GC, *Image, c_int, c_int, c_int, c_int, c_uint, c_uint) c_int;
    extern fn XFree(*anyopaque) c_int;
    extern fn XCreateSimpleWindow(*Display, Id, c_int, c_int, c_uint, c_uint, c_uint, c_ulong, c_ulong) Id;
    extern fn XSelectInput(*Display, Id, c_long) c_int;
    extern fn XSetSelectionOwner(*Display, Atom, Id, Time) c_int;
    extern fn XGetSelectionOwner(*Display, Atom) Id;
    extern fn XConvertSelection(*Display, Atom, Atom, Atom, Id, Time) c_int;
    extern fn XGetWindowProperty(*Display, Id, Atom, c_long, c_long, Bool, Atom, *Atom, *c_int, *c_ulong, *c_ulong, *?[*]u8) c_int;
    extern fn XSendEvent(*Display, Id, Bool, c_long, *Event) c_int;
    extern fn XMaxRequestSize(*Display) c_long;
    extern fn XExtendedMaxRequestSize(*Display) c_long;
    extern fn XGrabPointer(*Display, Id, Bool, c_uint, c_int, c_int, Id, Id, Time) c_int;
    extern fn XGrabKeyboard(*Display, Id, Bool, c_int, c_int, Time) c_int;
    extern fn XUngrabPointer(*Display, Time) c_int;
    extern fn XUngrabKeyboard(*Display, Time) c_int;
    extern fn XDisplayWidth(*Display, c_int) c_int;
    extern fn XDisplayHeight(*Display, c_int) c_int;
    extern fn XEventsQueued(*Display, c_int) c_int;
    extern fn XSetErrorHandler(*const fn (*Display, *anyopaque) callconv(.c) c_int) ?*const anyopaque;
    const MonitorInfo = extern struct { number: c_int, x: c_short, y: c_short, width: c_short, height: c_short };
    const XineramaQueryScreens = fn (*Display, *c_int) callconv(.c) ?[*]MonitorInfo;
    const ShapeCombineMask = fn (*Display, Id, c_int, c_int, c_int, Id, c_int) callconv(.c) void;
    extern fn XFlush(*Display) c_int;
    extern fn XPending(*Display) c_int;
    extern fn XNextEvent(*Display, *Event) c_int;
    extern fn XCheckTypedWindowEvent(*Display, Id, c_int, *Event) Bool;
    extern fn XRefreshKeyboardMapping(*MappingEvent) c_int;
    extern fn XCreateFontCursor(*Display, c_uint) Id;
    extern fn XCreatePixmapCursor(*Display, Id, Id, *const Color, *const Color, c_uint, c_uint) Id;
    extern fn XCreateBitmapFromData(*Display, Id, [*]const u8, c_uint, c_uint) Id;
    extern fn XFreePixmap(*Display, Id) c_int;
    extern fn XDefineCursor(*Display, Id, Id) c_int;
    extern fn XFreeCursor(*Display, Id) c_int;
    const XcursorImage = extern struct { version: c_uint, size: c_uint, width: c_uint, height: c_uint, xhot: c_uint, yhot: c_uint, delay: c_uint, pixels: [*]c_uint };
    const XcursorImageCreate = fn (c_int, c_int) callconv(.c) ?*XcursorImage;
    const XcursorImageLoadCursor = fn (*Display, *const XcursorImage) callconv(.c) Id;
    const XcursorImageDestroy = fn (*XcursorImage) callconv(.c) void;
    const Xcursor = struct { create: *const XcursorImageCreate, load: *const XcursorImageLoadCursor, destroy: *const XcursorImageDestroy };
    extern fn XQueryKeymap(*Display, *[32]u8) c_int;
    const IM = opaque {};
    const IC = opaque {};
    const FontSet = opaque {};
    const Point = extern struct { x: c_short, y: c_short };
    const IMStyles = extern struct { count: c_ushort, supported: [*]c_ulong };
    const IMCallback = extern struct { data: ?*anyopaque, function: *const fn (?*IM, ?*anyopaque, ?*anyopaque) callconv(.c) void };
    const ICCallback = extern struct { data: ?*anyopaque, function: *const fn (?*IC, ?*anyopaque, ?*anyopaque) callconv(.c) c_int };
    /// The string is of characters of the locale, or wide ones.
    const IMText = extern struct { length: c_ushort, looks: ?[*]const c_ulong, is_wide: Bool, string: ?*const anyopaque };
    /// Without a text it is removed.
    const ComposedChange = extern struct { caret: c_int, first: c_int, count: c_int, text: ?*const IMText };
    const CaretMove = extern struct { position: c_int, direction: c_uint, style: c_uint };
    const CaretForward = 0;
    const CaretBackward = 1;
    const CaretToStart = 8;
    const CaretToEnd = 9;
    const CaretTo = 10;
    /// Reversed or highlighted. All of it may be underlined.
    const look_of_chosen: c_ulong = 0x1 | 0x4;
    const IMPreeditCallbacks: c_ulong = 0x2;
    const IMPreeditPosition: c_ulong = 0x4;
    const IMPreeditNothing: c_ulong = 0x8;
    const IMPreeditNone: c_ulong = 0x10;
    const IMStatusNothing: c_ulong = 0x400;
    const IMStatusNone: c_ulong = 0x800;
    const BufferOverflow = -1;
    const LookupChars = 2;
    const LookupBoth = 4;
    const LC_CTYPE: c_int = if (@import("builtin").os.tag == .linux) 0 else 2;
    const LC_CTYPE_MASK: c_int = switch (@import("builtin").os.tag) {
        .linux => 1,
        .freebsd, .dragonfly => 2,
        else => 4,
    };
    const Locale = opaque {};
    extern fn newlocale(c_int, [*:0]const u8, ?*Locale) ?*Locale;
    extern fn uselocale(?*Locale) ?*Locale;
    extern fn freelocale(*Locale) void;
    extern fn setlocale(c_int, ?[*:0]const u8) ?[*:0]u8;
    extern fn XSupportsLocale() Bool;
    extern fn XSetLocaleModifiers([*:0]const u8) ?[*:0]u8;
    extern fn XOpenIM(*Display, ?*anyopaque, ?[*:0]u8, ?[*:0]u8) ?*IM;
    extern fn XCloseIM(*IM) c_int;
    extern fn XLocaleOfIM(*IM) ?[*:0]const u8;
    extern fn Xutf8ResetIC(*IC) ?[*:0]u8;
    extern fn XPeekEvent(*Display, *Event) c_int;
    extern fn XGetIMValues(*IM, ...) ?[*:0]u8;
    extern fn XSetIMValues(*IM, ...) ?[*:0]u8;
    extern fn XCreateIC(*IM, ...) ?*IC;
    extern fn XDestroyIC(*IC) void;
    extern fn XGetICValues(*IC, ...) ?[*:0]u8;
    extern fn XSetICValues(*IC, ...) ?[*:0]u8;
    extern fn XSetICFocus(*IC) void;
    extern fn XUnsetICFocus(*IC) void;
    extern fn XVaCreateNestedList(c_int, ...) ?*anyopaque;
    extern fn XFilterEvent(*Event, Id) Bool;
    extern fn Xutf8LookupString(*IC, *KeyEvent, [*]u8, c_int, *KeySym, *c_int) c_int;
    extern fn XCreateFontSet(*Display, [*:0]const u8, *?[*]?[*:0]u8, *c_int, *?[*:0]u8) ?*FontSet;
    extern fn XFreeFontSet(*Display, *FontSet) void;
    extern fn XFreeStringList([*]?[*:0]u8) void;
    extern fn XLookupString(*KeyEvent, [*]u8, c_int, *KeySym, ?*anyopaque) c_int;
    extern fn XkbKeycodeToKeysym(*Display, u8, c_uint, c_uint) KeySym;
    extern fn XkbSetDetectableAutoRepeat(*Display, Bool, ?*Bool) Bool;
};

test "changes of what is composed" {
    const gpa = std.testing.allocator;
    var s: Shown = .{ .id = 0, .window = undefined, .kind = .normal, .rect = .{} };
    defer s.composed.deinit(gpa);
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    const line = 2;
    const chosen = 1;
    const Step = struct { string: ?[*:0]const u8, looks: []const c_ulong = &.{}, first: c_int = 0, count: c_int = 0, caret: c_int = 0, expected: []const u8, at: usize = 0, part: [2]usize = .{ 0, 0 } };
    for ([_]Step{
        .{ .string = "\u{306b}", .looks = &.{line}, .caret = 1, .expected = "\u{306b}", .at = 3 },
        .{ .string = "\u{307b}a", .looks = &.{ line, line }, .first = 1, .caret = 2, .expected = "\u{306b}\u{307b}a", .at = 6 },
        // Only the looks.
        .{ .string = null, .looks = &.{ chosen, chosen }, .first = 1, .count = 2, .caret = 1, .expected = "\u{306b}\u{307b}a", .at = 3, .part = .{ 3, 7 } },
        // Fewer looks than characters, and places that are not there.
        .{ .string = "xyz", .looks = &.{chosen}, .first = 1, .count = 1, .caret = 99, .expected = "\u{306b}xyza", .at = 7, .part = .{ 3, 4 } },
        .{ .string = "b", .first = 50, .count = 50, .caret = -1, .expected = "\u{306b}xyzab", .part = .{ 3, 4 } },
        .{ .string = "", .first = 0, .count = 99, .expected = "" },
    }) |step| {
        const t: x.IMText = .{ .length = @intCast(step.looks.len), .looks = step.looks.ptr, .is_wide = 0, .string = @ptrCast(step.string) };
        try s.changeComposed(gpa, &.{ .caret = step.caret, .first = step.first, .count = step.count, .text = &t });
        text.clearRetainingCapacity();
        const now = try s.composedText(gpa, &text);
        try std.testing.expectEqualStrings(step.expected, now.text);
        try std.testing.expectEqual(step.at, now.caret);
        try std.testing.expectEqual(step.part, now.chosen);
    }
    try s.changeComposed(gpa, &.{ .caret = 0, .first = 0, .count = 0, .text = null });
    const wide = [_]std.c.wchar_t{ 0x306b, 'a' };
    try s.changeComposed(gpa, &.{ .caret = 0, .first = 0, .count = 0, .text = &.{ .length = 2, .looks = null, .is_wide = 1, .string = &wide } });
    try std.testing.expectEqual(2, s.composed.items.len);
}
