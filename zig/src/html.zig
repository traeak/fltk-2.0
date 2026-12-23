// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Reads simple HTML into text, blocks and tables, for HelpView. Bad HTML is
//! shown as well as possible; there are no errors except for a lack of memory.

const std = @import("std");
const Codepoints = @import("fonts.zig").Codepoints;
const Direction = @import("bidi.zig").Direction;
const Color = @import("color.zig").Color;

const Error = error{OutOfMemory};

pub const Align = enum { left, center, right };
pub const Family = enum { normal, sans, serif, mono };

pub const Look = struct {
    family: Family = .normal,
    bold: bool = false,
    italic: bool = false,
    underline: bool = false,
    /// Relative to the size of the text.
    size: f32 = 1,
    color: ?Color = null,
};

/// Text that looks the same, or an image or a line break.
pub const Run = struct {
    /// In the text of the document.
    start: usize,
    end: usize,
    look: Look,
    /// Indices.
    link: ?usize = null,
    image: ?usize = null,
    is_break: bool = false,
};

pub const Block = struct {
    kind: union(enum) {
        /// Indices of the first run and the one after the last.
        text: struct { first: usize, last: usize, marker: ?usize = null, wraps: bool = true },
        rule,
        table: *Table,
    },
    /// In units of the text size, like the space before and after it.
    indent: f32 = 0,
    /// Null if it depends on where the text begins.
    alignment: ?Align = null,
    /// For Hebrew and Arabic.
    direction: Direction = .automatic,
    before: f32 = 0,
    after: f32 = 0,
};

pub const Length = union(enum) { pixels: u16, percent: u16 };

pub const Cell = struct {
    blocks: []const Block = &.{},
    span: usize = 1,
    color: ?Color = null,
    width: ?Length = null,
};
pub const Row = struct { cells: []const Cell, color: ?Color = null };
pub const Table = struct {
    rows: []const Row,
    columns: usize,
    border: u8 = 0,
    padding: u8 = 3,
    color: ?Color = null,
    width: ?Length = null,
    /// For whoever lays it out: how wide each column is at least, and at most.
    least: []f32,
    most: []f32,
    measured: u32 = 0,
};

pub const Image = struct { source: []const u8 };
pub const Target = struct { name: []const u8, at: usize };

pub const Document = struct {
    arena: std.heap.ArenaAllocator,
    /// All that is shown, with a line break between blocks.
    text: []const u8 = "",
    title: []const u8 = "",
    blocks: []const Block = &.{},
    runs: []const Run = &.{},
    links: []const []const u8 = &.{},
    images: []const Image = &.{},
    targets: []const Target = &.{},
    background: ?Color = null,
    color: ?Color = null,
    link_color: ?Color = null,

    pub fn deinit(d: *Document) void {
        d.arena.deinit();
    }

    /// Where in the text this name is.
    pub fn find(d: *const Document, name: []const u8) ?usize {
        return for (d.targets) |t| {
            if (std.mem.eql(u8, t.name, name)) break t.at;
        } else null;
    }
};

/// Tables in tables are read up to this depth.
const deepest_table = 8;
const most_open = 400;
const list_indent = 2.5;

const Tag = enum {
    a,
    address,
    b,
    big,
    blockquote,
    body,
    br,
    caption,
    center,
    cite,
    code,
    dd,
    dfn,
    dir,
    div,
    dl,
    dt,
    em,
    font,
    h1,
    h2,
    h3,
    h4,
    h5,
    h6,
    hr,
    i,
    img,
    ins,
    kbd,
    li,
    menu,
    ol,
    p,
    pre,
    samp,
    script,
    small,
    strong,
    style,
    table,
    td,
    th,
    title,
    tr,
    tt,
    u,
    ul,
    @"var",
};

const State = struct {
    look: Look = .{},
    link: ?usize = null,
    alignment: ?Align = null,
    direction: Direction = .automatic,
    indent: f32 = 0,
    preformatted: bool = false,
    /// How many lists this is in.
    lists: u8 = 0,
    /// In a list with numbers: where the last one is.
    counter: ?usize = null,
};
const Open = struct { tag: Tag, before: State };

/// The content of the page, or of a cell.
const Flow = struct {
    blocks: std.ArrayList(Block) = .empty,
    /// The first run of the block that is being read.
    first: usize = 0,
    marker: ?usize = null,
    before: f32 = 0,
};
const OpenTable = struct {
    outer: Flow,
    table: Table,
    alignment: ?Align,
    indent: f32,
    rows: std.ArrayList(Row) = .empty,
    cells: std.ArrayList(Cell) = .empty,
    row_color: ?Color = null,
    row_align: ?Align = null,
    in_row: bool = false,
    /// What is read now.
    cell: ?Cell = null,
    /// Where the elements in the cell, and in the table, begin.
    open: usize,
    cell_open: usize = 0,
    state: State,
};

