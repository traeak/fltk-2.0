// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Lets the user choose a file, several of them, a directory, or a name to save
//! something as. ask() opens a window for that and waits.
//!
//!     const result = try fltk.FileChooser.ask("Open", .{
//!         .filters = &.{.{ .label = "Pictures", .pattern = "*.{png,jpg}" }},
//!     }) orelse return;
//!     defer result.deinit();
//!     open(result.path());
//!
//! In the name field the user can also type a path, "~" for the home directory,
//! or a pattern such as *.zig to see only those files.

const std = @import("std");
const app = @import("app.zig");
const Browser = @import("Browser.zig");
const Button = @import("Button.zig");
const Canvas = @import("Canvas.zig");
const Event = @import("event.zig").Event;
const FilePreview = @import("FilePreview.zig");
const Group = @import("Group.zig");
const Input = @import("Input.zig");
const Item = @import("items.zig").Item;
const Menu = @import("Menu.zig");
const Preferences = @import("Preferences.zig");
const PathBar = @import("PathBar.zig");
const TiledGroup = @import("TiledGroup.zig");
const FileIcon = @import("FileIcon.zig");
const Symbol = @import("Symbol.zig");
const Widget = @import("Widget.zig");
const label_text = @import("label.zig");
const Window = @import("Window.zig");
const dialog = @import("dialog.zig");
const files = @import("files.zig");
const layouts = @import("Layout.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const row = layouts.row;
const column = layouts.column;
const fixed = layouts.fixed;
const grow = layouts.grow;
const FileChooser = @This();

const Error = Widget.Error;

pub const Kind = enum { open, open_many, directory, save };

pub const Filter = struct { label: []const u8, pattern: []const u8 };

pub const Place = struct { label: []const u8, path: []const u8 };

pub const Options = struct {
    kind: Kind = .open,
    /// Where to begin. If null this is where the last chooser was.
    directory: ?[]const u8 = null,
    /// What is in the name field at first.
    name: []const u8 = "",
    /// See files.match for the patterns. "All files" comes after them if it is
    /// not there.
    filters: []const Filter = &.{},
    filter: usize = 0,
    /// Ask before an existing file is chosen to save to.
    confirm_overwrite: bool = true,
    preview: bool = true,
    /// Such as "Import". If null it depends on the kind.
    accept_label: ?[]const u8 = null,
};

/// Shown below the home directory, for favorites of the program or the user.
/// They must stay valid while there is a chooser.
pub var places: []const Place = &.{};

/// If there is one the user can add directories to the places, and it remembers them. Saved at once
/// when they change. The names in it are those of FLTK 2, so
/// openUser(gpa, io, "fltk.org", "filechooser") has the favorites of its programs. It must
/// stay valid while there is a chooser.
pub var favorites: ?*Preferences = null;
/// As in FLTK 2.
const most_favorites = 100;

/// Change these for other languages.
pub var texts: Texts = .{};

pub const Texts = struct {
    open: []const u8 = "&Open",
    save: []const u8 = "&Save",
    choose: []const u8 = "&Choose",
    name: []const u8 = "&Name:",
    all_files: []const u8 = "All files",
    home: []const u8 = "Home",
    /// Those that are there, in the home directory.
    in_home: []const []const u8 = &.{ "Desktop", "Documents", "Downloads" },
    computer: []const u8 = "Computer",
    favorite: []const u8 = "&Favorite",
    favorite_tooltip: []const u8 = "Keep this directory in the list",
    up: []const u8 = "Go up",
    new_directory: []const u8 = "New &directory",
    new_directory_name: []const u8 = "Name of the new directory:",
    hidden: []const u8 = "Show &hidden",
    preview: []const u8 = "&Preview",
    column_name: []const u8 = "Name",
    column_size: []const u8 = "Size",
    column_time: []const u8 = "Changed",
    replace: []const u8 = "There already is a file with this name. Replace it?",
    cannot_open: []const u8 = "This cannot be opened:",
    cannot_create: []const u8 = "This cannot be created:",
    cannot_save: []const u8 = "This cannot be saved:",
    not_there: []const u8 = "It does not exist",
    not_allowed: []const u8 = "Permission denied",
    not_directory: []const u8 = "It is not a directory",
    not_file: []const u8 = "It is not a file",
};

/// What the callback is for.
pub const Outcome = enum { accepted, canceled };

const Row = struct {
    entry: files.Entry,
    info: ?Info = null,
    selected: bool = false,

    /// Zero if nothing is known, as for links to nowhere.
    const Info = struct { size: u64 = 0, seconds: i64 = 0, known: bool = false };
};

const Sorting = struct {
    by: enum { name, size, time } = .name,
    backwards: bool = false,
};

/// Seconds until the preview appears.
const preview_delay = 0.15;

group: Group,
kind: Kind,
confirm_overwrite: bool,
/// Always absolute.
directory: []u8 = &.{},
rows: []Row = &.{},
/// Has the rows and their names.
rows_arena: std.heap.ArenaAllocator,
/// Has what stays the same.
arena: std.heap.ArenaAllocator,
filters: []Filter = &.{},
/// Typed into the name field. Used instead of a filter.
typed_pattern: ?[]u8 = null,
sorting: Sorting = .{},
/// Set before the callback.
outcome: Outcome = .canceled,
chosen: std.heap.ArenaAllocator,
/// Absolute. More than one only for .open_many.
paths: []const []const u8 = &.{},

up: *Button,
path_bar: *PathBar,
new_directory: *Button,
place_list: *Browser,
/// How many of them are not favorites.
fixed_places: usize = 0,
/// Null without favorites.
favorite: ?*Button = null,
list: *Browser,
preview: *FilePreview,
name: *Input,
filter_menu: *Menu,
show_hidden: *Button,
show_preview: *Button,
accept_button: *Button,
accept_label: []const u8 = "",
accept_text: [80]u8 = undefined,
pattern_row: PatternRow = undefined,
row_text: std.ArrayList(u8) = .empty,

const vtable: Widget.VTable = .{
    .draw = Group.drawWidget,
    .handle = handle,
    .layout = Group.layoutWidget,
    .measure = Group.measureWidget,
    .destroy = destroy,
};

/// Calls back when the user is done, see "outcome" and "paths".
pub fn create(parent: *Group, rect: Rectangle, options: Options) Error!*FileChooser {
    const f = try app.gpa.create(FileChooser);
    f.* = .{
        .group = .init(&vtable, rect, ""),
        .kind = options.kind,
        .confirm_overwrite = options.confirm_overwrite,
        .rows_arena = .init(app.gpa),
        .arena = .init(app.gpa),
        .chosen = .init(app.gpa),
        .up = undefined,
        .path_bar = undefined,
        .new_directory = undefined,
        .place_list = undefined,
        .list = undefined,
        .preview = undefined,
        .name = undefined,
        .filter_menu = undefined,
        .show_hidden = undefined,
        .show_preview = undefined,
        .accept_button = undefined,
    };
    errdefer f.group.widget.destroy();
    const g = &f.group;
    const arena = f.arena.allocator();

    f.up = try .create(g, .{}, "@8->");
    f.up.widget.tooltip = texts.up;
    f.up.widget.setCallback(upPushed, f);
    try f.up.widget.addShortcut(.{ .key = .up, .alt = true });
    f.path_bar = try .create(g, .{});
    f.path_bar.widget.setCallback(partClicked, f);
    f.new_directory = try .create(g, .{}, texts.new_directory);
    f.new_directory.widget.setCallback(newDirectory, f);

    const tiles: *TiledGroup = try .create(g, .{});
    // With the check button below it, if there is one.
    const side: ?*Group = if (favorites != null) try .create(&tiles.group, .{}, "") else null;
    f.place_list = try .create(side orelse &tiles.group, .{}, "");
    f.place_list.columns = 12;
    f.place_list.rows = 1;
    f.place_list.group.widget.when = .{ .release = true };
    f.place_list.group.widget.setCallback(placeChosen, f);
    try f.addPlaces();
    if (side) |s| {
        const b: *Button = try .createCheck(s, .{}, texts.favorite);
        b.widget.tooltip = texts.favorite_tooltip;
        b.widget.setCallback(favoriteChanged, f);
        f.favorite = b;
        try s.setLayout(column(&.{ grow(f.place_list), fixed(b) }), .{ .border = 0 });
    }
    f.list = try .create(&tiles.group, .{}, "");
    f.list.multiple = options.kind == .open_many;
    f.list.rows = 14;
    f.list.group.widget.when = .{ .changed = true, .enter_key = true };
    f.list.group.widget.setCallback(listChanged, f);
    try f.pattern_row.init(f.list.items);
    f.list.source = .{ .context = f, .vtable = &source_vtable, .flat = true };
    f.list.dragging = .{ .context = f, .start = dragRows };
    const text_size: i32 = @intFromFloat(f.list.group.widget.style.get(.text_size));
    f.list.row_height = @max(FileIcon.size + 2, text_size + 6);
    try f.list.setColumns(&.{
        .{ .label = texts.column_name, .width = 14 * text_size, .grow = 1 },
        .{ .label = texts.column_size, .width = 5 * text_size },
        .{ .label = texts.column_time, .width = 9 * text_size + 6 },
    });
    f.preview = try .create(&tiles.group, .{});
    try tiles.setTiles(row(&.{ fixed(if (side) |s| &s.widget else &f.place_list.group.widget), grow(f.list), fixed(f.preview) }));

    f.name = try .create(g, .{}, texts.name);
    f.name.columns = 24;
    f.name.widget.when = .{ .changed = true };
    f.name.widget.setCallback(typed, f);
    try f.name.setText(options.name);
    f.filter_menu = try .create(.choice, g, .{}, "");
    f.filter_menu.widget().setCallback(filterChosen, f);
    try f.setFilters(arena, options.filters, options.filter);

    f.show_hidden = try .createCheck(g, .{}, texts.hidden);
    f.show_hidden.widget.setCallback(hiddenChanged, f);
    f.show_preview = try .createCheck(g, .{}, texts.preview);
    f.show_preview.widget.setCallback(previewChanged, f);
    _ = f.show_preview.widget.setState(options.preview);
    if (!options.preview or options.kind == .directory) f.preview.widget.hide();
    if (options.kind == .directory) f.show_preview.widget.hide();

    f.accept_label = try arena.dupe(u8, options.accept_label orelse switch (options.kind) {
        .open, .open_many => texts.open,
        .save => texts.save,
        .directory => texts.choose,
    });
    f.accept_button = try .createReturn(g, .{}, f.accept_label);
    f.accept_button.widget.setCallback(acceptPushed, f);
    const cancel: *Button = try .create(g, .{}, dialog.cancel);
    cancel.widget.setCallback(cancelPushed, f);
    // There has to be room for the number, too.
    if (f.list.multiple) f.accept_button.widget.label = try std.fmt.allocPrint(arena, "{s} (888)", .{f.accept_label});
    try layouts.sameWidth(&.{ &f.accept_button.widget, &cancel.widget });

    try g.setLayout(column(&.{
        fixed(row(&.{ fixed(f.up), grow(f.path_bar), fixed(f.new_directory) })),
        grow(tiles),
        fixed(row(&.{ grow(f.name), fixed(f.filter_menu) })),
        fixed(row(&.{
            fixed(f.show_hidden),
            fixed(f.show_preview),
            grow(layouts.space),
            fixed(f.accept_button),
            fixed(cancel),
        })),
    }), .{});

    try f.begin(options.directory);
    f.updateAccept();
    // Without what comes after the dot, to type another name.
    if (0 < options.name.len) f.name.select(std.fs.path.stem(options.name).len, 0);
    try parent.add(&g.widget);
    return f;
}

fn destroy(w: *Widget) void {
    const f: *FileChooser = @alignCast(@fieldParentPtr("group", w.asGroup().?));
    app.removeTimeout(.{ .function = updatePreview, .data = f });
    f.group.deinit();
    app.gpa.free(f.directory);
    if (f.typed_pattern) |p| app.gpa.free(p);
    f.row_text.deinit(app.gpa);
    f.rows_arena.deinit();
    f.arena.deinit();
    f.chosen.deinit();
    app.gpa.destroy(f);
}

fn handle(w: *Widget, e: Event) bool {
    const f: *FileChooser = @alignCast(@fieldParentPtr("group", w.asGroup().?));
    const m = app.current.modifiers;
    const text = app.current.text;
    // Letters that nothing else takes are for the name, not for the buttons.
    if (e == .key and !f.name.widget.isFocused() and
        0 < text.len and ' ' < text[0] and text[0] != 127 and !m.ctrl and !m.alt and !m.meta and f.name.widget.takeFocus())
    {
        f.name.select(f.name.text().len, 0);
        return f.name.widget.send(.key);
    }
    switch (e) {
        // It is already there if it is from here. A directory would be opened.
        .dnd_drag => {
            const from = app.current.dragged_from;
            if (app.current.dragged != .text and from != &f.preview.widget and from != &f.list.group.widget) return true;
        },
        .dnd_drop => {
            if (app.current.files.len == 0) return false;
            f.showDropped(app.current.files[0]) catch |err| app.fail(err);
            return true;
        },
        else => {},
    }
    return Group.handleWidget(w, e);
}

fn of(data: ?*anyopaque) *FileChooser {
    return @ptrCast(@alignCast(data.?));
}

fn addPlaces(f: *FileChooser) Error!void {
    const home = files.home();
    if (home) |path| {
        try f.addPlace(texts.home, path);
        for (texts.in_home) |name| {
            const inside = try std.fs.path.join(f.arena.allocator(), &.{ path, name });
            if (files.kindOf(app.io, inside) == .directory) try f.addPlace(name, inside);
        }
    }
    const root = if (home) |path| std.fs.path.parsePath(path).root else "/";
    if (@import("builtin").os.tag != .windows) try f.addPlace(texts.computer, root);
    for (places) |p| try f.addPlace(p.label, p.path);
    f.fixed_places = f.place_list.items.children.items.len;
    const prefs = favorites orelse return;
    for (0..most_favorites) |i| {
        var buffer: [20]u8 = undefined;
        const path = prefs.root.text(favoriteName(&buffer, i)) orelse break;
        if (path.len == 0) break;
        // Edited, or from another system.
        if (std.fs.path.isAbsolute(path)) try f.addFavorite(path);
    }
}

fn favoriteName(buffer: *[20]u8, index: usize) []const u8 {
    return std.fmt.bufPrint(buffer, "favorite{d:0>2}", .{index}) catch unreachable;
}

fn addFavorite(f: *FileChooser, path: []const u8) Error!void {
    const name = std.fs.path.basename(path);
    try f.addPlace(if (0 < name.len) name else path, path);
}

fn placeOf(w: *const Widget) *const Place {
    return @ptrCast(@alignCast(w.callback.data.?));
}

fn findFavorite(f: *const FileChooser, path: []const u8) ?*Widget {
    return for (f.place_list.items.children.items[f.fixed_places..]) |w| {
        if (std.mem.eql(u8, placeOf(w).path, path)) break w;
    } else null;
}

fn favoriteChanged(w: *Widget, data: ?*anyopaque) void {
    const f = of(data);
    f.setFavorite(w.flags.state) catch |err| switch (err) {
        error.SaveFailed, error.AccessDenied => f.complain(texts.cannot_save, favorites.?.path, err),
        else => |e| app.fail(e),
    };
}

fn setFavorite(f: *FileChooser, on: bool) (Error || Preferences.SaveError)!void {
    const prefs = favorites orelse return;
    const old = f.findFavorite(f.directory);
    if (on and old == null and f.place_list.items.children.items.len - f.fixed_places < most_favorites) {
        try f.addFavorite(f.directory);
    } else if (!on) if (old) |w| {
        _ = try f.place_list.selectOnly(null);
        w.destroy();
    };
    f.place_list.rowsChanged();
    try f.showPlace();
    const list = f.place_list.items.children.items[f.fixed_places..];
    for (0..most_favorites) |i| {
        var buffer: [20]u8 = undefined;
        const name = favoriteName(&buffer, i);
        if (i < list.len) prefs.root.setText(name, placeOf(list[i]).path) catch |err| switch (err) {
            error.InvalidName => unreachable,
            error.OutOfMemory => |e| return e,
        } else _ = prefs.root.remove(name);
    }
    try prefs.save();
}

/// Shows which place the directory is, if any.
fn showPlace(f: *FileChooser) Error!void {
    var here: ?Browser.Mark = null;
    for (f.place_list.items.children.items, 0..) |w, i| {
        if (std.mem.eql(u8, placeOf(w).path, f.directory)) here = .init(&.{@intCast(i)});
    }
    _ = try f.place_list.selectOnly(here);
    if (f.favorite) |b| _ = b.widget.setState(f.findFavorite(f.directory) != null);
}

/// The label is not interpreted. The path is kept as the tooltip.
fn addPlace(f: *FileChooser, label: []const u8, path: []const u8) Error!void {
    const arena = f.arena.allocator();
    const i: *Item = try .create(f.place_list.items, try arena.dupe(u8, label), null);
    i.widget.flags.raw_label = true;
    i.widget.tooltip = try quoted(arena, path);
    const kept = try arena.create(Place);
    kept.* = .{ .label = i.widget.label, .path = try arena.dupe(u8, path) };
    i.widget.callback.data = kept;
}

fn setFilters(f: *FileChooser, arena: std.mem.Allocator, wanted: []const Filter, first: usize) Error!void {
    var all: std.ArrayList(Filter) = .empty;
    var has_all = false;
    for (wanted) |w| {
        if (std.mem.eql(u8, w.pattern, "*")) has_all = true;
        try all.append(arena, .{ .label = try arena.dupe(u8, w.label), .pattern = try arena.dupe(u8, w.pattern) });
    }
    if (!has_all) try all.append(arena, .{ .label = try arena.dupe(u8, texts.all_files), .pattern = "*" });
    f.filters = all.items;
    for (f.filters) |w| {
        const i: *Item = try .create(&f.filter_menu.group, w.label, null);
        i.widget.flags.raw_label = true;
    }
    f.filter_menu.setValue(@min(first, f.filters.len - 1));
    if (f.filters.len == 1 or f.kind == .directory) f.filter_menu.widget().hide();
}

/// The index of the filter that was used last.
pub fn filter(f: *const FileChooser) usize {
    return f.filter_menu.value() orelse 0;
}

// Directories

const LastDirectory = struct {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    var len: usize = 0;

    fn get() ?[]const u8 {
        return if (0 < len) buffer[0..len] else null;
    }
    fn set(path: []const u8) void {
        if (buffer.len < path.len) return;
        @memcpy(buffer[0..path.len], path);
        len = path.len;
    }
};

/// Goes to the first one that can be read.
fn begin(f: *FileChooser, wanted: ?[]const u8) Error!void {
    const cwd: ?[:0]u8 = std.Io.Dir.cwd().realPathFileAlloc(app.io, ".", app.gpa) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => null,
    };
    defer if (cwd) |path| app.gpa.free(path);
    // Others are relative to this.
    f.directory = try app.gpa.dupe(u8, cwd orelse files.home() orelse "/");
    for ([_]?[]const u8{ wanted, LastDirectory.get(), cwd, files.home(), "/" }) |try_path| {
        return f.go(try_path orelse continue) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => continue,
        };
    }
    try f.path_bar.setPath(f.directory);
}

