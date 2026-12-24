// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A look for all widgets, made of nine-patch pictures, colors and sizes that are listed in a small
//! text. It is either a directory with the text in "theme.txt" and the pictures next to it, or
//! comes with the program:
//!
//!     const theme: *Theme = try .load("themes/blue", null);
//!     defer theme.deinit();
//!     theme.apply();
//!
//! A theme changes the styles that all widgets of a kind share, see Style. What a program sets for
//! a single widget stays. All of it is read before anything changes.

const std = @import("std");
const app = @import("app.zig");
const boxes = @import("boxes.zig");
const colors = @import("color.zig");
const Color = colors.Color;
const Font = @import("fonts.zig").Font;
const LabelType = @import("label.zig").LabelType;
const nine_patch = @import("nine_patch.zig");
const NinePatch = nine_patch.NinePatch;
const NinePatchBox = nine_patch.NinePatchBox;
const Popup = @import("Popup.zig");
const Style = @import("Style.zig");
const Symbol = @import("Symbol.zig");
const Allocator = std.mem.Allocator;
const Theme = @This();

arena: std.heap.ArenaAllocator,
/// These have their own memory.
images: std.ArrayList(*NinePatch) = .empty,
/// By the name of the normal picture.
found: std.StringHashMapUnmanaged(*const Symbol) = .empty,
changes: std.ArrayList(Change) = .empty,
popup_box: ?*const Symbol = null,
old_popup_box: *const Symbol = undefined,
background: ?Color = null,
old_colormap: colors.Colormap = undefined,
fades_inactive: ?bool = null,
old_fades_inactive: bool = undefined,
density: f32 = 1,

/// The one that is in use.
pub var current: ?*Theme = null;

/// What is not null is exchanged with what is in the style.
const Change = struct { style: *Style, new: Style, old: Style = .{} };

pub const Error = error{ OutOfMemory, InvalidTheme };

/// What is wrong with a theme.
pub const Problem = struct {
    /// Of theme.txt, from 1. Zero if it is not about one.
    line: usize = 0,
    buffer: [160]u8 = undefined,
    len: usize = 0,

    pub fn text(p: *const Problem) []const u8 {
        return p.buffer[0..p.len];
    }

    pub fn format(p: *const Problem, w: *std.Io.Writer) std.Io.Writer.Error!void {
        if (0 < p.line) try w.print("theme.txt:{d}: ", .{p.line});
        try w.writeAll(p.text());
    }
};

/// A picture that is part of the program.
pub const File = struct { name: []const u8, bytes: []const u8 };

const Source = union(enum) {
    directory: std.Io.Dir,
    files: []const File,

    /// Null if there is no such file.
    fn read(s: Source, gpa: Allocator, name: []const u8) error{ OutOfMemory, Unreadable }!?[]const u8 {
        switch (s) {
            .files => |list| {
                for (list) |f| if (std.mem.eql(u8, f.name, name)) return try gpa.dupe(u8, f.bytes);
                return null;
            },
            .directory => |d| return d.readFileAlloc(app.io, name, gpa, .limited(16 << 20)) catch |err| switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                error.FileNotFound => null,
                else => error.Unreadable,
            },
        }
    }
};

/// Reads a directory. The path is relative to the current one. `problem` gets what is wrong with an
/// InvalidTheme.
pub fn load(path: []const u8, problem: ?*Problem) Error!*Theme {
    var ignored: Problem = .{};
    const p = problem orelse &ignored;
    p.* = .{};
    var dir = std.Io.Dir.cwd().openDir(app.io, path, .{}) catch return fail(p, "cannot open the directory {s}", .{path});
    defer dir.close(app.io);
    const source: Source = .{ .directory = dir };
    const text = source.read(app.gpa, "theme.txt") catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unreadable => return fail(p, "cannot read theme.txt", .{}),
    } orelse return fail(p, "there is no theme.txt in {s}", .{path});
    defer app.gpa.free(text);
    return create(text, source, p);
}

/// With what is in the program, for instance from @embedFile. Nothing of it is needed afterwards.
pub fn parse(text: []const u8, pictures: []const File, problem: ?*Problem) Error!*Theme {
    var ignored: Problem = .{};
    const p = problem orelse &ignored;
    p.* = .{};
    return create(text, .{ .files = pictures }, p);
}