const Parser = struct {
    arena: std.mem.Allocator,
    source: []const u8,
    pos: usize = 0,
    text: std.ArrayList(u8) = .empty,
    runs: std.ArrayList(Run) = .empty,
    links: std.ArrayList([]const u8) = .empty,
    images: std.ArrayList(Image) = .empty,
    targets: std.ArrayList(Target) = .empty,
    counters: std.ArrayList(u32) = .empty,
    open: std.ArrayList(Open) = .empty,
    tables: std.ArrayList(OpenTable) = .empty,
    flow: Flow = .{},
    state: State = .{},
    title: []const u8 = "",
    page: struct { background: ?Color = null, color: ?Color = null, link: ?Color = null } = .{},
    /// The last character was a space, or there is none.
    after_space: bool = true,
    column: usize = 0,
    /// Nothing but tags came since the start of preformatted text.
    first_line: bool = false,
    /// There is no such quote after this place any more.
    no_quote: [2]bool = .{ false, false },

    fn parse(p: *Parser) Error!void {
        while (p.pos < p.source.len) {
            const rest = p.source[p.pos..];
            if (rest[0] == '<' and rest.len > 1) switch (rest[1]) {
                'a'...'z', 'A'...'Z', '/' => {
                    try p.element();
                    continue;
                },
                '!', '?' => {
                    if (std.mem.startsWith(u8, rest, "<!--")) {
                        const end = std.mem.indexOfPos(u8, rest, 4, "-->") orelse break;
                        p.pos += end + 3;
                    } else p.pos += (std.mem.indexOfScalar(u8, rest, '>') orelse break) + 1;
                    continue;
                },
                else => {},
            };
            const end = std.mem.indexOfAnyPos(u8, rest, 1, "<&") orelse rest.len;
            if (rest[0] == '&') if (entity(rest)) |e| {
                p.pos += e.len;
                try p.character(e.code, true);
                continue;
            };
            var it: Codepoints = .{ .bytes = rest[0..end] };
            while (it.next()) |c| try p.character(c, false);
            p.pos += end;
        }
        while (p.tables.items.len > 0) try p.endTable();
        try p.endBlock(0);
    }

    // Text

    fn character(p: *Parser, code: u21, quoted: bool) Error!void {
        const s = &p.state;
        const is_space = !quoted and code < 128 and std.ascii.isWhitespace(@intCast(code));
        // Only tells where a word may be divided.
        if (code == 0xad) return;
        // Between the cells.
        if (p.tables.getLastOrNull()) |t| if (t.cell == null and is_space) return;
        if (s.preformatted) {
            const first = p.first_line;
            p.first_line = false;
            switch (code) {
                '\r' => {
                    p.first_line = first;
                    return;
                },
                '\n' => return if (!first) p.lineBreak(),
                '\t' => {
                    const n = 8 - p.column % 8;
                    for (0..n) |_| try p.add(' ');
                    p.column += n;
                    return;
                },
                else => {
                    p.column += 1;
                    return p.add(code);
                },
            }
        }
        if (is_space) {
            if (!p.after_space) try p.add(' ');
            p.after_space = true;
            return;
        }
        p.after_space = false;
        try p.add(code);
    }

    fn add(p: *Parser, code: u21) Error!void {
        try p.outsideOfRows();
        const start = p.text.items.len;
        var bytes: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(if (code < ' ') ' ' else code, &bytes) catch unreachable;
        try p.text.appendSlice(p.arena, bytes[0..n]);
        if (p.runs.items.len > p.flow.first) {
            const last = &p.runs.items[p.runs.items.len - 1];
            if (last.image == null and !last.is_break and last.link == p.state.link and std.meta.eql(last.look, p.state.look)) {
                last.end = p.text.items.len;
                return;
            }
        }
        try p.addRun(.{ .start = start, .end = p.text.items.len, .look = p.state.look, .link = p.state.link });
    }

    fn addRun(p: *Parser, r: Run) Error!void {
        try p.runs.append(p.arena, r);
    }

    fn lineBreak(p: *Parser) Error!void {
        try p.outsideOfRows();
        const at = p.text.items.len;
        try p.text.append(p.arena, '\n');
        try p.addRun(.{ .start = at, .end = at + 1, .look = p.state.look, .is_break = true });
        p.after_space = true;
        p.column = 0;
    }

    /// Text in a table but in no cell gets one.
    fn outsideOfRows(p: *Parser) Error!void {
        if (p.tables.getLastOrNull()) |t| if (t.cell == null) try p.beginCell(.{}, false);
    }

    // Blocks

    /// Ends what is being read. What comes next is this far away.
    fn endBlock(p: *Parser, space: f32) Error!void {
        const f = &p.flow;
        const n = p.runs.items.len;
        if (n > f.first or f.marker != null) {
            try p.addBlock(.{ .kind = .{ .text = .{ .first = f.first, .last = n, .marker = f.marker, .wraps = !p.state.preformatted } } });
        }
        f.first = p.runs.items.len;
        f.marker = null;
        f.before = @max(f.before, space);
        p.after_space = true;
        p.column = 0;
    }

    fn addBlock(p: *Parser, block: Block) Error!void {
        var b = block;
        const f = &p.flow;
        b.before = f.before;
        b.indent = p.state.indent;
        b.alignment = p.state.alignment;
        b.direction = p.state.direction;
        f.before = 0;
        try f.blocks.append(p.arena, b);
        try p.text.append(p.arena, '\n');
    }

    // Tables

    fn beginTable(p: *Parser, a: Attributes) Error!void {
        try p.outsideOfRows();
        try p.endBlock(0.5);
        try p.tables.append(p.arena, .{
            .outer = p.flow,
            .alignment = a.alignment() orelse p.state.alignment,
            .indent = p.state.indent,
            .open = p.open.items.len,
            .state = p.state,
            .table = .{
                .rows = &.{},
                .columns = 0,
                .border = if (a.get("border")) |v| @min(20, number(v) orelse 1) else 0,
                .padding = if (a.get("cellpadding")) |v| @min(100, number(v) orelse 3) else 3,
                .color = a.color("bgcolor"),
                .width = a.length("width"),
                .least = &.{},
                .most = &.{},
            },
        });
        p.flow = .{ .first = p.runs.items.len };
        p.state = .{ .look = p.state.look, .link = p.state.link };
    }

    fn beginCell(p: *Parser, a: Attributes, is_head: bool) Error!void {
        try p.endCell();
        const t = &p.tables.items[p.tables.items.len - 1];
        t.in_row = true;
        t.cell = .{
            .span = std.math.clamp(if (a.get("colspan")) |v| number(v) orelse 1 else 1, 1, 100),
            .color = a.color("bgcolor"),
            .width = a.length("width"),
        };
        t.cell_open = p.open.items.len;
        p.flow = .{ .first = p.runs.items.len };
        p.state = .{ .look = t.state.look, .link = t.state.link, .direction = t.state.direction };
        p.state.alignment = a.alignment() orelse t.row_align orelse if (is_head) .center else null;
        if (is_head) p.state.look.bold = true;
        p.after_space = true;
    }

    fn endCell(p: *Parser) Error!void {
        const t = &p.tables.items[p.tables.items.len - 1];
        if (t.cell == null) return;
        try p.endBlock(0);
        t.cell.?.blocks = p.flow.blocks.items;
        try t.cells.append(p.arena, t.cell.?);
        t.cell = null;
        p.flow = .{ .first = p.runs.items.len };
        p.open.shrinkRetainingCapacity(t.cell_open);
        p.state = t.state;
    }

    fn endRow(p: *Parser) Error!void {
        try p.endCell();
        const t = &p.tables.items[p.tables.items.len - 1];
        if (t.in_row and t.cells.items.len > 0) {
            try t.rows.append(p.arena, .{ .cells = t.cells.items, .color = t.row_color });
            t.cells = .empty;
        }
        t.in_row = false;
        t.row_color = null;
        t.row_align = null;
    }

    fn endTable(p: *Parser) Error!void {
        try p.endRow();
        const t = p.tables.pop().?;
        p.open.shrinkRetainingCapacity(t.open);
        p.flow = t.outer;
        p.flow.first = p.runs.items.len;
        p.state = t.state;
        var table = t.table;
        table.rows = t.rows.items;
        for (table.rows) |row| {
            var n: usize = 0;
            for (row.cells) |c| n += c.span;
            table.columns = @max(table.columns, n);
        }
        if (table.columns > 0) {
            table.least = try p.arena.alloc(f32, table.columns);
            table.most = try p.arena.alloc(f32, table.columns);
            const kept = try p.arena.create(Table);
            kept.* = table;
            p.state.alignment = t.alignment;
            try p.addBlock(.{ .kind = .{ .table = kept } });
            p.state = t.state;
        }
        p.flow.before = @max(p.flow.before, 0.5);
        p.after_space = true;
    }

    // Tags

    fn element(p: *Parser) Error!void {
        var i = p.pos + 1;
        const closes = p.source[i] == '/';
        if (closes) i += 1;
        const name_start = i;
        while (i < p.source.len and std.ascii.isAlphanumeric(p.source[i])) i += 1;
        const name = p.source[name_start..i];
        const attributes_start = i;
        while (i < p.source.len and p.source[i] != '>') : (i += 1) {
            const c = p.source[i];
            // Only after "=", or else an apostrophe would swallow the page.
            if ((c != '"' and c != '\'') or !followsEquals(p.source[attributes_start..i])) continue;
            const none = &p.no_quote[@intFromBool(c == '"')];
            if (none.*) continue;
            i = std.mem.indexOfScalarPos(u8, p.source, i + 1, c) orelse {
                none.* = true;
                continue;
            };
        }
        const attributes = p.source[attributes_start..i];
        p.pos = @min(p.source.len, i + 1);
        var lower: [10]u8 = undefined;
        if (name.len == 0 or name.len > lower.len) return;
        const tag = std.meta.stringToEnum(Tag, std.ascii.lowerString(&lower, name)) orelse return;
        if (closes) try p.close(tag) else try p.begin(tag, .{ .bytes = attributes });
    }

    fn followsEquals(before: []const u8) bool {
        const t = std.mem.trimEnd(u8, before, &std.ascii.whitespace);
        return t.len > 0 and t[t.len - 1] == '=';
    }

    /// The first element of the cell or page that is being read.
    fn bottom(p: *const Parser) usize {
        const t = p.tables.getLastOrNull() orelse return 0;
        return if (t.cell == null) t.open else t.cell_open;
    }

    fn push(p: *Parser, tag: Tag) Error!void {
        if (p.open.items.len < most_open) try p.open.append(p.arena, .{ .tag = tag, .before = p.state });
    }

    /// Ends the innermost one of these, unless one of the others is around it.
    fn endOpen(p: *Parser, wanted: []const Tag, not_past: []const Tag) Error!bool {
        var i = p.open.items.len;
        while (i > p.bottom()) {
            i -= 1;
            const o = p.open.items[i];
            if (std.mem.indexOfScalar(Tag, not_past, o.tag) != null) return false;
            if (std.mem.indexOfScalar(Tag, wanted, o.tag) == null) continue;
            // This needs to know if the text was preformatted.
            if (isBlock(o.tag)) try p.endBlock(spaceAround(o.tag, o.before));
            p.state = o.before;
            p.open.shrinkRetainingCapacity(i);
            return true;
        }
        return false;
    }

    fn isBlock(tag: Tag) bool {
        return switch (tag) {
            .address, .blockquote, .center, .dd, .dir, .div, .dl, .dt, .h1, .h2, .h3, .h4, .h5, .h6, .li, .menu, .ol, .p, .pre, .ul => true,
            else => false,
        };
    }

    /// Before and after a block.
    fn spaceAround(tag: Tag, around: State) f32 {
        return switch (tag) {
            .p, .pre, .blockquote => 0.8,
            .h1, .h2, .h3, .h4, .h5, .h6 => 0.9,
            .ul, .ol, .dl, .dir, .menu => if (around.lists > 0) 0 else 0.8,
            else => 0,
        };
    }

    fn target(p: *Parser, name: []const u8) Error!void {
        if (name.len == 0) return;
        try p.targets.append(p.arena, .{ .name = try decode(p.arena, name), .at = p.text.items.len });
    }

    fn begin(p: *Parser, tag: Tag, a: Attributes) Error!void {
        if (isBlock(tag)) {
            try p.outsideOfRows();
            // These end by themselves.
            _ = try p.endOpen(&.{.p}, &.{});
            const lists = [_]Tag{ .ul, .ol, .dl, .dir, .menu };
            switch (tag) {
                .li => _ = try p.endOpen(&.{.li}, &lists),
                .dt, .dd => _ = try p.endOpen(&.{ .dt, .dd }, &lists),
                .h1, .h2, .h3, .h4, .h5, .h6 => _ = try p.endOpen(&.{ .h1, .h2, .h3, .h4, .h5, .h6 }, &lists),
                else => {},
            }
            try p.endBlock(spaceAround(tag, p.state));
        }
        if (a.get("id")) |id| try p.target(id);
        const s = &p.state;
        switch (tag) {
            .a => {
                if (a.get("name")) |name| try p.target(name);
                _ = try p.endOpen(&.{.a}, &.{});
                try p.push(tag);
                if (a.get("href")) |href| {
                    s.link = p.links.items.len;
                    try p.links.append(p.arena, try decode(p.arena, std.mem.trim(u8, href, &std.ascii.whitespace)));
                }
            },
            .b, .strong => {
                try p.push(tag);
                s.look.bold = true;
            },
            .i, .em, .cite, .dfn, .@"var", .address => {
                try p.push(tag);
                s.look.italic = true;
            },
            .u, .ins => {
                try p.push(tag);
                s.look.underline = true;
            },
            .tt, .code, .kbd, .samp => {
                try p.push(tag);
                s.look.family = .mono;
            },
            .big, .small => {
                try p.push(tag);
                s.look.size = std.math.clamp(s.look.size * @as(f32, if (tag == .big) 1.2 else 1.0 / 1.2), 0.5, 4);
            },
            .font => {
                try p.push(tag);
                if (a.color("color")) |c| s.look.color = c;
                if (a.get("size")) |v| s.look.size = fontSize(v) orelse s.look.size;
                if (a.get("face")) |v| s.look.family = family(v) orelse s.look.family;
            },
            .br => try p.lineBreak(),
            .img => {
                try p.outsideOfRows();
                const source = a.get("src") orelse "";
                const alt = if (a.get("alt")) |v| try decode(p.arena, v) else std.fs.path.basenamePosix(source);
                const start = p.text.items.len;
                var it: Codepoints = .{ .bytes = alt };
                while (it.next()) |c| {
                    var bytes: [4]u8 = undefined;
                    const n = std.unicode.utf8Encode(if (c < ' ') ' ' else c, &bytes) catch continue;
                    try p.text.appendSlice(p.arena, bytes[0..n]);
                }
                try p.addRun(.{ .start = start, .end = p.text.items.len, .look = s.look, .link = s.link, .image = p.images.items.len });
                try p.images.append(p.arena, .{ .source = try decode(p.arena, source) });
                p.after_space = false;
            },
            .hr => {
                try p.outsideOfRows();
                _ = try p.endOpen(&.{.p}, &.{});
                try p.endBlock(0.5);
                try p.addBlock(.{ .kind = .rule });
                p.flow.before = 0.5;
            },
            .body => {
                p.page = .{ .background = a.color("bgcolor"), .color = a.color("text"), .link = a.color("link") };
            },
            .title => {
                const end = std.mem.indexOfScalarPos(u8, p.source, p.pos, '<') orelse p.source.len;
                if (p.title.len == 0) {
                    const all = try decode(p.arena, p.source[p.pos..end]);
                    var words = std.mem.tokenizeAny(u8, all, &std.ascii.whitespace);
                    var whole: std.ArrayList(u8) = .empty;
                    while (words.next()) |word| {
                        if (whole.items.len > 0) try whole.append(p.arena, ' ');
                        try whole.appendSlice(p.arena, word);
                    }
                    p.title = whole.items;
                }
                p.pos = end;
            },
            .script, .style => {
                const end: []const u8 = if (tag == .script) "</script" else "</style";
                p.pos = std.ascii.findIgnoreCasePos(p.source, p.pos, end) orelse p.source.len;
            },
            .p, .div, .center, .dt => {
                try p.push(tag);
                s.alignment = if (tag == .center) .center else a.alignment() orelse s.alignment;
            },
            .h1, .h2, .h3, .h4, .h5, .h6 => {
                try p.push(tag);
                s.alignment = a.alignment() orelse s.alignment;
                s.look.bold = true;
                s.look.family = .sans;
                s.look.size = switch (tag) {
                    .h1 => 1.8,
                    .h2 => 1.5,
                    .h3 => 1.3,
                    .h4 => 1.15,
                    .h5 => 1,
                    else => 0.9,
                };
            },
            .blockquote, .dd => {
                try p.push(tag);
                s.indent = @min(s.indent + list_indent, 100);
            },
            .pre => {
                try p.push(tag);
                s.look.family = .mono;
                s.preformatted = true;
                p.first_line = true;
            },
            .ul, .ol, .dl, .dir, .menu => {
                try p.push(tag);
                s.lists +|= 1;
                s.counter = null;
                if (tag != .dl) s.indent = @min(s.indent + list_indent, 100);
                if (tag == .ol) {
                    s.counter = p.counters.items.len;
                    try p.counters.append(p.arena, if (a.get("start")) |v| @as(u32, number(v) orelse 1) -| 1 else 0);
                }
            },
            .li => {
                try p.push(tag);
                var buffer: [16]u8 = undefined;
                const marker = if (s.counter) |n| numbered: {
                    if (a.get("value")) |v| p.counters.items[n] = @as(u32, number(v) orelse 1) -| 1;
                    p.counters.items[n] +|= 1;
                    break :numbered std.fmt.bufPrint(&buffer, "{d}.", .{p.counters.items[n]}) catch unreachable;
                } else "\u{2022}";
                const start = p.text.items.len;
                try p.text.appendSlice(p.arena, marker);
                p.flow.marker = p.runs.items.len;
                try p.addRun(.{ .start = start, .end = p.text.items.len, .look = s.look });
                try p.text.append(p.arena, ' ');
                p.flow.first = p.runs.items.len;
            },
            .table => if (p.tables.items.len < deepest_table) try p.beginTable(a),
            .tr => if (p.tables.items.len > 0) {
                try p.endRow();
                const t = &p.tables.items[p.tables.items.len - 1];
                t.in_row = true;
                t.row_color = a.color("bgcolor");
                t.row_align = a.alignment();
            },
            .td, .th => if (p.tables.items.len > 0) try p.beginCell(a, tag == .th),
            .caption => {},
        }
        switch (tag) {
            .body, .p, .div, .center, .dt, .dd, .blockquote, .pre, .h1, .h2, .h3, .h4, .h5, .h6, .ul, .ol, .dl, .li, .td, .th => {
                s.direction = a.direction() orelse s.direction;
            },
            else => {},
        }
    }

    fn close(p: *Parser, tag: Tag) Error!void {
        switch (tag) {
            .table => if (p.tables.items.len > 0) try p.endTable(),
            .tr => if (p.tables.items.len > 0) try p.endRow(),
            .td, .th => if (p.tables.items.len > 0) try p.endCell(),
            // Many forget which heading it was.
            .h1, .h2, .h3, .h4, .h5, .h6 => _ = try p.endOpen(&.{ .h1, .h2, .h3, .h4, .h5, .h6 }, &.{}),
            .li => _ = try p.endOpen(&.{.li}, &.{ .ul, .ol, .dir, .menu }),
            .p => if (!try p.endOpen(&.{.p}, &.{})) try p.endBlock(0.8),
            else => _ = try p.endOpen(&.{tag}, &.{}),
        }
    }
};