/// The caller owns the result. Relative paths begin in the current directory.
fn absolute(f: *const FileChooser, gpa: std.mem.Allocator, path: []const u8) error{OutOfMemory}![]u8 {
    if (0 < path.len and path[0] == '~' and (path.len == 1 or std.fs.path.isSep(path[1]))) if (files.home()) |home| {
        return std.fs.path.resolveAlloc(gpa, &.{ home, std.mem.trimStart(u8, path[1..], "/\\") });
    };
    return std.fs.path.resolveAlloc(gpa, &.{ f.directory, path });
}

/// Shows another directory, or fails and stays in the old one.
pub fn go(f: *FileChooser, path: []const u8) !void {
    const new = try f.absolute(app.gpa, path);
    {
        errdefer app.gpa.free(new);
        try f.load(new);
    }
    app.gpa.free(f.directory);
    f.directory = new;
    try f.path_bar.setPath(new);
    if (std.mem.eql(u8, std.fs.path.dirname(new) orelse new, new)) f.up.widget.deactivate() else f.up.widget.activate();
    LastDirectory.set(new);
    f.list.area.scrollTo(0, 0);
    try f.showPlace();
}

fn load(f: *FileChooser, path: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(app.gpa);
    errdefer arena.deinit();
    const entries = try files.list(arena.allocator(), app.io, path, .{
        .pattern = f.typed_pattern orelse f.filters[f.filter()].pattern,
        .files = f.kind != .directory,
        .hidden = f.show_hidden.value(),
    });
    const rows = try arena.allocator().alloc(Row, entries.len);
    for (rows, entries) |*r, e| r.* = .{ .entry = e };
    f.rows_arena.deinit();
    f.rows_arena = arena;
    f.rows = rows;
    f.list.setCurrent(null);
    f.sortRows(path);
    f.list.rowsChanged();
    try f.preview.setFile(null);
}