/// Goes back to the look from before if it is in use.
pub fn deinit(t: *Theme) void {
    t.remove();
    for (t.images.items) |i| i.deinit();
    var arena = t.arena;
    arena.deinit();
}

/// Uses it, in place of the last one. Widgets that are there already are measured again.
pub fn apply(t: *Theme) void {
    if (current == t) return;
    if (current) |c| c.undo();
    for (t.changes.items) |*c| {
        inline for (Style.fields) |name| if (@field(c.new, name)) |v| {
            @field(c.old, name) = @field(c.style, name);
            @field(c.style, name) = v;
        };
    }
    if (t.popup_box) |b| {
        t.old_popup_box = Popup.box;
        Popup.box = b;
    }
    if (t.background) |c| {
        t.old_colormap = colors.colormap;
        colors.setBackground(c);
    }
    if (t.fades_inactive) |v| {
        t.old_fades_inactive = Style.draw_boxes_inactive;
        Style.draw_boxes_inactive = v;
    }
    current = t;
    app.restyle();
}

/// Goes back to the look from before, if this one is in use.
pub fn remove(t: *Theme) void {
    if (current != t) return;
    t.undo();
    app.restyle();
}

fn undo(t: *Theme) void {
    current = null;
    for (t.changes.items) |*c| {
        inline for (Style.fields) |name| if (@field(c.new, name) != null) {
            @field(c.style, name) = @field(c.old, name);
        };
    }
    if (t.popup_box != null) Popup.box = t.old_popup_box;
    if (t.background != null) colors.colormap = t.old_colormap;
    if (t.fades_inactive != null) Style.draw_boxes_inactive = t.old_fades_inactive;
}

// Reading

fn fail(p: *Problem, comptime format_: []const u8, args: anytype) error{InvalidTheme} {
    var w: std.Io.Writer = .fixed(&p.buffer);
    // What does not fit is left out.
    w.print(format_, args) catch {};
    p.len = w.end;
    return error.InvalidTheme;
}

const Section = union(enum) {
    /// Before the first one.
    all,
    popup,
    style: usize,
};