fn fontSize(v: []const u8) ?f32 {
    if (v.len == 0) return null;
    const relative = v[0] == '+' or v[0] == '-';
    const n = std.fmt.parseInt(i32, v, 10) catch return null;
    const sizes = [_]f32{ 0.69, 0.83, 1, 1.2, 1.44, 1.73, 2.07 };
    return sizes[@intCast(std.math.clamp(if (relative) 3 +| n else n, 1, 7) - 1)];
}

fn family(names: []const u8) ?Family {
    var it = std.mem.splitScalar(u8, names, ',');
    while (it.next()) |all| {
        const name = std.mem.trim(u8, all, " '\"");
        const known = [_]struct { []const u8, Family }{
            .{ "helvetica", .sans }, .{ "arial", .sans },   .{ "sans", .sans }, .{ "times", .serif },
            .{ "serif", .serif },    .{ "courier", .mono }, .{ "mono", .mono },
        };
        for (known) |k| if (std.ascii.startsWithIgnoreCase(name, k[0])) return k[1];
    }
    return null;
}

/// The number that this begins with.
fn number(v: []const u8) ?u16 {
    const t = std.mem.trimStart(u8, v, " ");
    var end: usize = 0;
    while (end < t.len and std.ascii.isDigit(t[end])) end += 1;
    if (end == 0) return null;
    return std.fmt.parseInt(u16, t[0..end], 10) catch std.math.maxInt(u16);
}