/// Reads the same directory again. Selects nothing.
pub fn reload(f: *FileChooser) void {
    f.load(f.directory) catch |err| f.complain(texts.cannot_open, f.directory, err);
    f.updateAccept();
}

/// Tells the user if this did not work.
fn visit(f: *FileChooser, path: []const u8) void {
    if (f.go(path)) |_| {
        if (f.kind != .save) f.name.setText("") catch |err| app.fail(err);
        f.updateAccept();
    } else |err| f.complain(texts.cannot_open, path, err);
}

/// Goes to the directory, or to the one of the file and selects that.
fn showDropped(f: *FileChooser, path: []const u8) Error!void {
    if (files.kindOf(app.io, path) == .directory) return f.visit(path);
    const directory = std.fs.path.dirname(path) orelse return;
    f.go(directory) catch |err| return f.complain(texts.cannot_open, directory, err);
    if (f.kind != .directory) {
        try f.name.setText(std.fs.path.basename(path));
        try f.completeName();
    }
    f.updateAccept();
}

fn complain(_: *FileChooser, what: []const u8, path: []const u8, err: anyerror) void {
    const why = switch (err) {
        error.OutOfMemory => return app.fail(error.OutOfMemory),
        error.FileNotFound => texts.not_there,
        error.AccessDenied, error.PermissionDenied => texts.not_allowed,
        error.NotDir => texts.not_directory,
        error.IsDir => texts.not_file,
        else => @errorName(err),
    };
    dialog.alert("{s}\n{s}\n{s}", .{ what, path, why }) catch |e| app.fail(e);
}

