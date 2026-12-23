// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! The text of one or several TextDisplays. It knows where its lines are, so
//! large files are no problem, and can undo everything.
//!
//! All places are byte offsets. The text is UTF-8, but other bytes are kept.

const std = @import("std");
const app = @import("app.zig");
const Codepoints = @import("fonts.zig").Codepoints;
const TextBuffer = @This();

pub const Error = error{OutOfMemory};

/// What replace() did.
pub const Change = struct {
    at: usize,
    removed: usize,
    inserted: usize,
    /// The line that it is in or begins in.
    line: usize,
    lines_removed: usize,
    lines_inserted: usize,

    /// Where something is now that was at this place before.
    pub fn moved(c: Change, place: usize) usize {
        if (place <= c.at) return place;
        if (place >= c.at + c.removed) return place - c.removed + c.inserted;
        return c.at;
    }
};

pub const Listener = struct {
    context: *anyopaque,
    /// Must not change the text.
    function: *const fn (*anyopaque, Change) void,
};

const Step = struct {
    at: usize,
    removed: std.ArrayList(u8) = .empty,
    inserted: std.ArrayList(u8) = .empty,

    fn deinit(s: *Step, gpa: std.mem.Allocator) void {
        s.removed.deinit(gpa);
        s.inserted.deinit(gpa);
    }
};

gpa: std.mem.Allocator,
/// The text with a gap in it where the last change was.
data: []u8 = &.{},
gap_start: usize = 0,
gap_end: usize = 0,
/// Where the line breaks before the gap are.
breaks_before: std.ArrayList(usize) = .empty,
/// Those after the gap, the last one first. They count from the end of the
/// text, so that changes before them do not matter.
breaks_after: std.ArrayList(usize) = .empty,

listeners: std.ArrayList(Listener) = .empty,

steps: std.ArrayList(Step) = .empty,
/// How many of the steps are done, the others can be redone.
done: usize = 0,
/// Whether the next change can become a part of the last step.
joins: bool = false,
/// How many steps were done when the text was saved, if it can still get there.
saved: ?usize = 0,
/// Turn this off for text that only grows, such as a log.
can_undo: bool = true,

/// How many columns there are between tab stops.
tab_width: u8 = 8,

pub fn init(gpa: std.mem.Allocator) TextBuffer {
    return .{ .gpa = gpa };
}

/// No display may use it any more.
pub fn deinit(b: *TextBuffer) void {
    std.debug.assert(b.listeners.items.len == 0);
    b.dropSteps(0);
    b.steps.deinit(b.gpa);
    b.gpa.free(b.data);
    b.breaks_before.deinit(b.gpa);
    b.breaks_after.deinit(b.gpa);
    b.listeners.deinit(b.gpa);
    b.* = undefined;
}

pub fn listen(b: *TextBuffer, listener: Listener) Error!void {
    try b.listeners.append(b.gpa, listener);
}

pub fn ignore(b: *TextBuffer, context: *const anyopaque) void {
    var i = b.listeners.items.len;
    while (i > 0) {
        i -= 1;
        if (b.listeners.items[i].context == context) _ = b.listeners.orderedRemove(i);
    }
}

// The text. What these return is valid until the next call of any of them.

pub fn len(b: *const TextBuffer) usize {
    return b.data.len - (b.gap_end - b.gap_start);
}

pub fn text(b: *TextBuffer) []const u8 {
    return b.slice(0, b.len());
}

pub fn slice(b: *TextBuffer, start: usize, end: usize) []const u8 {
    std.debug.assert(start <= end and end <= b.len());
    if (start < b.gap_start and end > b.gap_start) {
        // To the nearer end.
        b.moveGap(if (b.gap_start - start < end - b.gap_start) start else end);
    }
    const shift = if (start >= b.gap_start and end > start) b.gap_end - b.gap_start else 0;
    return b.data[start + shift .. end + shift];
}

pub fn byte(b: *const TextBuffer, at: usize) u8 {
    return b.data[if (at < b.gap_start) at else at + b.gap_end - b.gap_start];
}

