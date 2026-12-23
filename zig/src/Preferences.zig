// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! What a program remembers from one time to the next: names with values, in groups that
//! can have more groups in them. The files are those of FLTK 2, so the settings of
//! programs that move from it stay.
//!
//!     var prefs: Preferences = try .openUser(gpa, io, "example.org", "painter");
//!     defer prefs.deinit();
//!     const brush = try prefs.root.group("tools/brush");
//!     const size = brush.get(i32, "size") orelse 5;
//!     try brush.set("size", size + 1);
//!     try prefs.save();

const std = @import("std");
const builtin = @import("builtin");
const files = @import("files.zig");
const Preferences = @This();

gpa: std.mem.Allocator,
io: std.Io,
path: []u8,
vendor: []u8,
application: []u8,
/// Stays in its place, like all groups until they are removed.
root: *Group,

pub const NameError = error{ OutOfMemory, InvalidName };

pub const Group = struct {
    gpa: std.mem.Allocator,
    parent: ?*Group,
    name: []const u8,
    /// To be read. In the order in which they were made.
    groups: std.ArrayList(*Group) = .empty,
    entries: std.ArrayList(Entry) = .empty,
    /// Only used in the root.
    changed: bool = false,

    pub const Entry = struct {
        name: []const u8,
        /// Null for comments, which have their text in "name".
        value: ?[]const u8,
    };

    fn create(gpa: std.mem.Allocator, parent: ?*Group, name: []const u8) error{OutOfMemory}!*Group {
        const g = try gpa.create(Group);
        errdefer gpa.destroy(g);
        g.* = .{ .gpa = gpa, .parent = parent, .name = try gpa.dupe(u8, name) };
        return g;
    }

    fn destroy(g: *Group) void {
        for (g.groups.items) |i| i.destroy();
        g.groups.deinit(g.gpa);
        for (g.entries.items) |e| g.free(e);
        g.entries.deinit(g.gpa);
        g.gpa.free(g.name);
        g.gpa.destroy(g);
    }

    fn free(g: *Group, e: Entry) void {
        g.gpa.free(e.name);
        if (e.value) |v| g.gpa.free(v);
    }

    fn touch(g: *Group) void {
        var top = g;
        while (top.parent) |p| top = p;
        top.changed = true;
    }

    /// The group with this name, as in "tools/brush". Makes those that are missing. All
    /// the names together have room for 125 bytes.
    pub fn group(g: *Group, path: []const u8) NameError!*Group {
        var at = g;
        var parts = std.mem.splitScalar(u8, path, '/');
        while (parts.next()) |name| if (!isGroupName(name)) return error.InvalidName;
        // FLTK 2 has no room for longer ones, and does not check.
        var length = path.len + 2;
        var up: ?*const Group = g;
        while (up) |u| : (up = u.parent) length += if (u.parent != null) u.name.len + 1 else 0;
        if (length > 127) return error.InvalidName;
        parts.reset();
        while (parts.next()) |name| at = at.inner(name) orelse new: {
            const made: *Group = try .create(g.gpa, at, name);
            errdefer made.destroy();
            try at.groups.append(g.gpa, made);
            g.touch();
            break :new made;
        };
        return at;
    }

    /// Null if there is none.
    pub fn findGroup(g: *Group, path: []const u8) ?*Group {
        var at = g;
        var parts = std.mem.splitScalar(u8, path, '/');
        while (parts.next()) |name| at = at.inner(name) orelse return null;
        return at;
    }

    fn inner(g: *const Group, name: []const u8) ?*Group {
        return for (g.groups.items) |i| {
            if (std.mem.eql(u8, i.name, name)) break i;
        } else null;
    }

    /// With all that is in it. True if it was there.
    pub fn removeGroup(g: *Group, path: []const u8) bool {
        const gone = g.findGroup(path) orelse return false;
        const from = gone.parent orelse return false;
        _ = from.groups.orderedRemove(std.mem.indexOfScalar(*Group, from.groups.items, gone).?);
        gone.destroy();
        g.touch();
        return true;
    }

    fn find(g: *const Group, name: []const u8) ?usize {
        return for (g.entries.items, 0..) |e, i| {
            if (e.value != null and std.mem.eql(u8, e.name, name)) break i;
        } else null;
    }

    /// Valid until the entry changes.
    pub fn text(g: *const Group, name: []const u8) ?[]const u8 {
        return g.entries.items[g.find(name) orelse return null].value;
    }

    /// For numbers, bool and enums. Null if there is no such entry, or if it is something
    /// else, as people edit these files.
    pub fn get(g: *const Group, comptime T: type, name: []const u8) ?T {
        const v = std.mem.trim(u8, g.text(name) orelse return null, " \t");
        return switch (@typeInfo(T)) {
            .int => std.fmt.parseInt(T, v, 10) catch null,
            .float => std.fmt.parseFloat(T, v) catch null,
            // FLTK 2 has no bool, so its programs write numbers.
            .bool => if (std.mem.eql(u8, v, "1")) true else if (std.mem.eql(u8, v, "0")) false else null,
            .@"enum" => std.meta.stringToEnum(T, v),
            else => @compileError("use text() or data()"),
        };
    }

    /// For the same types as get().
    pub fn set(g: *Group, name: []const u8, value: anytype) NameError!void {
        var buffer: [400]u8 = undefined;
        const v = switch (@typeInfo(@TypeOf(value))) {
            .int, .comptime_int => std.fmt.bufPrint(&buffer, "{d}", .{value}),
            // As short as possible, but it gives the same number again.
            .float, .comptime_float => std.fmt.bufPrint(&buffer, "{d}", .{@as(f64, value)}),
            .bool => std.fmt.bufPrint(&buffer, "{d}", .{@intFromBool(value)}),
            .@"enum" => std.fmt.bufPrint(&buffer, "{s}", .{@tagName(value)}),
            else => @compileError("use setText() or setData()"),
        } catch unreachable;
        return g.setText(name, v);
    }

    /// Any text, also with several lines.
    pub fn setText(g: *Group, name: []const u8, value: []const u8) NameError!void {
        if (!isEntryName(name)) return error.InvalidName;
        if (g.text(name)) |old| if (std.mem.eql(u8, old, value)) return;
        try g.put(name, value);
        g.touch();
    }

    /// Without checks.
    fn put(g: *Group, name: []const u8, value: ?[]const u8) error{OutOfMemory}!void {
        const copy = if (value) |v| try g.gpa.dupe(u8, v) else null;
        errdefer if (copy) |c| g.gpa.free(c);
        if (value != null) if (g.find(name)) |i| {
            const e = &g.entries.items[i];
            g.gpa.free(e.value.?);
            e.value = copy;
            return;
        };
        const own_name = try g.gpa.dupe(u8, name);
        errdefer g.gpa.free(own_name);
        try g.entries.append(g.gpa, .{ .name = own_name, .value = copy });
    }

    /// Bytes that are no text. Free the result.
    pub fn data(g: *const Group, gpa: std.mem.Allocator, name: []const u8) error{OutOfMemory}!?[]u8 {
        const hex = g.text(name) orelse return null;
        if (hex.len % 2 != 0) return null;
        const bytes = try gpa.alloc(u8, hex.len / 2);
        if (std.fmt.hexToBytes(bytes, hex)) |_| return bytes else |_| {
            gpa.free(bytes);
            return null;
        }
    }

    pub fn setData(g: *Group, name: []const u8, bytes: []const u8) NameError!void {
        const hex = try g.gpa.alloc(u8, 2 * bytes.len);
        defer g.gpa.free(hex);
        const digits = "0123456789abcdef";
        for (bytes, 0..) |b, i| hex[2 * i ..][0..2].* = .{ digits[b >> 4], digits[b & 15] };
        return g.setText(name, hex);
    }

    /// True if it was there.
    pub fn remove(g: *Group, name: []const u8) bool {
        g.free(g.entries.orderedRemove(g.find(name) orelse return false));
        g.touch();
        return true;
    }

    fn writePath(g: *const Group, w: *std.Io.Writer) std.Io.Writer.Error!void {
        const p = g.parent orelse return w.writeByte('.');
        try p.writePath(w);
        try w.print("/{s}", .{g.name});
    }

    fn write(g: *const Group, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.writeAll("\n[");
        try g.writePath(w);
        try w.writeAll("]\n\n");
        for (g.entries.items) |e| {
            try w.writeAll(e.name);
            if (e.value) |v| {
                try w.writeByte(':');
                try writeValue(w, v);
            }
            try w.writeByte('\n');
        }
        for (g.groups.items) |i| try i.write(w);
    }
};