// Rows

fn infoOf(directory: []const u8, r: *Row) Row.Info {
    if (r.info) |i| return i;
    // Only asked for if it is seen or sorted by, as this may be slow.
    const path = std.fs.path.join(app.gpa, &.{ directory, r.entry.name }) catch return .{};
    defer app.gpa.free(path);
    const info: Row.Info = if (std.Io.Dir.cwd().statFile(app.io, path, .{})) |s|
        .{ .size = s.size, .seconds = std.math.cast(i64, @divFloor(s.mtime.nanoseconds, std.time.ns_per_s)) orelse 0, .known = true }
    else |_|
        .{};
    r.info = info;
    return info;
}

fn sortRows(f: *FileChooser, directory: []const u8) void {
    if (f.sorting.by != .name) for (f.rows) |*r| {
        _ = infoOf(directory, r);
    };
    std.mem.sort(Row, f.rows, f.sorting, rowBefore);
}

fn rowBefore(s: Sorting, a: Row, b: Row) bool {
    if (a.entry.is_directory != b.entry.is_directory) return a.entry.is_directory;
    const x, const y = if (s.backwards) .{ b, a } else .{ a, b };
    switch (s.by) {
        .name => {},
        // The size of a directory says nothing.
        .size => if (!a.entry.is_directory and x.info.?.size != y.info.?.size) return x.info.?.size < y.info.?.size,
        .time => if (x.info.?.seconds != y.info.?.seconds) return x.info.?.seconds < y.info.?.seconds,
    }
    if (s.by != .name) return files.lessThan(a.entry.name, b.entry.name);
    return files.lessThan(x.entry.name, y.entry.name);
}