const Attributes = struct {
    bytes: []const u8 = "",

    /// Null if there is none. Entities are still in it.
    fn get(a: Attributes, wanted: []const u8) ?[]const u8 {
        const b = a.bytes;
        const spaces = &std.ascii.whitespace;
        var i: usize = 0;
        while (i < b.len) {
            i = std.mem.indexOfNonePos(u8, b, i, spaces ++ "/") orelse return null;
            const start = i;
            i = std.mem.indexOfAnyPos(u8, b, i, spaces ++ "=") orelse b.len;
            const name = b[start..i];
            var value: []const u8 = "";
            const equals = std.mem.indexOfNonePos(u8, b, i, spaces) orelse b.len;
            if (equals < b.len and b[equals] == '=') {
                i = std.mem.indexOfNonePos(u8, b, equals + 1, spaces) orelse b.len;
                if (i < b.len and (b[i] == '"' or b[i] == '\'')) {
                    const end = std.mem.indexOfScalarPos(u8, b, i + 1, b[i]) orelse b.len;
                    value = b[i + 1 .. end];
                    i = @min(b.len, end + 1);
                } else {
                    const end = std.mem.indexOfAnyPos(u8, b, i, spaces) orelse b.len;
                    value = b[i..end];
                    i = end;
                }
            }
            if (std.ascii.eqlIgnoreCase(name, wanted)) return value;
            // An equals sign without a name.
            if (i == start) i += 1;
        }
        return null;
    }

    fn color(a: Attributes, name: []const u8) ?Color {
        const v = std.mem.trim(u8, a.get(name) orelse return null, " ");
        var lower: [16]u8 = undefined;
        if (v.len == 0 or v.len > lower.len) return null;
        // Two digits would be an index.
        if (v.len < 3) return null;
        const l = std.ascii.lowerString(&lower, v);
        const more = std.StaticStringMap(Color).initComptime(.{
            .{ "cyan", Color.rgb(0, 0xff, 0xff) }, .{ "magenta", Color.rgb(0xff, 0, 0xff) }, .{ "grey", Color.rgb(0x80, 0x80, 0x80) },
        });
        return more.get(l) orelse Color.parse(l);
    }

    fn alignment(a: Attributes) ?Align {
        const v = a.get("align") orelse return null;
        inline for (.{ "left", "center", "right" }) |name| if (std.ascii.eqlIgnoreCase(v, name)) return @field(Align, name);
        return if (std.ascii.eqlIgnoreCase(v, "middle")) .center else null;
    }

    fn direction(a: Attributes) ?Direction {
        const v = a.get("dir") orelse return null;
        const map = std.StaticStringMap(Direction).initComptime(.{ .{ "ltr", .left_to_right }, .{ "rtl", .right_to_left }, .{ "auto", .automatic } });
        var lower: [4]u8 = undefined;
        return if (v.len > lower.len) null else map.get(std.ascii.lowerString(&lower, v));
    }

    fn length(a: Attributes, name: []const u8) ?Length {
        const v = a.get(name) orelse return null;
        const n = number(v) orelse return null;
        if (n == 0) return null;
        return if (std.mem.endsWith(u8, v, "%")) .{ .percent = @min(n, 100) } else .{ .pixels = n };
    }
};