fn create(text: []const u8, source: Source, p: *Problem) Error!*Theme {
    var arena: std.heap.ArenaAllocator = .init(app.gpa);
    const t = arena.allocator().create(Theme) catch |err| {
        arena.deinit();
        return err;
    };
    t.* = .{ .arena = arena };
    errdefer t.deinit();
    var section: Section = .all;
    var lines = std.mem.splitScalar(u8, if (std.mem.startsWith(u8, text, "\xef\xbb\xbf")) text[3..] else text, '\n');
    while (lines.next()) |whole| {
        p.line += 1;
        const line = std.mem.trim(u8, whole, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        if (line[0] == '[') {
            if (line[line.len - 1] != ']') return fail(p, "there is no ] after {s}", .{line});
            section = try t.findSection(std.mem.trim(u8, line[1 .. line.len - 1], " \t"), p);
            continue;
        }
        const equals = std.mem.indexOfScalar(u8, line, '=') orelse return fail(p, "neither a [name] nor name = value: {s}", .{line});
        const key = std.mem.trimEnd(u8, line[0..equals], " \t");
        const value = std.mem.trimStart(u8, line[equals + 1 ..], " \t");
        if (value.len == 0) return fail(p, "{s} has no value", .{key});
        try t.set(section, key, value, source, p);
    }
    p.line = 0;
    return t;
}

fn findSection(t: *Theme, name: []const u8, p: *Problem) Error!Section {
    if (std.mem.eql(u8, name, "Popup")) return .popup;
    const style = for (styles) |s| {
        if (std.mem.eql(u8, s.name, name)) break s.style;
    } else return fail(p, "there are no widgets called {s}", .{name});
    for (t.changes.items, 0..) |c, i| if (c.style == style) return .{ .style = i };
    try t.changes.append(t.arena.allocator(), .{ .style = style, .new = .{} });
    return .{ .style = t.changes.items.len - 1 };
}

fn set(t: *Theme, section: Section, key: []const u8, value: []const u8, source: Source, p: *Problem) Error!void {
    switch (section) {
        .all => if (std.mem.eql(u8, key, "background")) {
            t.background = Color.parse(value) orelse return fail(p, "there is no color {s}", .{value});
            return;
        } else if (std.mem.eql(u8, key, "density")) {
            if (0 < t.images.items.len) return fail(p, "density has to come before the pictures", .{});
            t.density = try number(value, 0.25, 16, p);
            return;
        } else if (std.mem.eql(u8, key, "fade_inactive")) {
            t.fades_inactive = if (std.mem.eql(u8, value, "yes")) true else if (std.mem.eql(u8, value, "no")) false else return fail(p, "neither yes nor no: {s}", .{value});
            return;
        },
        .popup => if (std.mem.eql(u8, key, "box")) {
            t.popup_box = try t.findBox(value, source, p);
            return;
        },
        .style => |i| inline for (Style.fields) |name| if (std.mem.eql(u8, key, name)) {
            const T = Style.Value(@field(Style.Field, name));
            // Not before the box is there, as that can fail.
            const v: T = switch (T) {
                *const Symbol => try t.findBox(value, source, p),
                Color => try findColor(value, p),
                Font, LabelType => std.meta.stringToEnum(T, value) orelse return fail(p, "there is no {s} {s}", .{ if (T == Font) "font" else "label type", value }),
                f32 => if (comptime std.mem.eql(u8, name, "leading")) try number(value, -20, 100, p) else try number(value, 1, 200, p),
                else => comptime unreachable,
            };
            @field(t.changes.items[i].new, name) = v;
            return;
        },
    }
    return fail(p, "there is no {s} here", .{key});
}

fn number(value: []const u8, least: f32, most: f32, p: *Problem) error{InvalidTheme}!f32 {
    const v = std.fmt.parseFloat(f32, value) catch return fail(p, "not a number: {s}", .{value});
    if (!(least <= v and v <= most)) return fail(p, "{s} is not from {d} to {d}", .{ value, least, most });
    return v;
}

fn findColor(value: []const u8, p: *Problem) error{InvalidTheme}!Color {
    if (std.mem.eql(u8, value, "none")) return .none;
    // These change with the background.
    if (std.mem.startsWith(u8, value, "gray")) if (std.meta.stringToEnum(Color, value)) |c| return c;
    return Color.parse(value) orelse fail(p, "there is no color {s}", .{value});
}

const states = .{ "pushed", "highlight", "inactive", "focus" };

fn findBox(t: *Theme, value: []const u8, source: Source, p: *Problem) Error!*const Symbol {
    if (!std.ascii.endsWithIgnoreCase(value, ".png")) {
        inline for (built_in) |name| if (std.mem.eql(u8, value, name)) return &@field(boxes, name).symbol;
        return fail(p, "neither a box nor a .png file: {s}", .{value});
    }
    // A theme may come from anywhere, but only has what is in its own directory.
    if (value[0] == '.' or std.mem.indexOfAny(u8, value, "/\\:\x00") != null) return fail(p, "the picture has to be next to theme.txt: {s}", .{value});
    if (t.found.get(value)) |known| return known;
    const gpa = t.arena.allocator();
    var images: NinePatchBox.Images = .{ .normal = try t.readImage(value, source, p) orelse return fail(p, "there is no file {s}", .{value}) };
    inline for (states) |state| {
        const stem = value[0 .. value.len - 4];
        const name = try std.mem.concat(gpa, u8, &.{ stem, "-", state, value[value.len - 4 ..] });
        @field(images, state) = try t.readImage(name, source, p);
    }
    const box = try gpa.create(NinePatchBox);
    box.* = .init(images);
    try t.found.put(gpa, try gpa.dupe(u8, value), &box.symbol);
    return &box.symbol;
}

fn readImage(t: *Theme, name: []const u8, source: Source, p: *Problem) Error!?*NinePatch {
    const bytes = source.read(app.gpa, name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unreadable => return fail(p, "cannot read {s}", .{name}),
    } orelse return null;
    defer app.gpa.free(bytes);
    const gpa = t.arena.allocator();
    try t.images.ensureUnusedCapacity(gpa, 1);
    const image = try gpa.create(NinePatch);
    image.* = NinePatch.initPng(app.gpa, bytes) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidNinePatch => return fail(p, "{s} has no border that tells its parts", .{name}),
        else => return fail(p, "{s} is not a PNG file that can be read", .{name}),
    };
    if (t.density != 1) image.setDensity(t.density);
    t.images.appendAssumeCapacity(image);
    return image;
}