fn sortBy(f: *FileChooser, chosen_column: usize) Error!void {
    const by: @FieldType(Sorting, "by") = @fromBackingInt(@intCast(chosen_column));
    f.sorting = if (f.sorting.by == by) .{ .by = by, .backwards = !f.sorting.backwards } else .{ .by = by };
    // The current one stays the same.
    const current = if (f.currentRow()) |r| r.entry.name else null;
    f.sortRows(f.directory);
    if (current) |name| for (f.rows, 0..) |r, i| if (r.entry.name.ptr == name.ptr) {
        const m: Browser.Mark = .init(&.{@intCast(i)});
        f.list.setCurrent(m);
        try f.list.reveal(m);
    };
    const labels = [_][]const u8{ texts.column_name, texts.column_size, texts.column_time };
    for (labels, 0..) |label, i| {
        const w = &f.list.header(i).?.widget;
        if (i != chosen_column) {
            try w.copyLabel(label);
            continue;
        }
        var buffer: [100]u8 = undefined;
        const text = std.fmt.bufPrint(&buffer, "{s} {s}", .{ label, if (f.sorting.backwards) "@8>" else "@2>" }) catch label;
        try w.copyLabel(text);
    }
    f.list.rowsChanged();
}

fn currentRow(f: *const FileChooser) ?*Row {
    const m = f.list.current orelse return null;
    const i = m.path()[0];
    return if (i < f.rows.len) &f.rows[i] else null;
}