fn isGroupName(name: []const u8) bool {
    return name.len > 0 and !std.mem.eql(u8, name, ".") and isLine(name) and std.mem.indexOfAny(u8, name, "/]") == null;
}

/// It begins a line, and ends at the colon.
fn isEntryName(name: []const u8) bool {
    return name.len > 0 and isLine(name) and std.mem.indexOfScalar(u8, name, ':') == null and
        std.mem.indexOfScalar(u8, "[+;#", name[0]) == null;
}

fn isLine(name: []const u8) bool {
    // FLTK 2 has no room for longer ones.
    if (name.len > 100) return false;
    return for (name) |c| {
        if (c < ' ' or c == 127) break false;
    } else true;
}

/// In pieces, as FLTK 2 cannot read long lines.
fn writeValue(w: *std.Io.Writer, value: []const u8) std.Io.Writer.Error!void {
    var room: usize = 60;
    for (value) |c| {
        var buffer: [4]u8 = undefined;
        const part: []const u8 = switch (c) {
            '\\' => "\\\\",
            '\n' => "\\n",
            '\r' => "\\r",
            0...9, 11, 12, 14...31, 127 => std.fmt.bufPrint(&buffer, "\\{o:0>3}", .{c}) catch unreachable,
            else => &.{c},
        };
        // Characters stay in one piece, for editors.
        if (room < part.len and c & 0xc0 != 0x80) {
            try w.writeAll("\n+");
            room = 80;
        }
        try w.writeAll(part);
        room -|= part.len;
    }
}