// Characters

const longest_entity = 10;

/// The text begins with "&". Null if it is just that.
fn entity(text: []const u8) ?struct { code: u21, len: usize } {
    const end = std.mem.indexOfScalar(u8, text[0..@min(text.len, longest_entity + 1)], ';') orelse return null;
    const name = text[1..end];
    if (name.len > 1 and name[0] == '#') {
        const is_hex = name[1] == 'x' or name[1] == 'X';
        const n = std.fmt.parseInt(u32, name[if (is_hex) 2 else 1..], if (is_hex) 16 else 10) catch return null;
        const bad = n == 0 or n > 0x10ffff or (n >= 0xd800 and n < 0xe000);
        return .{ .code = if (bad) 0xfffd else @intCast(n), .len = end + 1 };
    }
    return .{ .code = entities.get(name) orelse return null, .len = end + 1 };
}

/// In attributes.
fn decode(arena: std.mem.Allocator, text: []const u8) Error![]const u8 {
    if (std.mem.indexOfScalar(u8, text, '&') == null) return arena.dupe(u8, text);
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        if (text[i] == '&') if (entity(text[i..])) |e| {
            var bytes: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(e.code, &bytes) catch unreachable;
            try out.appendSlice(arena, bytes[0..n]);
            i += e.len;
            continue;
        };
        try out.append(arena, text[i]);
        i += 1;
    }
    return out.items;
}