fn moveGap(b: *TextBuffer, to: usize) void {
    const from = b.gap_start;
    if (to == from) return;
    const size = b.gap_end - b.gap_start;
    const total = b.len();
    if (size > 0) {
        if (to < from) {
            std.mem.copyBackwards(u8, b.data[to + size .. from + size], b.data[to..from]);
        } else {
            std.mem.copyForwards(u8, b.data[from..to], b.data[from + size .. to + size]);
        }
    }
    b.gap_start = to;
    b.gap_end = to + size;
    // There is always room, see replaceBytes().
    while (b.breaks_before.getLastOrNull()) |at| {
        if (at < to) break;
        _ = b.breaks_before.pop();
        b.breaks_after.appendAssumeCapacity(total - at);
    }
    while (b.breaks_after.getLastOrNull()) |left| {
        if (total - left >= to) break;
        _ = b.breaks_after.pop();
        b.breaks_before.appendAssumeCapacity(total - left);
    }
}

// Lines

/// There is at least one, which may be empty.
pub fn lineCount(b: *const TextBuffer) usize {
    return b.breakCount() + 1;
}

fn breakCount(b: *const TextBuffer) usize {
    return b.breaks_before.items.len + b.breaks_after.items.len;
}

fn breakAt(b: *const TextBuffer, index: usize) usize {
    const before = b.breaks_before.items;
    if (index < before.len) return before[index];
    const after = b.breaks_after.items;
    return b.len() - after[after.len - 1 - (index - before.len)];
}

pub fn lineStart(b: *const TextBuffer, line: usize) usize {
    return if (line == 0) 0 else b.breakAt(line - 1) + 1;
}

/// Without the line break.
pub fn lineEnd(b: *const TextBuffer, line: usize) usize {
    return if (line < b.breakCount()) b.breakAt(line) else b.len();
}

pub fn lineText(b: *TextBuffer, line: usize) []const u8 {
    return b.slice(b.lineStart(line), b.lineEnd(line));
}

/// Which line this is in.
pub fn lineAt(b: *const TextBuffer, at: usize) usize {
    var low: usize = 0;
    var high = b.breakCount();
    while (low < high) {
        const middle = low + (high - low) / 2;
        if (b.breakAt(middle) < at) low = middle + 1 else high = middle;
    }
    return low;
}

// Characters and words

pub fn next(b: *TextBuffer, at: usize) usize {
    if (at >= b.len()) return b.len();
    var bytes: [4]u8 = undefined;
    const n = @min(4, b.len() - at);
    for (bytes[0..n], at..) |*c, i| c.* = b.byte(i);
    var it: Codepoints = .{ .bytes = bytes[0..n], .pos = 0 };
    _ = it.next();
    return at + it.pos;
}

pub fn previous(b: *TextBuffer, at: usize) usize {
    if (at == 0) return 0;
    var p = at - 1;
    while (p > 0 and at - p < 4 and b.byte(p) & 0xc0 == 0x80) p -= 1;
    return if (b.next(p) == at) p else at - 1;
}

pub fn isWord(c: u8) bool {
    return c >= 128 or c == '_' or std.ascii.isAlphanumeric(c);
}

/// The end of the word at this place, or of the next one.
pub fn wordEnd(b: *const TextBuffer, at: usize) usize {
    var p = at;
    while (p < b.len() and !isWord(b.byte(p))) p += 1;
    while (p < b.len() and isWord(b.byte(p))) p += 1;
    return p;
}

/// The start of the word before this place.
pub fn wordStart(b: *const TextBuffer, at: usize) usize {
    var p = at;
    while (p > 0 and !isWord(b.byte(p - 1))) p -= 1;
    while (p > 0 and isWord(b.byte(p - 1))) p -= 1;
    return p;
}

/// The word around this place, or else the characters of the same kind.
pub fn wordAround(b: *const TextBuffer, at: usize) [2]usize {
    if (at >= b.len() or b.byte(at) == '\n') return .{ at, at };
    const Kind = enum { word, space, other };
    const kindOf = struct {
        fn f(c: u8) Kind {
            return if (isWord(c)) .word else if (c == ' ' or c == '\t') .space else .other;
        }
    }.f;
    const kind = kindOf(b.byte(at));
    var start = at;
    var end = at;
    while (start > 0 and b.byte(start - 1) != '\n' and kindOf(b.byte(start - 1)) == kind) start -= 1;
    while (end < b.len() and b.byte(end) != '\n' and kindOf(b.byte(end)) == kind) end += 1;
    return .{ start, end };
}