/// In place, as it only gets shorter.
fn decode(value: []u8) []u8 {
    var n: usize = 0;
    var i: usize = 0;
    while (i < value.len) : (n += 1) {
        var c = value[i];
        i += 1;
        if (c == '\\' and i < value.len) {
            c = value[i];
            i += 1;
            switch (c) {
                'n' => c = '\n',
                'r' => c = '\r',
                '0'...'7' => {
                    var code: u32 = c - '0';
                    var digits: usize = 1;
                    while (digits < 3 and i < value.len and value[i] >= '0' and value[i] <= '7') : (digits += 1) {
                        code = code * 8 + (value[i] - '0');
                        i += 1;
                    }
                    c = @truncate(code);
                },
                else => {},
            }
        }
        value[n] = c;
    }
    return value[0..n];
}

pub const OpenError = NameError || std.Io.Dir.ReadFileAllocError || error{NoDirectory};

/// Those of the user: ~/.fltk/vendor/application.prefs, or in the usual place on Windows
/// and macOS. The vendor is something like "example.org". A file that is missing is the
/// same as an empty one.
pub fn openUser(gpa: std.mem.Allocator, io: std.Io, vendor: []const u8, application: []const u8) OpenError!Preferences {
    const base, const inside = switch (builtin.os.tag) {
        .windows => .{ environment("APPDATA") orelse return error.NoDirectory, "" },
        .macos => .{ files.home() orelse return error.NoDirectory, "Library/Preferences" },
        else => .{ files.home() orelse return error.NoDirectory, ".fltk" },
    };
    return openIn(gpa, io, &.{ base, inside }, vendor, application);
}

/// Those for all users of the computer. Often only an administrator may save them.
pub fn openSystem(gpa: std.mem.Allocator, io: std.Io, vendor: []const u8, application: []const u8) OpenError!Preferences {
    const base = switch (builtin.os.tag) {
        .windows => environment("PROGRAMDATA") orelse return error.NoDirectory,
        .macos => "/Library/Preferences",
        else => "/etc/fltk",
    };
    return openIn(gpa, io, &.{base}, vendor, application);
}

fn environment(name: [:0]const u8) ?[]const u8 {
    if (!builtin.link_libc) return null;
    const path = std.mem.span(std.c.getenv(name) orelse return null);
    return if (std.fs.path.isAbsolute(path)) path else null;
}

fn openIn(gpa: std.mem.Allocator, io: std.Io, bases: []const []const u8, vendor: []const u8, application: []const u8) OpenError!Preferences {
    for ([_][]const u8{ vendor, application }) |name| {
        if (!isGroupName(name) or std.mem.eql(u8, name, "..") or std.mem.indexOfScalar(u8, name, '\\') != null) return error.InvalidName;
    }
    const base = try std.fs.path.join(gpa, bases);
    defer gpa.free(base);
    const name = try std.mem.concat(gpa, u8, &.{ application, ".prefs" });
    defer gpa.free(name);
    const path = try std.fs.path.join(gpa, &.{ base, vendor, name });
    defer gpa.free(path);
    return openFile(gpa, io, path, vendor, application);
}

/// Any other file. The names are only written into it.
pub fn openFile(gpa: std.mem.Allocator, io: std.Io, path: []const u8, vendor: []const u8, application: []const u8) OpenError!Preferences {
    if (!isLine(vendor) or !isLine(application)) return error.InvalidName;
    const root: *Group = try .create(gpa, null, "");
    errdefer root.destroy();
    const own_path = try gpa.dupe(u8, path);
    errdefer gpa.free(own_path);
    const own_vendor = try gpa.dupe(u8, vendor);
    errdefer gpa.free(own_vendor);
    const own_application = try gpa.dupe(u8, application);
    errdefer gpa.free(own_application);
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(64 << 20)) catch |err| switch (err) {
        error.FileNotFound => try gpa.alloc(u8, 0),
        else => |e| return e,
    };
    defer gpa.free(bytes);
    try parse(root, bytes);
    root.changed = false;
    return .{ .gpa = gpa, .io = io, .path = own_path, .vendor = own_vendor, .application = own_application, .root = root };
}