const built_in = .{
    "none",           "flat",       "down",     "up",           "thin_down",  "thin_up", "engraved", "embossed", "border",         "border_frame", "highlight_up",
    "highlight_down", "round_down", "round_up", "plastic_down", "plastic_up", "oval",    "shadow",   "rounded",  "rounded_shadow", "rounded_flat", "diamond_down",
    "diamond_up",
};

// The styles

const Named = struct { name: []const u8, style: *Style };

/// Has a style called "default", which is for all, and those that belong to a kind of widget, such as
/// "Button" for Button.default_style and "Button.check" for Button.check_style.
pub const styles: []const Named = list: {
    var out: []const Named = &.{.{ .name = "default", .style = &Style.default }};
    for (kinds) |k| {
        for (styleNames(k[1])) |decl| {
            const what = decl[0 .. decl.len - "_style".len];
            out = out ++ .{Named{ .name = if (std.mem.eql(u8, what, "default")) k[0] else k[0] ++ "." ++ what, .style = &@field(k[1], decl) }};
        }
    }
    break :list out;
};

const Kind = struct { []const u8, type };
const kinds = [_]Kind{
    .{ "AnsiWidget", @import("AnsiWidget.zig") },   .{ "BarGroup", @import("BarGroup.zig") },
    .{ "Browser", @import("Browser.zig") },         .{ "Button", @import("Button.zig") },
    .{ "Clock", @import("Clock.zig") },             .{ "ColorChooser", @import("ColorChooser.zig") },
    .{ "ColorMap", @import("ColorMap.zig") },       .{ "ComboBox", @import("ComboBox.zig") },
    .{ "Dial", @import("Dial.zig") },               .{ "dialog", @import("dialog.zig") },
    .{ "FileInput", @import("FileInput.zig") },     .{ "FilePreview", @import("FilePreview.zig") },
    .{ "GpuView", @import("GpuView.zig") },         .{ "Group", @import("Group.zig") },
    .{ "HelpView", @import("HelpView.zig") },       .{ "Input", @import("Input.zig") },
    .{ "Item", @import("items.zig") },              .{ "Label", @import("Label.zig") },
    .{ "Menu", @import("Menu.zig") },               .{ "PathBar", @import("PathBar.zig") },
    .{ "Picture", @import("Picture.zig") },         .{ "ProgressBar", @import("ProgressBar.zig") },
    .{ "Scrollbar", @import("Scrollbar.zig") },     .{ "Slider", @import("Slider.zig") },
    .{ "StatusBar", @import("StatusBar.zig") },     .{ "TabGroup", @import("TabGroup.zig") },
    .{ "Table", @import("Table.zig") },             .{ "TextDisplay", @import("TextDisplay.zig") },
    .{ "ThumbWheel", @import("ThumbWheel.zig") },   .{ "Tooltip", @import("Tooltip.zig") },
    .{ "ValueInput", @import("ValueInput.zig") },   .{ "ValueOutput", @import("ValueOutput.zig") },
    .{ "ValueSlider", @import("ValueSlider.zig") }, .{ "Window", @import("Window.zig") },
};

/// The declarations of a type that are styles.
fn styleNames(comptime T: type) []const []const u8 {
    @setEvalBranchQuota(100_000);
    var out: []const []const u8 = &.{};
    for (@typeInfo(T).@"struct".decl_names) |name| {
        if (std.mem.endsWith(u8, name, "_style") and @TypeOf(@field(T, name)) == Style) out = out ++ .{name};
    }
    return out;
}

test "every style can be changed by a theme" {
    const root = @import("root.zig");
    comptime var count: usize = 1;
    comptime {
        @setEvalBranchQuota(1_000_000);
        for (@typeInfo(root).@"struct".decl_names) |name| {
            if (std.mem.eql(u8, name, "Theme") or std.mem.eql(u8, name, "Style")) continue;
            const T = @field(root, name);
            if (@TypeOf(T) != type or @typeInfo(T) != .@"struct") continue;
            count += styleNames(T).len;
        }
        // That of the items in menus is not in there.
        count += 1;
    }
    try std.testing.expectEqual(count, styles.len);
    for (styles, 0..) |s, i| for (styles[0..i]) |other| try std.testing.expect(!std.mem.eql(u8, s.name, other.name) and s.style != other.style);
}