/// Files only, if there are several.
fn countSelected(f: *const FileChooser) usize {
    var n: usize = 0;
    for (f.rows) |r| n += @intFromBool(r.selected and !r.entry.is_directory);
    return n;
}

const source_vtable: Browser.Source.VTable = .{
    .children = countRows,
    .item = rowItem,
    .flagsChanged = rowFlagsChanged,
    .deselectAll = deselectRows,
};

fn countRows(context: *anyopaque, path: []const u32) ?usize {
    return if (path.len == 0) of(context).rows.len else null;
}

fn rowItem(context: *anyopaque, path: []const u32) Error!*Widget {
    const f = of(context);
    const r = &f.rows[path[0]];
    const info = infoOf(f.directory, r);
    f.row_text.clearRetainingCapacity();
    try appendQuoted(app.gpa, &f.row_text, r.entry.name);
    var size_buffer: [16]u8 = undefined;
    var time_buffer: [24]u8 = undefined;
    for ([_][]const u8{
        "\t@r;",
        if (r.entry.is_directory or !info.known) "" else files.writeSize(&size_buffer, info.size),
        "\t@l;",
        if (info.known) files.writeTime(&time_buffer, info.seconds) else "",
    }) |part| try f.row_text.appendSlice(app.gpa, part);
    const p = &f.pattern_row;
    p.widget.label = f.row_text.items;
    p.widget.flags.selected = r.selected;
    p.icon = FileIcon.find(r.entry.name, r.entry.is_directory);
    p.width = f.list.columnWidth(0);
    return &p.widget;
}

fn rowFlagsChanged(context: *anyopaque, path: []const u32, w: *Widget) void {
    of(context).rows[path[0]].selected = w.flags.selected;
}

fn deselectRows(context: *anyopaque) bool {
    var any = false;
    for (of(context).rows) |*r| {
        any = any or r.selected;
        r.selected = false;
    }
    return any;
}

/// So that nothing in a name is taken for a command or another column.
fn appendQuoted(gpa: std.mem.Allocator, to: *std.ArrayList(u8), name: []const u8) error{OutOfMemory}!void {
    for (name) |c| {
        if (c == '@' or c == '&') try to.append(gpa, c);
        try to.append(gpa, if (c < ' ') '?' else c);
    }
}

fn quoted(gpa: std.mem.Allocator, name: []const u8) error{OutOfMemory}![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try appendQuoted(gpa, &out, name);
    return out.items;
}

/// An item with an icon. All rows use the same one.
const PatternRow = struct {
    widget: Widget,
    vtable: Widget.VTable,
    drawText: *const fn (*Widget, *Canvas) Error!void,
    icon: *const Symbol = &FileIcon.page,
    width: i32 = 0,

    fn init(p: *PatternRow, items: *Group) Error!void {
        // Items belong to a group. Only its looks are needed.
        const i: *Item = try .create(items, "", null);
        p.* = .{ .widget = i.widget, .vtable = i.widget.vtable.*, .drawText = i.widget.vtable.draw };
        i.widget.destroy();
        p.widget.parent = null;
        p.vtable.draw = drawRow;
        p.widget.vtable = &p.vtable;
    }

    fn drawRow(w: *Widget, c: *Canvas) Error!void {
        const p: *const PatternRow = @alignCast(@fieldParentPtr("widget", w));
        {
            // Room for the icon.
            const outer = label_text.column_start;
            defer label_text.column_start = outer;
            label_text.column_start = FileIcon.size + 6;
            try p.drawText(w, c);
        }
        const place = w.placed(.init(3, @divTrunc(w.rect.h - FileIcon.size, 2), FileIcon.size, FileIcon.size));
        // Those of the program may be larger.
        try c.pushClip(place.intersect(w.placed(.sized(p.width, w.rect.h))));
        defer c.popClip();
        try p.icon.draw(c, place);
    }
};

// What the user does. Callbacks may end the chooser, so nothing comes after them.

fn partClicked(_: *Widget, data: ?*anyopaque) void {
    const f = of(data);
    f.visit(f.path_bar.chosen());
}

fn upPushed(_: *Widget, data: ?*anyopaque) void {
    of(data).visit("..");
}

fn placeChosen(_: *Widget, data: ?*anyopaque) void {
    const f = of(data);
    const w = (f.place_list.currentItem() catch |err| return app.fail(err)) orelse return;
    f.visit(placeOf(w).path);
}

fn hiddenChanged(_: *Widget, data: ?*anyopaque) void {
    of(data).reload();
}

fn previewChanged(_: *Widget, data: ?*anyopaque) void {
    const f = of(data);
    if (f.show_preview.value()) f.preview.widget.show() else f.preview.widget.hide();
    updatePreview(f);
}

fn filterChosen(_: *Widget, data: ?*anyopaque) void {
    const f = of(data);
    f.dropPattern();
    f.reload();
}

