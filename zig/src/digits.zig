// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Changes the digit of a number that the cursor is at, for text fields.
//!
//! This is the user interface of NumericInput in FLTK 2, whose authors wrote:
//!
//!   This user interface design is Copyright (C) 2000-2003 Digital Domain.
//!   Patent Pending!
//!
//!   License is ONLY granted to implement this algorithim as GPL, LGPL, or
//!   FLTK licensed code. Note that by using fltk you may use this in a
//!   closed-source program.
//!
//!   License to use this technology in other cases may be available:
//!   D2 Software / Digital Domain
//!   300 Rose Avenue, Venice, CA 90291, USA
//!   (310)314-2800 FAX(310)314-2888
//!
//! So do not put this file under another license.

const std = @import("std");

const Text = std.ArrayList(u8);
const Error = error{OutOfMemory};

fn isDigit(t: *const Text, i: isize) bool {
    return i >= 0 and i < t.items.len and std.ascii.isDigit(t.items[@intCast(i)]);
}
fn is(t: *const Text, i: isize, c: u8) bool {
    return i >= 0 and i < t.items.len and t.items[@intCast(i)] == c;
}

/// Adds one to the digit at this place, or takes one away, and carries over to
/// the others. At the end of a number this puts a digit behind it first, after a
/// point if it had none and may have one. Returns where the digit is afterwards,
/// or null if there is no number.
pub fn step(gpa: std.mem.Allocator, t: *Text, place: usize, up: bool, may_have_point: bool) Error!?usize {
    var q: isize = @intCast(@min(place, t.items.len));
    if (is(t, q, '.')) q += 1;
    if (!isDigit(t, q)) {
        // Behind the number. Is there a point in it?
        if (!isDigit(t, q - 1) and !(is(t, q - 1, '.') and isDigit(t, q - 2))) return null;
        var i = q - 1;
        while (isDigit(t, i)) i -= 1;
        if (is(t, i, '.')) {
            try t.insert(gpa, @intCast(q), '0');
        } else if (may_have_point) {
            try t.insertSlice(gpa, @intCast(q), ".0");
            q += 1;
        } else q -= 1;
    }
    var first = q;
    while (isDigit(t, first - 1) or is(t, first - 1, '.')) first -= 1;
    const negative = is(t, first - 1, '-');
    if (up != negative) {
        q += try add(gpa, t, first, q);
        return @intCast(q);
    }
    // Going down from zero changes the sign.
    const zero = for (t.items[@intCast(first)..@intCast(q + 1)]) |c| {
        if (c != '0' and c != '.') break false;
    } else true;
    if (zero) {
        if (negative) {
            _ = t.orderedRemove(@intCast(first - 1));
            first -= 1;
            q -= 1;
        } else {
            try t.insert(gpa, @intCast(first), '-');
            first += 1;
            q += 1;
        }
        q += try add(gpa, t, first, q);
        return @intCast(q);
    }
    var p = q;
    while (true) : (p -= 1) {
        const c = &t.items[@intCast(p)];
        if (c.* == '.') continue;
        if (c.* != '0') {
            c.* -= 1;
            break;
        }
        c.* = '9';
    }
    // No zeros in front, except for the digit itself and the one before a point.
    if (p < q) while (first < q and is(t, first, '0') and isDigit(t, first + 1)) {
        _ = t.orderedRemove(@intCast(first));
        q -= 1;
    };
    return @intCast(q);
}

/// Away from zero. Returns by how much the text became longer.
fn add(gpa: std.mem.Allocator, t: *Text, first: isize, q: isize) Error!isize {
    var p = q;
    while (p >= first) : (p -= 1) {
        const c = &t.items[@intCast(p)];
        if (c.* == '.') continue;
        if (c.* < '9') {
            c.* += 1;
            return 0;
        }
        c.* = '0';
    }
    try t.insert(gpa, @intCast(first), '1');
    return 1;
}

test step {
    const gpa = std.testing.allocator;
    const cases = [_]struct { []const u8, usize, bool, []const u8, ?usize }{
        .{ "19", 1, true, "20", 1 },     .{ "99", 1, true, "100", 2 },          .{ "10", 1, false, "9", 0 },
        .{ "100", 1, false, "90", 0 },   .{ "0", 0, false, "-1", 1 },           .{ "-1", 1, true, "-0", 1 },
        .{ "-0", 1, true, "1", 0 },      .{ "-9", 1, false, "-10", 2 },         .{ "1.95", 2, true, "2.05", 2 },
        .{ "5", 1, true, "5.1", 2 },     .{ "5.", 2, true, "5.1", 2 },          .{ "0.5", 0, false, "-1.5", 1 },
        .{ "10.0", 3, false, "9.9", 2 }, .{ "x = 41;", 5, true, "x = 42;", 5 }, .{ "abc", 1, true, "abc", null },
        .{ "", 0, true, "", null },      .{ "1.5", 1, true, "1.6", 2 },
    };
    for (cases) |c| {
        var t: Text = .empty;
        defer t.deinit(gpa);
        try t.appendSlice(gpa, c[0]);
        try std.testing.expectEqual(c[4], try step(gpa, &t, c[1], c[2], true));
        try std.testing.expectEqualStrings(c[3], t.items);
    }
    var t: Text = .empty;
    defer t.deinit(gpa);
    try t.appendSlice(gpa, "7");
    try std.testing.expectEqual(0, try step(gpa, &t, 1, true, false));
    try std.testing.expectEqualStrings("8", t.items);
}

test "a digit changes the value by what it stands for" {
    const gpa = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(5);
    const random = prng.random();
    for (0..4000) |_| {
        var t: Text = .empty;
        defer t.deinit(gpa);
        const after = random.uintAtMost(usize, 3);
        if (random.boolean()) try t.append(gpa, '-');
        for (0..random.intRangeAtMost(usize, 1, 5)) |_| try t.append(gpa, "00123456789"[random.uintLessThan(usize, 11)]);
        if (after > 0) try t.append(gpa, '.');
        for (0..after) |_| try t.append(gpa, "0099123"[random.uintLessThan(usize, 7)]);
        var place = random.uintLessThan(usize, t.items.len);
        if (t.items[place] == '-') place += 1;
        const up = random.boolean();
        for (0..random.intRangeAtMost(usize, 1, 4)) |_| {
            const before = try std.fmt.parseFloat(f64, t.items);
            place = (try step(gpa, &t, place, up, true)).?;
            try std.testing.expect(std.ascii.isDigit(t.items[place]));
            // What one in this digit is worth.
            const point = std.mem.indexOfScalar(u8, t.items, '.') orelse t.items.len;
            const power: f64 = @floatFromInt(@as(isize, @intCast(point)) - @as(isize, @intCast(place)) - @intFromBool(place < point));
            const unit = std.math.pow(f64, 10, power);
            const now = try std.fmt.parseFloat(f64, t.items);
            // A zero may have had other digits behind it, such as 0.5 going down to -1.5.
            const crossed = @abs(before) < unit and (now < 0) != (before < 0);
            const wanted = if (crossed) -before + (if (up) unit else -unit) else before + (if (up) unit else -unit);
            try std.testing.expectApproxEqAbs(wanted, now, 1e-6);
        }
    }
}