pub const Search = struct {
    backwards: bool = false,
    /// If not, the ASCII letters may be small or large.
    match_case: bool = false,
};

/// Where the next one begins, which is at or after "from". Backwards it is one
/// that begins before "from".
pub fn find(b: *TextBuffer, needle: []const u8, from: usize, options: Search) ?usize {
    const t = b.text();
    if (needle.len == 0 or needle.len > t.len) return null;
    if (options.backwards) {
        const area = t[0..@min(t.len, from +| (needle.len - 1))];
        return if (options.match_case) std.mem.lastIndexOf(u8, area, needle) else lastIndexOfIgnoreCase(area, needle);
    }
    if (from > t.len) return null;
    return if (options.match_case) std.mem.indexOfPos(u8, t, from, needle) else std.ascii.findIgnoreCasePos(t, from, needle);
}

fn lastIndexOfIgnoreCase(area: []const u8, needle: []const u8) ?usize {
    if (needle.len > area.len) return null;
    var i = area.len - needle.len + 1;
    while (i > 0) {
        i -= 1;
        if (std.ascii.eqlIgnoreCase(area[i..][0..needle.len], needle)) return i;
    }
    return null;
}

// Changes

/// Replaces everything. This cannot be undone.
pub fn setText(b: *TextBuffer, new: []const u8) Error!void {
    try b.replaceBytes(0, b.len(), new);
    b.dropSteps(0);
    b.markSaved();
}

pub fn insert(b: *TextBuffer, at: usize, new: []const u8) Error!void {
    try b.replace(at, at, new);
}

/// The new text must not be part of this buffer.
pub fn replace(b: *TextBuffer, start: usize, end: usize, new: []const u8) Error!void {
    if (start == end and new.len == 0) return;
    if (b.can_undo) try b.remember(start, end, new) else b.saved = null;
    b.replaceBytes(start, end, new) catch |err| {
        // The step does not say any more what was done.
        b.dropSteps(0);
        b.saved = null;
        return err;
    };
}

/// If this fails nothing has changed.
fn replaceBytes(b: *TextBuffer, start: usize, end: usize, new: []const u8) Error!void {
    std.debug.assert(start <= end and end <= b.len());
    const lines_inserted = std.mem.count(u8, new, "\n");
    const most = b.breakCount() + lines_inserted;
    try b.breaks_before.ensureTotalCapacity(b.gpa, most);
    try b.breaks_after.ensureTotalCapacity(b.gpa, most);
    const removed = end - start;
    if (new.len > b.gap_end - b.gap_start + removed) try b.enlarge(b.len() - removed + new.len);

    b.moveGap(end);
    var lines_removed: usize = 0;
    while (b.breaks_before.getLastOrNull()) |at| {
        if (at < start) break;
        _ = b.breaks_before.pop();
        lines_removed += 1;
    }
    b.gap_start = start;
    const line = b.breaks_before.items.len;
    @memcpy(b.data[start..][0..new.len], new);
    b.gap_start += new.len;
    for (new, start..) |c, at| if (c == '\n') b.breaks_before.appendAssumeCapacity(at);

    const change: Change = .{
        .at = start,
        .removed = removed,
        .inserted = new.len,
        .line = line,
        .lines_removed = lines_removed,
        .lines_inserted = lines_inserted,
    };
    for (b.listeners.items) |l| l.function(l.context, change);
}

fn enlarge(b: *TextBuffer, needed: usize) Error!void {
    const tail = b.data.len - b.gap_end;
    const new = try b.gpa.alloc(u8, needed + needed / 4 + 256);
    @memcpy(new[0..b.gap_start], b.data[0..b.gap_start]);
    @memcpy(new[new.len - tail ..], b.data[b.gap_end..]);
    b.gpa.free(b.data);
    b.gap_end = new.len - tail;
    b.data = new;
}

// Undo

fn dropSteps(b: *TextBuffer, from: usize) void {
    for (b.steps.items[from..]) |*s| s.deinit(b.gpa);
    b.steps.shrinkRetainingCapacity(from);
    b.done = @min(b.done, from);
    if (b.saved) |s| if (s > from) {
        b.saved = null;
    };
    b.joins = false;
}