fn dropPattern(f: *FileChooser) void {
    if (f.typed_pattern) |p| app.gpa.free(p);
    f.typed_pattern = null;
}

fn newDirectory(_: *Widget, data: ?*anyopaque) void {
    const f = of(data);
    const name = (dialog.input(texts.new_directory_name, "") catch |err| return app.fail(err)) orelse return;
    defer app.gpa.free(name);
    if (name.len == 0) return;
    const path = f.absolute(app.gpa, name) catch |err| return app.fail(err);
    defer app.gpa.free(path);
    std.Io.Dir.cwd().createDir(app.io, path, .default_dir) catch |err| if (err != error.PathAlreadyExists)
        return f.complain(texts.cannot_create, path, err);
    f.visit(path);
}

fn listChanged(_: *Widget, data: ?*anyopaque) void {
    const f = of(data);
    switch (f.list.reason) {
        .column => f.sortBy(f.list.chosen_column) catch |err| app.fail(err),
        .selected => f.showSelected() catch |err| app.fail(err),
        .activated => {
            const r = f.currentRow() orelse return;
            if (r.entry.is_directory) return f.visit(r.entry.name);
            f.accept();
        },
        .opened => {},
    }
}

/// To other programs, or other widgets of this one.
fn dragRows(context: *anyopaque, b: *Browser) app.Error!bool {
    const f = of(context);
    var arena: std.heap.ArenaAllocator = .init(app.gpa);
    defer arena.deinit();
    var all: std.ArrayList([]const u8) = .empty;
    const current = f.currentRow();
    for (f.rows) |*r| if (if (b.multiple) r.selected else r == current) {
        const path = try std.fs.path.join(arena.allocator(), &.{ f.directory, r.entry.name });
        // Not devices, and what is gone.
        switch (files.kindOf(app.io, path)) {
            .file, .directory => try all.append(arena.allocator(), path),
            else => {},
        }
    };
    if (all.items.len == 0) return false;
    try app.startDragFiles(&b.group.widget, all.items);
    return true;
}

fn showSelected(f: *FileChooser) Error!void {
    app.removeTimeout(.{ .function = updatePreview, .data = f });
    try app.addTimeout(preview_delay, .{ .function = updatePreview, .data = f });
    if (f.selectedRow()) |r| {
        // Keeps the name that something is to be saved as.
        if (f.kind != .save or !r.entry.is_directory) try f.name.setText(r.entry.name);
    } else if (f.kind != .save) try f.name.setText("");
    f.updateAccept();
}

/// If there is exactly one.
fn selectedRow(f: *const FileChooser) ?*Row {
    if (!f.list.multiple) return f.currentRow();
    var found: ?*Row = null;
    for (f.rows) |*r| if (r.selected) {
        if (found != null) return null;
        found = r;
    };
    return found;
}

fn updatePreview(data: ?*anyopaque) void {
    const f = of(data);
    app.removeTimeout(.{ .function = updatePreview, .data = f });
    if (!f.preview.widget.visible()) return;
    const r = f.selectedRow() orelse return f.preview.setFile(null) catch |err| app.fail(err);
    const path = std.fs.path.join(app.gpa, &.{ f.directory, r.entry.name }) catch |err| return app.fail(err);
    defer app.gpa.free(path);
    f.preview.setFile(path) catch |err| app.fail(err);
}

fn typed(_: *Widget, data: ?*anyopaque) void {
    const f = of(data);
    f.completeName() catch |err| app.fail(err);
    f.updateAccept();
}

fn completeName(f: *FileChooser) Error!void {
    const text = f.name.text();
    const deleted = app.current.key == .backspace or app.current.key == .delete;
    if (0 < text.len and std.fs.path.isSep(text[text.len - 1]) and !deleted) {
        const path = try f.absolute(app.gpa, text);
        defer app.gpa.free(path);
        // Says nothing if not, as there may be more to come.
        if (files.kindOf(app.io, path) != .directory) return;
        f.go(path) catch return;
        return f.name.setText("");
    }
    // Shows the rows that begin like this.
    var first: ?usize = null;
    var common: []const u8 = "";
    var exact: ?usize = null;
    if (0 < text.len) for (f.rows, 0..) |r, i| {
        const name = r.entry.name;
        if (!std.mem.startsWith(u8, name, text)) continue;
        if (name.len == text.len) exact = i;
        if (first == null) {
            first = i;
            common = name;
        } else common = common[0 .. std.mem.indexOfDiff(u8, common, name) orelse common.len];
    };
    const wanted: ?Browser.Mark = if (exact) |i| .init(&.{@intCast(i)}) else null;
    if (try f.list.selectOnly(wanted)) {
        app.removeTimeout(.{ .function = updatePreview, .data = f });
        try app.addTimeout(preview_delay, .{ .function = updatePreview, .data = f });
    }
    if (exact orelse first) |i| try f.list.reveal(.init(&.{@intCast(i)}));
    // To save, it would be wrong to turn a new name into an old one.
    if (deleted or f.kind == .save or f.name.cursor != text.len) return;
    // Not in the middle of a character.
    while (text.len < common.len and common.len < f.rows[first.?].entry.name.len and f.rows[first.?].entry.name[common.len] & 0xc0 == 0x80) common.len -= 1;
    if (common.len <= text.len) return;
    const typed_len = text.len;
    try f.name.setText(common);
    f.name.select(common.len, typed_len);
}