/// Does not save.
pub fn deinit(p: *Preferences) void {
    p.root.destroy();
    p.gpa.free(p.path);
    p.gpa.free(p.vendor);
    p.gpa.free(p.application);
    p.* = undefined;
}

/// What makes no sense is left out.
fn parse(root: *Group, bytes: []const u8) error{OutOfMemory}!void {
    const gpa = root.gpa;
    var g: ?*Group = root;
    var name: ?[]const u8 = null;
    var value: std.ArrayList(u8) = .empty;
    defer value.deinit(gpa);
    var lines = std.mem.tokenizeAny(u8, bytes, "\r\n");
    var number: usize = 0;
    while (lines.next()) |line| : (number += 1) {
        // save() writes these again.
        if (number < 3 and line[0] == ';') continue;
        if (line[0] == '+') {
            try value.appendSlice(gpa, line[1..]);
            continue;
        }
        if (name) |n| if (g) |to| try to.put(n, decode(value.items));
        name = null;
        value.clearRetainingCapacity();
        if (line[0] == '[') {
            const path = line[1 .. std.mem.indexOfScalar(u8, line, ']') orelse line.len];
            if (std.mem.eql(u8, path, ".")) {
                g = root;
            } else if (std.mem.startsWith(u8, path, "./")) {
                g = root.group(path[2..]) catch |err| switch (err) {
                    error.InvalidName => null,
                    error.OutOfMemory => |e| return e,
                };
            } else g = null;
        } else if (line[0] == ';' or line[0] == '#') {
            if (g) |to| try to.put(line, null);
        } else {
            const colon = std.mem.indexOfScalar(u8, line, ':');
            const found = line[0 .. colon orelse line.len];
            if (!isEntryName(found)) continue;
            name = found;
            if (colon) |c| try value.appendSlice(gpa, line[c + 1 ..]);
        }
    }
    if (name) |n| if (g) |to| try to.put(n, decode(value.items));
}

/// AccessDenied: not allowed to write there. SaveFailed: anything else.
pub const SaveError = error{ OutOfMemory, AccessDenied, SaveFailed };

fn saveError(err: anyerror) SaveError {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.AccessDenied, error.PermissionDenied, error.ReadOnlyFileSystem => error.AccessDenied,
        else => error.SaveFailed,
    };
}

/// Writes the file if something changed. If that fails the old file is still there.
pub fn save(p: *Preferences) SaveError!void {
    if (!p.root.changed) return;
    var out: std.Io.Writer.Allocating = .init(p.gpa);
    defer out.deinit();
    const w = &out.writer;
    w.print("; FLTK preferences file format 1.0\n; vendor: {s}\n; application: {s}\n", .{ p.vendor, p.application }) catch return error.OutOfMemory;
    p.root.write(w) catch return error.OutOfMemory;
    p.replace(out.written()) catch |err| return saveError(err);
    p.root.changed = false;
}

fn replace(p: *Preferences, bytes: []const u8) !void {
    const cwd = std.Io.Dir.cwd();
    // Some keep such files elsewhere, with a link to them.
    const real: ?[:0]u8 = cwd.realPathFileAlloc(p.io, p.path, p.gpa) catch null;
    defer if (real) |r| p.gpa.free(r);
    // Who may read it stays the same.
    const old: ?std.Io.File.Stat = cwd.statFile(p.io, real orelse p.path, .{}) catch null;
    var file = try cwd.createFileAtomic(p.io, real orelse p.path, .{
        .make_path = true,
        .replace = true,
        .permissions = if (old) |o| o.permissions else .default_file,
    });
    defer file.deinit(p.io);
    try file.file.writeStreamingAll(p.io, bytes);
    try file.replace(p.io);
}

/// A directory for more files of the program, next to the one of the preferences and with the
/// same name. Makes it. Free the result.
pub fn dataDirectory(p: *const Preferences, gpa: std.mem.Allocator) SaveError![]u8 {
    const end = std.fs.path.extension(p.path).len;
    // Or else it would be the file itself.
    const path = if (end > 0) try gpa.dupe(u8, p.path[0 .. p.path.len - end]) else try std.mem.concat(gpa, u8, &.{ p.path, ".d" });
    errdefer gpa.free(path);
    std.Io.Dir.cwd().createDirPath(p.io, path) catch |err| return saveError(err);
    return path;
}