/// Before the change is made.
fn remember(b: *TextBuffer, start: usize, end: usize, new: []const u8) Error!void {
    const old = b.slice(start, end);
    if (b.done < b.steps.items.len) b.dropSteps(b.done);
    if (b.joins and b.done > 0 and b.saved != b.done) {
        const s = &b.steps.items[b.done - 1];
        const typing = old.len == 0 and start == s.at + s.inserted.items.len and std.mem.indexOfScalar(u8, new, '\n') == null;
        if (typing) return s.inserted.appendSlice(b.gpa, new);
        if (new.len == 0 and s.inserted.items.len == 0) {
            if (start == s.at) return s.removed.appendSlice(b.gpa, old);
            if (end == s.at) {
                try s.removed.insertSlice(b.gpa, 0, old);
                s.at = start;
                return;
            }
        }
    }
    var s: Step = .{ .at = start };
    errdefer s.deinit(b.gpa);
    try s.removed.appendSlice(b.gpa, old);
    try s.inserted.appendSlice(b.gpa, new);
    try b.steps.append(b.gpa, s);
    b.done += 1;
    b.joins = true;
}

/// What comes next is undone separately from what was before.
pub fn endStep(b: *TextBuffer) void {
    b.joins = false;
}

/// Returns where the change ends, or null if there is nothing to undo.
pub fn undo(b: *TextBuffer) Error!?usize {
    if (b.done == 0) return null;
    const s = b.steps.items[b.done - 1];
    try b.replaceBytes(s.at, s.at + s.inserted.items.len, s.removed.items);
    b.done -= 1;
    b.joins = false;
    return s.at + s.removed.items.len;
}

pub fn redo(b: *TextBuffer) Error!?usize {
    if (b.done == b.steps.items.len) return null;
    const s = b.steps.items[b.done];
    try b.replaceBytes(s.at, s.at + s.removed.items.len, s.inserted.items);
    b.done += 1;
    b.joins = false;
    return s.at + s.inserted.items.len;
}

/// Whether the text is different from what markSaved() or setText() saw.
/// Undoing everything since then counts, too.
pub fn isModified(b: *const TextBuffer) bool {
    return b.saved != b.done;
}

pub fn markSaved(b: *TextBuffer) void {
    b.saved = b.done;
    b.joins = false;
}

// Files

/// The path is relative to the current directory of the program.
pub fn load(b: *TextBuffer, path: []const u8) !void {
    const new = try std.Io.Dir.cwd().readFileAlloc(app.io, path, b.gpa, .unlimited);
    defer b.gpa.free(new);
    try b.setText(new);
}

pub fn save(b: *TextBuffer, path: []const u8) !void {
    try std.Io.Dir.cwd().writeFile(app.io, .{ .sub_path = path, .data = b.text() });
    b.markSaved();
}

const testing = std.testing;

/// Checks everything against a plain copy of the text.
fn expectSame(b: *TextBuffer, model: []const u8, random: std.Random) !void {
    try testing.expectEqual(model.len, b.len());
    try testing.expectEqual(std.mem.count(u8, model, "\n") + 1, b.lineCount());
    const at = random.uintAtMost(usize, model.len);
    const line = std.mem.count(u8, model[0..at], "\n");
    try testing.expectEqual(line, b.lineAt(at));
    const start = if (std.mem.lastIndexOfScalar(u8, model[0..at], '\n')) |i| i + 1 else 0;
    const end = std.mem.indexOfScalarPos(u8, model, at, '\n') orelse model.len;
    try testing.expectEqual(start, b.lineStart(line));
    try testing.expectEqual(end, b.lineEnd(line));
    try testing.expectEqualStrings(model[start..end], b.lineText(line));
    const from = random.uintAtMost(usize, at);
    try testing.expectEqualStrings(model[from..at], b.slice(from, at));
    if (random.uintLessThan(u8, 8) == 0) try testing.expectEqualStrings(model, b.text());
}

const Watcher = struct {
    b: *TextBuffer,
    lines: usize = 1,
    length: usize = 0,

    fn see(context: *anyopaque, change: Change) void {
        const w: *Watcher = @ptrCast(@alignCast(context));
        w.lines = w.lines - change.lines_removed + change.lines_inserted;
        w.length = w.length - change.removed + change.inserted;
        testing.expectEqual(change.line, w.b.lineAt(change.at)) catch @panic("wrong line");
    }
};