fn updateAccept(f: *FileChooser) void {
    const n = if (f.list.multiple) f.countSelected() else 0;
    const several = 0 < n and f.name.text().len == 0;
    const w = &f.accept_button.widget;
    if (several or f.kind == .directory or 0 < f.name.text().len) w.activate() else w.deactivate();
    const label = if (several) std.fmt.bufPrint(&f.accept_text, "{s} ({d})", .{ f.accept_label, n }) catch f.accept_label else f.accept_label;
    // The text in there may have changed at the same place.
    w.setLabel("");
    w.setLabel(label);
}

fn acceptPushed(_: *Widget, data: ?*anyopaque) void {
    of(data).accept();
}

fn cancelPushed(_: *Widget, data: ?*anyopaque) void {
    const f = of(data);
    f.outcome = .canceled;
    f.group.widget.doCallback();
}

/// What the button does.
fn accept(f: *FileChooser) void {
    f.tryAccept() catch |err| app.fail(err);
}

fn tryAccept(f: *FileChooser) app.Error!void {
    const text = f.name.text();
    if (text.len == 0) {
        if (f.kind == .directory) return f.finish(&.{f.directory});
        if (!f.list.multiple or f.countSelected() == 0) return;
        return f.finishSelected();
    }
    const path = try f.absolute(app.gpa, text);
    defer app.gpa.free(path);
    switch (files.kindOf(app.io, path)) {
        .directory => if (f.kind == .directory) try f.finish(&.{path}) else f.enter(path),
        .file, .other => |kind| switch (f.kind) {
            .directory => f.complain(texts.cannot_open, path, error.NotDir),
            .open, .open_many => try f.finish(&.{path}),
            .save => {
                if (kind == .other) return f.complain(texts.cannot_create, path, error.IsDir);
                if (f.confirm_overwrite and !try dialog.ask("{s}\n{s}", .{ path, texts.replace })) return;
                try f.finish(&.{path});
            },
        },
        .nothing => {
            if (f.kind == .save) {
                const parent = std.fs.path.dirname(path) orelse path;
                if (files.kindOf(app.io, parent) != .directory) return f.complain(texts.cannot_open, parent, error.FileNotFound);
                return f.finish(&.{path});
            }
            if (std.mem.indexOfAny(u8, text, "*?") != null) {
                const pattern = try app.gpa.dupe(u8, text);
                f.dropPattern();
                f.typed_pattern = pattern;
                try f.name.setText("");
                return f.reload();
            }
            f.complain(texts.cannot_open, path, error.FileNotFound);
        },
    }
}

/// Also clears the name when saving, as that was the directory.
fn enter(f: *FileChooser, path: []const u8) void {
    if (f.go(path)) |_| {
        f.name.setText("") catch |err| app.fail(err);
        f.updateAccept();
    } else |err| f.complain(texts.cannot_open, path, err);
}

fn finishSelected(f: *FileChooser) app.Error!void {
    var all: std.ArrayList([]const u8) = .empty;
    var arena: std.heap.ArenaAllocator = .init(app.gpa);
    defer arena.deinit();
    for (f.rows) |r| if (r.selected and !r.entry.is_directory)
        try all.append(arena.allocator(), try std.fs.path.join(arena.allocator(), &.{ f.directory, r.entry.name }));
    try f.finish(all.items);
}

fn finish(f: *FileChooser, paths: []const []const u8) app.Error!void {
    _ = f.chosen.reset(.free_all);
    f.paths = &.{};
    f.paths = try copyPaths(f.chosen.allocator(), paths);
    f.outcome = .accepted;
    f.group.widget.doCallback();
}

fn copyPaths(arena: std.mem.Allocator, paths: []const []const u8) error{OutOfMemory}![]const []const u8 {
    const all = try arena.alloc([]const u8, paths.len);
    for (all, paths) |*to, path| to.* = try arena.dupe(u8, path);
    return all;
}

// The window

pub const Result = struct {
    arena: std.heap.ArenaAllocator,
    /// At least one.
    paths: []const []const u8,
    /// The index of the filter.
    filter: usize,

    pub fn path(r: Result) []const u8 {
        return r.paths[0];
    }
    pub fn deinit(r: Result) void {
        r.arena.deinit();
    }
};

/// Waits until the user has chosen. Null for cancel.
pub fn ask(title: []const u8, options: Options) app.Error!?Result {
    const window: *Window = try .create(0, 0, title);
    defer window.destroy();
    const f: *FileChooser = try .create(&window.group, .{}, options);
    f.group.widget.setCallback(closeWindow, null);
    try window.group.setLayout(column(&.{grow(f)}), .{ .border = 0 });
    try window.exec();
    if (f.outcome == .canceled) return null;
    var arena: std.heap.ArenaAllocator = .init(app.gpa);
    errdefer arena.deinit();
    const paths = try copyPaths(arena.allocator(), f.paths);
    return .{ .arena = arena, .paths = paths, .filter = f.filter() };
}

fn closeWindow(w: *Widget, _: ?*anyopaque) void {
    w.topWindow().?.hide();
}