const latin = "nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute " ++
    "micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig " ++
    "Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash " ++
    "Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute " ++
    "ecirc euml igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute " ++
    "ucirc uuml yacute thorn yuml";

const entities: std.StaticStringMap(u21) = .initComptime(list: {
    @setEvalBranchQuota(20000);
    const Entry = struct { []const u8, u21 };
    var all: [96]Entry = undefined;
    var it = std.mem.tokenizeScalar(u8, latin, ' ');
    var n: usize = 0;
    while (it.next()) |name| : (n += 1) all[n] = .{ name, 0xa0 + n };
    std.debug.assert(n == all.len);
    break :list all ++ [_]Entry{
        .{ "amp", '&' },      .{ "lt", '<' },       .{ "gt", '>' },        .{ "quot", '"' },      .{ "apos", '\'' },
        .{ "euro", 0x20ac },  .{ "bull", 0x2022 },  .{ "trade", 0x2122 },  .{ "permil", 0x2030 }, .{ "premil", 0x2030 },
        .{ "Yuml", 0x178 },   .{ "ndash", 0x2013 }, .{ "mdash", 0x2014 },  .{ "lsquo", 0x2018 },  .{ "rsquo", 0x2019 },
        .{ "ldquo", 0x201c }, .{ "rdquo", 0x201d }, .{ "hellip", 0x2026 }, .{ "larr", 0x2190 },   .{ "uarr", 0x2191 },
        .{ "rarr", 0x2192 },  .{ "darr", 0x2193 },
    };
});

