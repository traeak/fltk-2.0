// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Goes through the rows of a list or tree to find those that can be seen,
//! without looking at all of them. Browser and Table draw with this.
//!
//! The functions take anything that knows the rows:
//!
//!     /// How many rows are inside of this one, or null if it cannot have any.
//!     /// The empty path is for the outermost rows.
//!     fn children(self, path: []const u32) ?usize
//!     fn row(self, path: []const u32) Error!walk.Row
//!     /// Only if there are just outermost rows, all of the same height. Then any
//!     /// row is found at once.
//!     fn uniform(self) ?i32

const std = @import("std");

/// Rows that are deeper than this are not shown.
pub const max_depth = 32;

pub const Row = struct {
    /// Hidden with all that is inside if this is 0.
    height: i32,
    open: bool = false,
};

/// A row, and how far from the top it is.
pub const Mark = struct {
    indexes: [max_depth]u32 = @splat(0),
    level: u8 = 0,
    y: i32 = 0,

    pub fn init(row_path: []const u32) Mark {
        var m: Mark = .{ .level = @intCast(row_path.len - 1) };
        @memcpy(m.indexes[0..row_path.len], row_path);
        return m;
    }

    /// The index of each parent and then of the row itself.
    pub fn path(m: *const Mark) []const u32 {
        return m.indexes[0 .. m.level + 1];
    }

    /// Parents are before what is in them.
    pub fn order(a: *const Mark, b: *const Mark) std.math.Order {
        return std.mem.order(u32, a.path(), b.path());
    }
    pub fn eql(a: *const Mark, b: *const Mark) bool {
        return std.mem.eql(u32, a.path(), b.path());
    }
    /// True for the row itself, too.
    pub fn contains(a: *const Mark, b: *const Mark) bool {
        return std.mem.startsWith(u32, b.path(), a.path());
    }

    fn index(m: *Mark) *u32 {
        return &m.indexes[m.level];
    }
};

fn count(rows: anytype, path: []const u32) usize {
    return rows.children(path) orelse 0;
}

pub fn first(rows: anytype) !?Mark {
    return settle(rows, .{});
}

/// Goes on to a row that exists and is not hidden.
fn settle(rows: anytype, from: Mark) !?Mark {
    var m = from;
    while (true) {
        if (m.index().* >= count(rows, m.indexes[0..m.level])) {
            if (m.level == 0) return null;
            m.level -= 1;
        } else if ((try rows.row(m.path())).height > 0) {
            return m;
        }
        m.index().* += 1;
    }
}

pub fn next(rows: anytype, from: Mark) !?Mark {
    var m = from;
    const row = try rows.row(m.path());
    m.y += row.height;
    if (row.height > 0 and row.open and m.level + 1 < max_depth and count(rows, m.path()) > 0) {
        m.level += 1;
        m.index().* = 0;
    } else {
        m.index().* += 1;
    }
    return settle(rows, m);
}

pub fn previous(rows: anytype, from: Mark) !?Mark {
    var m = from;
    while (true) {
        var row: Row = undefined;
        if (m.index().* == 0) {
            if (m.level == 0) return null;
            m.level -= 1;
            row = try rows.row(m.path());
        } else {
            m.index().* -= 1;
            row = try rows.row(m.path());
            // To the last one that is inside.
            while (row.height > 0 and row.open and m.level + 1 < max_depth) {
                const n = count(rows, m.path());
                if (n == 0) break;
                m.level += 1;
                m.index().* = @intCast(n - 1);
                row = try rows.row(m.path());
            }
            if (row.height <= 0) continue;
        }
        m.y -= row.height;
        return m;
    }
}