test "random changes, undone and done again" {
    var prng: std.Random.DefaultPrng = .init(7);
    const random = prng.random();
    var b: TextBuffer = .init(testing.allocator);
    defer b.deinit();
    var watcher: Watcher = .{ .b = &b };
    try b.listen(.{ .context = &watcher, .function = Watcher.see });
    defer b.ignore(&watcher);
    var model: std.ArrayList(u8) = .empty;
    defer model.deinit(testing.allocator);
    for (0..3000) |_| {
        const start = random.uintAtMost(usize, model.items.len);
        const end = @min(model.items.len, start + if (random.boolean()) random.uintLessThan(usize, 40) else 0);
        var new: [30]u8 = undefined;
        const n = random.uintLessThan(usize, new.len);
        for (new[0..n]) |*c| c.* = "ab \n\t\xc3\xa9"[random.uintLessThan(usize, 7)];
        try b.replace(start, end, new[0..n]);
        try model.replaceRange(testing.allocator, start, end - start, new[0..n]);
        if (random.uintLessThan(u8, 4) == 0) b.endStep();
        try expectSame(&b, model.items, random);
        try testing.expectEqual(b.lineCount(), watcher.lines);
        try testing.expectEqual(b.len(), watcher.length);
    }
    try testing.expect(b.isModified());
    while (try b.undo()) |_| {}
    try testing.expectEqual(0, b.len());
    try testing.expect(!b.isModified());
    while (try b.redo()) |_| {}
    try testing.expectEqualStrings(model.items, b.text());
    try expectSame(&b, model.items, random);
}

test "steps of undo, and what is saved" {
    var b: TextBuffer = .init(testing.allocator);
    defer b.deinit();
    try b.setText("one two");
    try testing.expect(!b.isModified());
    for ("abc", 3..) |c, at| try b.insert(at, &.{c});
    try testing.expectEqualStrings("oneabc two", b.text());
    try b.replace(5, 6, "");
    try b.replace(4, 5, "");
    try b.replace(4, 5, "");
    try testing.expectEqualStrings("oneatwo", b.text());
    try testing.expectEqual(7, (try b.undo()).?);
    try testing.expectEqualStrings("oneabc two", b.text());
    b.markSaved();
    try testing.expectEqual(3, (try b.undo()).?);
    try testing.expectEqualStrings("one two", b.text());
    try testing.expect(b.isModified());
    try testing.expectEqual(6, (try b.redo()).?);
    try testing.expect(!b.isModified());
    // What was saved cannot be reached any more.
    _ = try b.undo();
    try b.insert(0, "x");
    try testing.expectEqual(null, try b.redo());
    _ = try b.undo();
    try testing.expect(b.isModified());
}

test find {
    var b: TextBuffer = .init(testing.allocator);
    defer b.deinit();
    try b.setText("abc ABC abc");
    try testing.expectEqual(4, b.find("abc", 1, .{}).?);
    try testing.expectEqual(8, b.find("abc", 1, .{ .match_case = true }).?);
    try testing.expectEqual(null, b.find("abc", 9, .{}));
    try testing.expectEqual(4, b.find("abc", 8, .{ .backwards = true }).?);
    try testing.expectEqual(0, b.find("abc", 8, .{ .backwards = true, .match_case = true }).?);
    try testing.expectEqual(null, b.find("abc", 0, .{ .backwards = true }));
    try testing.expectEqual(null, b.find("", 0, .{}));
}

test "a buffer without memory stays as it was" {
    var failing: std.testing.FailingAllocator = .init(testing.allocator, .{});
    var b: TextBuffer = .init(failing.allocator());
    defer b.deinit();
    try b.setText("one\ntwo\nthree");
    const new: [400]u8 = @splat('\n');
    for (0..12) |n| {
        failing.fail_index = failing.alloc_index + n;
        const result = b.insert(4, &new);
        failing.fail_index = std.math.maxInt(usize);
        if (result) |_| break else |_| try testing.expectEqualStrings("one\ntwo\nthree", b.text());
        try testing.expectEqual(3, b.lineCount());
    } else return error.TestUnexpectedResult;
    try testing.expectEqual(403, b.lineCount());
}
