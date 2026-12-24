// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A picture that is known by its name, so that a file is only read once however many widgets show it:
//!
//!     const logo: *fltk.SharedImage = try .get("logo.png");
//!     button.widget.image = &logo.symbol.symbol;
//!     ...
//!     logo.release(); // After the button is gone.
//!
//! Some that nobody uses are kept, as they may be needed again. A GIF with several frames moves.
//! fltk.deinit() frees all of them, also those that were not released.

const std = @import("std");
const app = @import("app.zig");
const ImageSymbol = @import("ImageSymbol.zig");
const SharedImage = @This();

/// Where files are whose names do not begin at the root. Null is for the current directory of the program. This is
/// not copied.
pub var directory: ?[]const u8 = null;
/// How many bytes those that nobody uses may need together. The ones that were used last are kept.
pub var most_unused: usize = 32 << 20;

/// Larger files are refused.
const largest_file = 256 << 20;

/// Use &symbol.symbol for Widget.image or as a box. It stays at its place. "density" may be changed.
symbol: ImageSymbol,
/// The whole path if it is a file.
name: []const u8,
is_file: bool,
/// How often it has to be released.
users: u32 = 0,
last_use: u64 = 0,

var all: std.StringHashMapUnmanaged(*SharedImage) = .empty;
var uses: u64 = 0;

/// The one that getBytes() has made under this name, or else that file. PNG, GIF or JPEG. A file that cannot be
/// read is tried again the next time.
pub fn get(name: []const u8) !*SharedImage {
    if (all.get(name)) |s| if (!s.is_file) return s.use();
    const path = try pathOf(name);
    defer app.gpa.free(path);
    if (all.get(path)) |s| return s.use();
    const symbol = try readFile(path);
    return add(path, symbol, true);
}

/// For a picture that is in the program, as with @embedFile. The bytes are only looked at if there is none with
/// this name yet, and are not needed after that.
pub fn getBytes(name: []const u8, bytes: []const u8) !*SharedImage {
    if (all.get(name)) |s| return s.use();
    return add(name, try .initMoving(bytes), false);
}

fn pathOf(name: []const u8) error{OutOfMemory}![]u8 {
    return std.fs.path.resolve(app.gpa, if (directory) |d| &.{ d, name } else &.{name});
}

fn readFile(path: []const u8) !ImageSymbol {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(app.io, path, app.gpa, .limited(largest_file));
    defer app.gpa.free(bytes);
    return .initMoving(bytes);
}

fn add(name: []const u8, symbol: ImageSymbol, is_file: bool) error{OutOfMemory}!*SharedImage {
    var own = symbol;
    errdefer own.deinit(app.gpa);
    const copy = try app.gpa.dupe(u8, name);
    errdefer app.gpa.free(copy);
    const s = try app.gpa.create(SharedImage);
    errdefer app.gpa.destroy(s);
    s.* = .{ .symbol = own, .name = copy, .is_file = is_file };
    try all.put(app.gpa, copy, s);
    return s.use();
}

/// One more user, who has to release it, too.
pub fn use(s: *SharedImage) *SharedImage {
    s.users += 1;
    uses += 1;
    s.last_use = uses;
    return s;
}

/// Call this once for each get(), getBytes() and use(), when no widget of that user shows it anymore. It may be gone
/// after this.
pub fn release(s: *SharedImage) void {
    std.debug.assert(0 < s.users);
    s.users -= 1;
    uses += 1;
    s.last_use = uses;
    if (s.users == 0) freeUnused(most_unused);
}

/// Reads the file again, for all who show it. If that fails the old picture stays. Does nothing for one from
/// getBytes().
pub fn reload(s: *SharedImage) !void {
    if (!s.is_file) return;
    var new = try readFile(s.name);
    new.density = s.symbol.density;
    new.moving.?.repeats = s.symbol.moving.?.repeats;
    const old = s.symbol.image;
    const same_size = old.width == new.image.width and old.height == new.image.height;
    s.symbol.deinit(app.gpa);
    s.symbol = new;
    // It is not known who shows it.
    if (!same_size) return app.restyle();
    for (app.windows.items) |w| w.widget().redraw();
}

/// Frees those that nobody uses and that were not used for the longest time, until they need no more bytes than this.
pub fn freeUnused(most: usize) void {
    var sum: usize = 0;
    var it = all.valueIterator();
    while (it.next()) |s| if (s.*.users == 0) {
        sum += s.*.size();
    };
    while (most < sum) {
        var oldest: ?*SharedImage = null;
        it = all.valueIterator();
        while (it.next()) |s| if (s.*.users == 0 and (oldest == null or s.*.last_use < oldest.?.last_use)) {
            oldest = s.*;
        };
        const s = oldest orelse return;
        sum -= s.size();
        _ = all.remove(s.name);
        s.free();
    }
}

fn size(s: *const SharedImage) usize {
    const file = switch (s.symbol.moving.?.content) {
        .moving => |m| m.bytes.len + m.frames.saved.len,
        else => 0,
    };
    // At least something, so that 0 frees all.
    return s.symbol.image.rgba.len + file + @sizeOf(SharedImage) + s.name.len;
}

fn free(s: *SharedImage) void {
    s.symbol.deinit(app.gpa);
    app.gpa.free(s.name);
    app.gpa.destroy(s);
}

/// For app.deinit().
pub fn deinit() void {
    var it = all.valueIterator();
    while (it.next()) |s| s.*.free();
    all.deinit(app.gpa);
    all = .empty;
    directory = null;
    most_unused = 32 << 20;
}