/// Copies what it needs.
pub fn parse(gpa: std.mem.Allocator, source: []const u8) Error!Document {
    var d: Document = .{ .arena = .init(gpa) };
    errdefer d.deinit();
    // Not d.arena.allocator() after it moves.
    var p: Parser = .{ .arena = d.arena.allocator(), .source = source };
    try p.parse();
    d.text = p.text.items;
    d.title = p.title;
    d.blocks = p.flow.blocks.items;
    d.runs = p.runs.items;
    d.links = p.links.items;
    d.images = p.images.items;
    d.targets = p.targets.items;
    d.background = p.page.background;
    d.color = p.page.color;
    d.link_color = p.page.link;
    return d;
}

const testing = std.testing;

fn expectParsed(expected: []const u8, source: []const u8) !void {
    var d = try parse(testing.allocator, source);
    defer d.deinit();
    try testing.expectEqualStrings(expected, d.text);
}

test "text, spaces and entities" {
    try expectParsed("a b c\n", "  a\n b <b> c</b>");
    try expectParsed("a\u{a0}\u{a0}b <x & y; \u{e9}\u{e9}A\u{20ac}&nothing;\n", "a&nbsp;&nbsp;b &lt;x & y; &eacute;\xe9&#65;&#x20AC;&nothing;");
    try expectParsed("1 < 2\n", "1 < 2<!-- not > this --><unknown attr='>'>");
    try expectParsed("a\n  b\nc       d\n", "<pre>\na\n  b\nc\td</pre>");
    try expectParsed("it's fine\n", "<p title=it's>it's fine");
    try expectParsed("x\n", "<title>T</title><style>p > a {}</style><script>if (a<b) </script >x");
    try expectParsed("\u{fffd}\n", "&#xd800;");
}