/// The row at this distance from the top, or null if that is below the last
/// one. Begins at a mark that is probably near.
pub fn seek(rows: anytype, near: ?Mark, y: i32) !?Mark {
    if (rows.uniform()) |height| {
        const i: u32 = @intCast(@divTrunc(@max(0, y), height));
        return if (i < count(rows, &.{})) uniformMark(i, height) else null;
    }
    var m = near orelse try first(rows) orelse return null;
    if (y < @divTrunc(m.y, 2)) m = try first(rows) orelse return null;
    while (m.y > y) m = try previous(rows, m) orelse break;
    while (m.y + (try rows.row(m.path())).height <= y) m = try next(rows, m) orelse return null;
    return m;
}

/// Fills in the distance from the top. Null if the row is not shown.
pub fn locate(rows: anytype, wanted: Mark) !?Mark {
    if (rows.uniform()) |height| {
        const i = wanted.indexes[0];
        return if (wanted.level == 0 and i < count(rows, &.{})) uniformMark(i, height) else null;
    }
    var it = try first(rows);
    while (it) |m| : (it = try next(rows, m)) switch (m.order(&wanted)) {
        .lt => {},
        .eq => return m,
        .gt => return null,
    };
    return null;
}

fn uniformMark(i: u32, height: i32) Mark {
    var m: Mark = .{ .y = @as(i32, @intCast(i)) * height };
    m.indexes[0] = i;
    return m;
}

const testing = std.testing;

/// Even rows of the outermost ones have three inside, of which the middle one
/// is hidden and the last one has two. Row 3 is hidden.
const Sample = struct {
    looked_at: *usize,

    pub fn uniform(_: Sample) ?i32 {
        return null;
    }

    pub fn children(_: Sample, path: []const u32) ?usize {
        return switch (path.len) {
            0 => 1000,
            1 => if (path[0] % 2 == 0) 3 else null,
            2 => if (path[1] == 2) 2 else null,
            else => null,
        };
    }
    pub fn row(s: Sample, path: []const u32) error{}!Row {
        s.looked_at.* += 1;
        if (path.len == 1 and path[0] == 3 or path.len == 2 and path[1] == 1) return .{ .height = 0, .open = true };
        return .{ .height = 10 + @as(i32, @intCast(path.len)), .open = path[0] != 4 };
    }
};

test "forward and backward go through the same rows" {
    var looked_at: usize = 0;
    const rows: Sample = .{ .looked_at = &looked_at };
    var marks: std.ArrayList(Mark) = .empty;
    defer marks.deinit(testing.allocator);
    var it = try first(rows);
    while (it) |m| : (it = try next(rows, m)) try marks.append(testing.allocator, m);
    const all = marks.items;
    try testing.expectEqualSlices(u32, &.{ 0, 2, 1 }, all[4].path());
    try testing.expectEqualSlices(u32, &.{1}, all[5].path());
    try testing.expectEqualSlices(u32, &.{2}, all[6].path());
    try testing.expectEqualSlices(u32, &.{4}, all[11].path()); // Not 3, and 4 is closed.
    try testing.expectEqualSlices(u32, &.{5}, all[12].path());
    try testing.expectEqual(11 + 12 + 12 + 13 + 13, all[5].y);
    try testing.expectEqual(null, try previous(rows, all[0]));
    for (all[1..], all[0 .. all.len - 1]) |m, before| {
        const back = (try previous(rows, m)).?;
        try testing.expect(back.eql(&before) and back.y == before.y);
        try testing.expectEqual(.lt, before.order(&m));
        try testing.expect((try seek(rows, m, before.y)).?.eql(&before));
    }
    const last = all[all.len - 1];
    try testing.expectEqual(null, try seek(rows, last, last.y + 100));
    try testing.expect((try seek(rows, last, 0)).?.eql(&all[0]));
    try testing.expectEqual(all[40].y, (try locate(rows, .init(all[40].path()))).?.y);
    try testing.expectEqual(null, try locate(rows, .init(&.{ 4, 0 })));
    // From near by it does not look at the others.
    looked_at = 0;
    _ = try seek(rows, last, last.y - 5);
    try testing.expect(looked_at < 10);
}