test "blocks, lists and tables" {
    try expectParsed("Head\nOne\nTwo\n\n", "<h1>Head</h2><p>One<p>Two</p><hr>");
    try expectParsed("\u{2022} a\n1. b\n2. c\n\u{2022} d\n", "<ul><li>a<ol><li>b<li>c</ol><li>d</ul>");
    var d = try parse(testing.allocator,
        \\<TABLE BORDER=1><TR><TH>a<TH COLSPAN=2>b<TR BGCOLOR=red><TD>c<b><TD>d<table><tr><td>e</table>f</b></TABLE>g<a href="x?a&amp;b" name='n'>h</a>
    );
    defer d.deinit();
    try testing.expectEqual(2, d.blocks.len);
    const t = d.blocks[0].kind.table;
    try testing.expectEqual(3, t.columns);
    try testing.expectEqual(2, t.rows.len);
    try testing.expectEqual(3, t.rows[1].cells[1].blocks.len);
    try testing.expectEqual(Color.rgb(255, 0, 0), t.rows[1].color);
    try testing.expectEqualStrings("x?a&b", d.links[0]);
    try testing.expectEqualStrings("h\n", d.text[d.find("n").?..]);
    // A bold cell does not make the others bold.
    const last = d.runs[d.blocks[1].kind.text.first];
    try testing.expect(!last.look.bold);
}

test "bad HTML" {
    var prng: std.Random.DefaultPrng = .init(11);
    const random = prng.random();
    const parts = [_][]const u8{
        "<table>",  "</table>",   "<tr>",  "<td colspan=99999>", "<td>", "</td>",    "</tr>",                                    "<ul>",        "</ul>", "<ol start=4294967295>", "<li>",    "<p>",      "</p>",      "<b>",               "</b>",        "<pre>", "</pre>",
        "<a href=", "<a name=x>", "</a>",  "text",               " ",    "&",        "&#",                                       "&#99999999;", "&amp;", "<",                     ">",       "\"",       "'",         "=",                 "<img src=a>", "<img>", "<hr>",
        "<br>",     "<h1>",       "</h3>", "<!--",               "-->",  "<dl><dd>", "<font size=+99999999999 color=#12 face=>", "\xe2\x82",    "\n",    "\t",                    "<title>", "<script>", "</script>", "<div align=right>", "</div>",      "/",
    };
    for (0..3000) |_| {
        var source: std.ArrayList(u8) = .empty;
        defer source.deinit(testing.allocator);
        for (0..random.uintLessThan(usize, 60)) |_| try source.appendSlice(testing.allocator, parts[random.uintLessThan(usize, parts.len)]);
        var d = try parse(testing.allocator, source.items);
        defer d.deinit();
        try testing.expect(std.unicode.utf8ValidateSlice(d.text));
        // All runs in order, inside of the text.
        var at: usize = 0;
        for (d.runs) |r| {
            try testing.expect(r.start >= at and r.end >= r.start and r.end <= d.text.len);
            at = r.end;
        }
    }
}

test "a page full of open tags does not take forever" {
    for ([_][]const u8{ "<b>", "<a x=\"", "<table><tr><td>", "</i>", "<ul><li>", "<!", "&", "<td>", "<p>", "<h1></b>" }) |part| {
        var source: std.ArrayList(u8) = .empty;
        defer source.deinit(testing.allocator);
        for (0..20000) |_| try source.appendSlice(testing.allocator, part);
        var d = try parse(testing.allocator, source.items);
        d.deinit();
    }
}
