//! From the zninepatch project, see nine_patch_scale.LICENSE. Unlike there, tiles
//! repeat, by the rules of its design for tiling (2026-10-17). That design's
//! version marker is not here, so all images are still accepted.

const std = @import("std");
const Allocator = std.mem.Allocator;
const testing = std.testing;

/// Kind of nine-patch region.
pub const PieceKind = enum {
    fixed, // Fixed size — copied as-is (non-corner color).
    tile, // Tiled repeatedly to fill space (black border pixel).
    stretch, // Stretched to fill space (transparent border pixel).
};

/// Width and height in pixels.
pub const WideHigh = struct {
    wide: u32,
    high: u32,

    pub fn init(wide: u32, high: u32) WideHigh {
        return .{
            .wide = wide,
            .high = high,
        };
    }
};

/// A single piece along one axis of the nine-patch grid.
pub const Piece = struct {
    kind: PieceKind,
    /// Starting position in source pixels (relative to content area at offset 1).
    pos_px: u32,
    /// Span length in pixels along this axis.
    len_px: u32,

    pub fn init(kind: PieceKind, pos_px: u32, len_px: u32) Piece {
        return .{
            .kind = kind,
            .pos_px = pos_px,
            .len_px = len_px,
        };
    }
};

/// Parse a single axis (row or column) of border pixels into pieces.
///
/// `border_data` is RGBA pixel data for the border strip:
///   - bytes 0..3  = corner color (discarded — used separately for classification).
///   - bytes 4..N-5 = interior border pixels, one per source column/row.
///
/// The last 4 bytes are also discarded (matching JS `data.length - 4` bound).
fn matchKind(rgba: [4]u8, fixed_rgba: [4]u8, tile_rgba: [4]u8) PieceKind {
    if (std.mem.eql(u8, &rgba, &fixed_rgba)) return .fixed;
    if (std.mem.eql(u8, &rgba, &tile_rgba)) return .tile;
    return .stretch;
}

pub fn parsePieces(
    allocator: Allocator,
    border_data: []const u8,
    fixed_rgba: [4]u8,
    tile_rgba: [4]u8,
) ![]Piece {
    var pieces: std.ArrayList(Piece) = .empty;
    defer pieces.deinit(allocator);

    // Interior pixels start at byte offset 4 and we skip the last pixel too.
    const interior_start: usize = 4;
    const interior_end: usize = border_data.len - 4;
    if (interior_start >= interior_end) return allocator.dupe(Piece, &.{});

    const first_rgba: [4]u8 = border_data[interior_start..][0..4].*;
    var cur_kind = matchKind(first_rgba, fixed_rgba, tile_rgba);
    var temp_pos_px: u32 = 1; // Position relative to content area (border is at offset 0).

    var i: usize = interior_start + 4;
    while (i < interior_end) : (i += 4) {
        const rgba: [4]u8 = border_data[i..][0..4].*;
        const temp_kind = matchKind(rgba, fixed_rgba, tile_rgba);

        if (cur_kind != temp_kind) {
            const temp_width_px: u32 = @intCast(i / 4 - temp_pos_px);
            try pieces.append(allocator, Piece.init(cur_kind, temp_pos_px, temp_width_px));

            cur_kind = temp_kind;
            temp_pos_px = @intCast(i / 4);
        }
    }

    // Push final piece.
    const final_width_px: u32 = @intCast(i / 4 - temp_pos_px);
    try pieces.append(allocator, Piece.init(cur_kind, temp_pos_px, final_width_px));

    return try pieces.toOwnedSlice(allocator);
}

/// Parse horizontal and vertical pieces from the full source image data.
pub fn parseAll(
    allocator: Allocator,
    src_rgba: []const u8,
    src_size: WideHigh, // Full image dimensions including 1px border on each side.
) !struct { h_pieces: []Piece, v_pieces: []Piece } {
    if (src_size.wide < 3 or src_size.high < 3) {
        return error.InvalidNinePatch;
    }

    // Extract the top border row (y = 0).
    const top_row_data = src_rgba[0 .. src_size.wide * 4];

    // Corner colors for classification.
    const fixed_rgba: [4]u8 = top_row_data[0..4].*; // Top-left corner.
    const tile_rgba: [4]u8 = top_row_data[(src_size.wide - 1) * 4 ..][0..4].*; // Top-right corner.

    const h_pieces = try parsePieces(allocator, top_row_data, fixed_rgba, tile_rgba);
    errdefer allocator.free(h_pieces);

    // Extract the left border column (x = 0), one pixel per row.
    var left_col: std.ArrayListUnmanaged(u8) = .empty;
    defer left_col.deinit(allocator);

    const src_w_usize: usize = @intCast(src_size.wide);
    for (0..src_size.high) |row| {
        const offset: usize = row * src_w_usize * 4; // First pixel of each row.
        try left_col.appendSlice(allocator, src_rgba[offset..][0..4]);
    }

    const v_pieces = try parsePieces(allocator, left_col.items, fixed_rgba, tile_rgba);

    return .{
        .h_pieces = h_pieces,
        .v_pieces = v_pieces,
    };
}

/// A scaled RGBA image plus its true dimensions.
///
/// The size is returned because it is NOT always what the caller asked for:
/// downscaling inflates the target to preserve aspect ratio, and an axis with
/// only `fixed` pieces cannot grow past its native size at all. Returning a bare
/// buffer hid this and made callers shear the pixels.
pub const Image = struct {
    px: []u8,
    size: WideHigh,
};

/// Destination pixel span allocated to one source piece along one axis.
const Span = struct {
    start: u32,
    len: u32,
};

/// Lay pieces out into destination spans along one axis.
///
/// `fixed` pieces keep their native length. `stretch` pieces share the
/// remaining space, split equally. Rounding error is carried across the axis so
/// the spans tile the destination exactly: no gaps, no overflow.
///
/// `tile` pieces are one period long and never resampled. They grow only if
/// nothing stretches: all of them by the same number of whole repeats, and the
/// last one also by what is left, so its final repeat may be cut off.
fn layoutAxis(
    allocator: Allocator,
    pieces: []const Piece,
    dest_len: u32,
    native_total: u32,
    stretch_count: usize,
) !struct { spans: []Span, total: u32 } {
    const spans = try allocator.alloc(Span, pieces.len);
    errdefer allocator.free(spans);

    if (stretch_count == 0) return .{ .spans = spans, .total = repeatTiles(pieces, spans, dest_len, native_total) };

    // Saturating: if the native pieces already exceed the target there is no
    // room left to stretch into.
    const slack: u32 = dest_len -| native_total;
    const share: f64 = @as(f64, @floatFromInt(slack)) / @as(f64, @floatFromInt(stretch_count));

    var cursor: f64 = 0;
    for (pieces, spans) |piece, *span| {
        const want: f64 = if (piece.kind == .stretch)
            share
        else
            @as(f64, @floatFromInt(piece.len_px));

        const start: u32 = @intFromFloat(@round(cursor));
        cursor += want;
        const end: u32 = @intFromFloat(@round(cursor));
        span.* = .{ .start = start, .len = if (start < end) end - start else 0 };
    }

    return .{ .spans = spans, .total = @intFromFloat(@round(cursor)) };
}

fn repeatTiles(pieces: []const Piece, spans: []Span, dest_len: u32, native_total: u32) u32 {
    var period: u32 = 0;
    var last_tile: usize = 0;
    for (pieces, 0..) |piece, i| if (piece.kind == .tile) {
        period += piece.len_px;
        last_tile = i;
    };
    const slack: u32 = if (period == 0) 0 else dest_len -| native_total;
    const repeats: u32 = if (period == 0) 0 else slack / period;

    var cursor: u32 = 0;
    for (pieces, spans, 0..) |piece, *span, i| {
        var len = piece.len_px;
        if (piece.kind == .tile) {
            len += repeats * piece.len_px;
            if (i == last_tile) len += slack % period;
        }
        span.* = .{ .start = cursor, .len = len };
        cursor += len;
    }
    return cursor;
}

fn hasTile(pieces: []const Piece) bool {
    for (pieces) |piece| if (piece.kind == .tile) return true;
    return false;
}

/// Source coordinate, relative to the cell and in `[0, cell_len - 1]`, for dest
/// index `i` inside a span of `span_len` pixels.
///
/// Interpolating pieces map the span ends onto the cell ends, so the source is
/// stretched smoothly across the span. Non-interpolating pieces keep the old
/// repeat behaviour (`i % cell_len`).
fn srcCoord(span_len: usize, cell_len: usize, i: usize, interpolate: bool) f32 {
    if (cell_len == 0) return 0.0;
    if (!interpolate) return @floatFromInt(i % cell_len);
    if (span_len <= 1) return 0.0;

    const t: f32 = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(span_len - 1));
    const extent: f32 = @floatFromInt(cell_len - 1);
    return t * extent;
}

inline fn pixelAt(src: []const u8, stride: usize, x: usize, y: usize) [4]u8 {
    const off = (y * stride + x) * 4;
    return src[off..][0..4].*;
}

/// Bilinear sample of a source cell at relative float coordinates.
///
/// `rx`/`ry` are in cell-relative pixel units (0 = first pixel of the cell).
/// Sampling is clamped to the cell so it can never read into the nine-patch
/// border or past the buffer.
fn sampleBilinear(
    src: []const u8,
    stride: usize,
    cell_x: usize,
    cell_y: usize,
    cell_w: usize,
    cell_h: usize,
    rx: f32,
    ry: f32,
    out: *[4]u8,
) void {
    if (cell_w == 0 or cell_h == 0) {
        out.* = .{ 0, 0, 0, 0 };
        return;
    }

    const max_x: f32 = @floatFromInt(cell_w - 1);
    const max_y: f32 = @floatFromInt(cell_h - 1);
    const cx: f32 = @min(@max(rx, 0.0), max_x);
    const cy: f32 = @min(@max(ry, 0.0), max_y);

    const x0: usize = @intFromFloat(@floor(cx));
    const y0: usize = @intFromFloat(@floor(cy));
    const x1: usize = @min(x0 + 1, cell_w - 1);
    const y1: usize = @min(y0 + 1, cell_h - 1);
    const tx: f32 = cx - @floor(cx);
    const ty: f32 = cy - @floor(cy);

    const p00 = pixelAt(src, stride, cell_x + x0, cell_y + y0);
    const p10 = pixelAt(src, stride, cell_x + x1, cell_y + y0);
    const p01 = pixelAt(src, stride, cell_x + x0, cell_y + y1);
    const p11 = pixelAt(src, stride, cell_x + x1, cell_y + y1);

    for (0..4) |c| {
        const a: f32 = @floatFromInt(p00[c]);
        const b: f32 = @floatFromInt(p10[c]);
        const d: f32 = @floatFromInt(p01[c]);
        const e: f32 = @floatFromInt(p11[c]);

        const top: f32 = a + (b - a) * tx;
        const bot: f32 = d + (e - d) * tx;
        const val: f32 = top + (bot - top) * ty;
        out[c] = @intFromFloat(@round(@min(@max(val, 0.0), 255.0)));
    }
}

/// Scale a nine-patch image buffer to the target dimensions.
///
/// The source is expected in RGBA format with a 1px border on all sides
/// encoding stretch regions. Content area starts at offset (1, 1) and has
/// dimensions `(src_size.wide - 2) x (src_size.high - 2)`.
///
/// Returns an `Image` whose `size` is authoritative -- see `Image`.
pub fn scale(
    allocator: Allocator,
    src_rgba: []const u8,
    src_size: WideHigh, // Full image dimensions including border.
    dest_size: WideHigh,
) !Image {
    const content_w = src_size.wide - 2;
    const content_h = src_size.high - 2;

    const parsed = try parseAll(allocator, src_rgba, src_size);
    defer {
        allocator.free(parsed.h_pieces);
        allocator.free(parsed.v_pieces);
    }

    // Handle down-scale ratio (matching JS logic). Not with tiles: those lose
    // repeats instead, so that the texture never shrinks. Such an axis is only
    // larger than asked if not even one repeat of each fits.
    var dest_w = dest_size.wide;
    var dest_h = dest_size.high;
    const tiled = hasTile(parsed.h_pieces) or hasTile(parsed.v_pieces);
    if (!tiled and (dest_size.wide < content_w or dest_size.high < content_h)) {
        const ratio_x: f64 = @as(f64, @floatFromInt(content_w)) /
            @as(f64, @floatFromInt(dest_size.wide));
        const ratio_y: f64 = @as(f64, @floatFromInt(content_h)) /
            @as(f64, @floatFromInt(dest_size.high));
        const ratio = if (ratio_x < ratio_y) ratio_y else ratio_x;
        dest_w = @intFromFloat(@ceil(@as(f64, @floatFromInt(dest_size.wide)) * ratio));
        dest_h = @intFromFloat(@ceil(@as(f64, @floatFromInt(dest_size.high)) * ratio));
    }

    // Fixed pieces and one repeat of each tile are always there; the rest of the
    // space goes to stretch pieces, or else to more repeats.
    var native_w: u32 = 0;
    var stretch_w: usize = 0;
    for (parsed.h_pieces) |piece| {
        if (piece.kind == .stretch) {
            stretch_w += 1;
        } else {
            native_w += piece.len_px;
        }
    }

    var native_h: u32 = 0;
    var stretch_h: usize = 0;
    for (parsed.v_pieces) |piece| {
        if (piece.kind == .stretch) {
            stretch_h += 1;
        } else {
            native_h += piece.len_px;
        }
    }

    const h = try layoutAxis(allocator, parsed.h_pieces, dest_w, native_w, stretch_w);
    defer allocator.free(h.spans);
    const v = try layoutAxis(allocator, parsed.v_pieces, dest_h, native_h, stretch_h);
    defer allocator.free(v.spans);

    const wide: usize = h.total;
    const high: usize = v.total;

    const dest_buf = try allocator.alloc(u8, wide * high * 4);
    errdefer allocator.free(dest_buf);
    @memset(dest_buf, 0);

    const src_stride: usize = @intCast(src_size.wide);
    for (v.spans, parsed.v_pieces) |v_span, v_piece| {
        const cell_y: usize = @intCast(v_piece.pos_px);
        const cell_h: usize = @intCast(v_piece.len_px);
        const interp_y = v_piece.kind == .stretch;

        var fy: usize = 0;
        while (fy < v_span.len) : (fy += 1) {
            const ry = srcCoord(v_span.len, cell_h, fy, interp_y);

            for (h.spans, parsed.h_pieces) |h_span, h_piece| {
                const cell_x: usize = @intCast(h_piece.pos_px);
                const cell_w: usize = @intCast(h_piece.len_px);
                const interp_x = h_piece.kind == .stretch;

                var fx: usize = 0;
                while (fx < h_span.len) : (fx += 1) {
                    const rx = srcCoord(h_span.len, cell_w, fx, interp_x);

                    const dst_offset = ((v_span.start + fy) * wide + (h_span.start + fx)) * 4;
                    sampleBilinear(
                        src_rgba,
                        src_stride,
                        cell_x,
                        cell_y,
                        cell_w,
                        cell_h,
                        rx,
                        ry,
                        dest_buf[dst_offset..][0..4],
                    );
                }
            }
        }
    }

    return .{ .px = dest_buf, .size = WideHigh.init(@intCast(wide), @intCast(high)) };
}

test "parsePieces with synthetic border" {
    // Build a 7-pixel-wide top row (5 interior pixels between corners).
    // Layout: [fixed_corner] [tile x2] [stretch x1] [unique x1 = stretch] [tile_corner]
    const rgba = [_][4]u8{
        .{ 100, 100, 200, 255 }, // Corner (fixed color) — index 0.
        .{ 0, 0, 0, 255 }, // Tile pixel at pos 1.
        .{ 0, 0, 0, 255 }, // Tile pixel at pos 2.
        .{ 255, 255, 255, 0 }, // Stretch (transparent) at pos 3.
        .{ 255, 255, 255, 255 }, // Unique color → stretch at pos 4.
        .{ 0, 0, 0, 255 }, // Tile pixel at pos 5.
        .{ 0, 0, 0, 255 }, // Corner (tile color) — last pixel.
    };

    const border_data: []const u8 = @ptrCast(&rgba);

    const fixed_rgba: [4]u8 = rgba[0]; // { 100, 100, 200, 255 }
    const tile_rgba: [4]u8 = rgba[6]; // { 0, 0, 0, 255 }

    const pieces = try parsePieces(std.testing.allocator, border_data, fixed_rgba, tile_rgba);
    defer std.testing.allocator.free(pieces);

    // Expected (interior pixels at positions 1..5):
    // pos 1-2: black -> tile (width 2)
    // pos 3-4: not matching either corner -> stretch (width 2)
    // pos 5: black -> tile (width 1)
    try testing.expectEqual(@as(usize, 3), pieces.len);

    try testing.expectEqual(PieceKind.tile, pieces[0].kind);
    try testing.expectEqual(@as(u32, 1), pieces[0].pos_px);
    try testing.expectEqual(@as(u32, 2), pieces[0].len_px);

    try testing.expectEqual(PieceKind.stretch, pieces[1].kind);
    try testing.expectEqual(@as(u32, 3), pieces[1].pos_px);
    try testing.expectEqual(@as(u32, 2), pieces[1].len_px);

    try testing.expectEqual(PieceKind.tile, pieces[2].kind);
    try testing.expectEqual(@as(u32, 5), pieces[2].pos_px);
    try testing.expectEqual(@as(u32, 1), pieces[2].len_px);
}

const BorderKind = enum { fixed, tile, stretch };

fn borderColor(kind: BorderKind) [4]u8 {
    return switch (kind) {
        .fixed => .{ 255, 0, 0, 255 },
        .tile => .{ 0, 0, 0, 255 },
        .stretch => .{ 0, 255, 0, 255 },
    };
}

fn contentColor(col: usize, row: usize) [4]u8 {
    return .{
        @intCast((col * 7) % 251),
        @intCast((row * 11) % 251),
        42,
        255,
    };
}

/// Build a synthetic nine-patch: content + 1px border on all sides.
/// `h_border[i]` paints top-row content column i; `v_border[i]` left-column row i.
fn makeSrc(
    allocator: Allocator,
    content_w: u32,
    content_h: u32,
    h_border: []const BorderKind,
    v_border: []const BorderKind,
) ![]u8 {
    try testing.expectEqual(@as(usize, content_w), h_border.len);
    try testing.expectEqual(@as(usize, content_h), v_border.len);

    const w: usize = content_w + 2;
    const h: usize = content_h + 2;
    const px = try allocator.alloc(u8, w * h * 4);
    errdefer allocator.free(px);

    for (0..h) |row| {
        for (0..w) |col| {
            const off = (row * w + col) * 4;
            const is_top = row == 0;
            const is_bottom = row == h - 1;
            const is_left = col == 0;
            const is_right = col == w - 1;

            const c: [4]u8 = if (is_top and is_left)
                borderColor(.fixed)
            else if (is_top and is_right)
                borderColor(.tile)
            else if (is_top)
                borderColor(h_border[col - 1])
            else if (is_left and !is_bottom)
                borderColor(v_border[row - 1])
            else if (is_bottom or is_right)
                borderColor(.tile) // parser ignores these; painted for realism
            else
                contentColor(col, row);
            @memcpy(px[off..][0..4], &c);
        }
    }
    return px;
}

fn kinds(allocator: Allocator, n: usize, k: BorderKind) ![]BorderKind {
    const list = try allocator.alloc(BorderKind, n);
    @memset(list, k);
    return list;
}

/// Convenience wrapper for a patch whose whole border is one kind per axis.
/// Frees its scratch border arrays before returning the image buffer.
fn makeUniformSrc(
    allocator: Allocator,
    content_w: u32,
    content_h: u32,
    h_kind: BorderKind,
    v_kind: BorderKind,
) ![]u8 {
    const hb = try kinds(allocator, content_w, h_kind);
    defer allocator.free(hb);
    const vb = try kinds(allocator, content_h, v_kind);
    defer allocator.free(vb);
    return makeSrc(allocator, content_w, content_h, hb, vb);
}

test "scale: stretch regions grow and the reported size is authoritative" {
    const content: u32 = 4;
    const src = try makeUniformSrc(testing.allocator, content, content, .stretch, .stretch);
    defer testing.allocator.free(src);

    const img = try scale(testing.allocator, src, WideHigh.init(content + 2, content + 2), WideHigh.init(12, 12));
    defer testing.allocator.free(img.px);

    try testing.expectEqual(@as(u32, 12), img.size.wide);
    try testing.expectEqual(@as(u32, 12), img.size.high);
    // The contract that was broken: buffer length must match the REPORTED size.
    try testing.expectEqual(@as(usize, 12) * 12 * 4, img.px.len);
}

test "scale: tiles repeat, the last one is cut off" {
    const content: u32 = 4;
    const src = try makeUniformSrc(testing.allocator, content, content, .tile, .tile);
    defer testing.allocator.free(src);

    const img = try scale(testing.allocator, src, WideHigh.init(content + 2, content + 2), WideHigh.init(101, 50));
    defer testing.allocator.free(img.px);

    try testing.expectEqual(WideHigh.init(101, 50), img.size);
    for (0..50) |y| for (0..101) |x| {
        const expected = contentColor(x % content + 1, y % content + 1);
        try testing.expectEqualSlices(u8, &expected, img.px[(y * 101 + x) * 4 ..][0..4]);
    };
}

test "scale: tiles between fixed ends, several of them" {
    // 1 fixed, 2 tile, 1 fixed, 3 tile, 1 fixed.
    const h_border = [_]BorderKind{ .fixed, .tile, .tile, .fixed, .tile, .tile, .tile, .fixed };
    const v_border = [_]BorderKind{.fixed};
    const src = try makeSrc(testing.allocator, 8, 1, &h_border, &v_border);
    defer testing.allocator.free(src);
    const cases = [_]struct { wide: u32, columns: []const u8 }{
        .{ .wide = 8, .columns = "01234567" },
        // One more repeat of each.
        .{ .wide = 13, .columns = "0121234564567" },
        // What is left goes to the last one.
        .{ .wide = 15, .columns = "012123456456457" },
        // Less than one repeat of each is not possible.
        .{ .wide = 5, .columns = "01234567" },
    };
    for (cases) |case| {
        const img = try scale(testing.allocator, src, WideHigh.init(10, 3), WideHigh.init(case.wide, 1));
        defer testing.allocator.free(img.px);
        try testing.expectEqual(case.columns.len, img.size.wide);
        for (case.columns, 0..) |column, x| {
            const expected = contentColor(column - '0' + 1, 1);
            try testing.expectEqualSlices(u8, &expected, img.px[x * 4 ..][0..4]);
        }
    }
}

test "scale: a tile keeps its texture when the other axis is too small" {
    const h_border = [_]BorderKind{ .tile, .tile };
    const v_border = [_]BorderKind{ .fixed, .fixed, .fixed, .fixed };
    const src = try makeSrc(testing.allocator, 2, 4, &h_border, &v_border);
    defer testing.allocator.free(src);
    const img = try scale(testing.allocator, src, WideHigh.init(4, 6), WideHigh.init(9, 2));
    defer testing.allocator.free(img.px);
    try testing.expectEqual(WideHigh.init(9, 4), img.size);
}

test "scale: mixed fixed + tile + stretch accounts exactly" {
    // content 8 wide: 2 fixed + 2 tile + 4 stretch.
    const h_border = [_]BorderKind{
        .fixed, .fixed, .tile, .tile, .stretch, .stretch, .stretch, .stretch,
    };
    const v_border = [_]BorderKind{
        .stretch, .stretch, .stretch, .stretch, .fixed, .fixed, .tile, .tile,
    };
    const content: u32 = 8;

    const src = try makeSrc(testing.allocator, content, content, &h_border, &v_border);
    defer testing.allocator.free(src);

    const img = try scale(testing.allocator, src, WideHigh.init(content + 2, content + 2), WideHigh.init(20, 20));
    defer testing.allocator.free(img.px);

    // native = 2 fixed + 2 tile = 4; slack = 20 - 4 = 16 into 1 stretch piece = 16.
    // total = 4 + 16 = 20.
    try testing.expectEqual(@as(u32, 20), img.size.wide);
    try testing.expectEqual(@as(u32, 20), img.size.high);
    try testing.expectEqual(@as(usize, 20) * 20 * 4, img.px.len);

    // The fixed cap must still be byte-identical to its source pixels at (1,1).
    const want_tl = contentColor(1, 1);
    const got_tl = img.px[0..4].*;
    try testing.expectEqualStrings(&want_tl, &got_tl);
}

test "scale: downscale inflates to preserve aspect ratio" {
    const content_w: u32 = 20;
    const content_h: u32 = 10;
    const src = try makeUniformSrc(testing.allocator, content_w, content_h, .stretch, .stretch);
    defer testing.allocator.free(src);

    // Asked 10x5; content is 20x10 so ratio = max(2, 2) = 2 -> 20x10.
    const img = try scale(testing.allocator, src, WideHigh.init(content_w + 2, content_h + 2), WideHigh.init(10, 5));
    defer testing.allocator.free(img.px);

    try testing.expectEqual(@as(u32, 20), img.size.wide);
    try testing.expectEqual(@as(u32, 10), img.size.high);
    try testing.expectEqual(@as(usize, 20) * 10 * 4, img.px.len);
}

test "scale: fractional stretch share leaves no gaps" {
    // 3 stretch pieces into 10px -> 3.33 each; carry must still total exactly 10.
    const h_border = [_]BorderKind{ .stretch, .stretch, .stretch };
    const content: u32 = 3;
    const v_border = try kinds(testing.allocator, content, .stretch);
    defer testing.allocator.free(v_border);

    const src = try makeSrc(testing.allocator, content, content, &h_border, v_border);
    defer testing.allocator.free(src);

    const img = try scale(testing.allocator, src, WideHigh.init(content + 2, content + 2), WideHigh.init(10, 10));
    defer testing.allocator.free(img.px);

    try testing.expectEqual(@as(u32, 10), img.size.wide);
    try testing.expectEqual(@as(u32, 10), img.size.high);
    try testing.expectEqual(@as(usize, 10) * 10 * 4, img.px.len);

    // No untouched (all-zero) pixels anywhere -- proves no gaps.
    var blank: usize = 0;
    for (0..100) |i| {
        const p = img.px[i * 4 ..][0..4].*;
        if (p[0] == 0 and p[1] == 0 and p[2] == 0 and p[3] == 0) blank += 1;
    }
    try testing.expectEqual(@as(usize, 0), blank);
}

inline fn setPx(buf: []u8, stride: usize, x: usize, y: usize, c: [4]u8) void {
    @memcpy(buf[(y * stride + x) * 4 ..][0..4], &c);
}

test "scale: stretch interpolates instead of repeating" {
    // 4x4 full image -> 2x2 content, all borders stretch.
    const w: usize = 4;
    const src = try testing.allocator.alloc(u8, w * w * 4);
    defer testing.allocator.free(src);

    const stretch_c = [4]u8{ 0, 255, 0, 255 };
    setPx(src, w, 0, 0, .{ 255, 0, 0, 255 }); // fixed corner
    setPx(src, w, 3, 0, .{ 0, 0, 0, 255 }); // tile corner
    setPx(src, w, 1, 0, stretch_c);
    setPx(src, w, 2, 0, stretch_c);
    setPx(src, w, 0, 1, stretch_c);
    setPx(src, w, 0, 2, stretch_c);

    // Content red channel: 0 / 100 top row, 200 / 255 bottom row.
    setPx(src, w, 1, 1, .{ 0, 10, 20, 255 });
    setPx(src, w, 2, 1, .{ 100, 10, 20, 255 });
    setPx(src, w, 1, 2, .{ 200, 10, 20, 255 });
    setPx(src, w, 2, 2, .{ 255, 10, 20, 255 });

    const img = try scale(testing.allocator, src, WideHigh.init(4, 4), WideHigh.init(3, 3));
    defer testing.allocator.free(img.px);

    try testing.expectEqual(@as(u32, 3), img.size.wide);
    try testing.expectEqual(@as(u32, 3), img.size.high);

    // Endpoints land exactly on the source corners; the middle is interpolated.
    try testing.expectEqual(@as(u8, 0), img.px[(0 * 3 + 0) * 4]);
    try testing.expectEqual(@as(u8, 50), img.px[(0 * 3 + 1) * 4]);
    try testing.expectEqual(@as(u8, 100), img.px[(0 * 3 + 2) * 4]);
    try testing.expectEqual(@as(u8, 100), img.px[(1 * 3 + 0) * 4]);
    try testing.expectEqual(@as(u8, 139), img.px[(1 * 3 + 1) * 4]); // (0+100+200+255)/4
    try testing.expectEqual(@as(u8, 255), img.px[(2 * 3 + 2) * 4]);
}

test "scale: fixed and tile regions stay exact, never interpolated" {
    const w: usize = 6;
    const src = try testing.allocator.alloc(u8, w * w * 4);
    defer testing.allocator.free(src);

    const fixed_c = [4]u8{ 255, 0, 0, 255 };
    const tile_c = [4]u8{ 0, 0, 0, 255 };
    const stretch_c = [4]u8{ 0, 255, 0, 255 };

    setPx(src, w, 0, 0, fixed_c);
    setPx(src, w, w - 1, 0, tile_c);
    // top border: fixed, fixed, stretch, stretch, tile, tile
    setPx(src, w, 1, 0, fixed_c);
    setPx(src, w, 2, 0, fixed_c);
    setPx(src, w, 3, 0, stretch_c);
    setPx(src, w, 4, 0, stretch_c);
    setPx(src, w, 5, 0, tile_c);
    // left border: same kinds down the rows
    setPx(src, w, 0, 1, fixed_c);
    setPx(src, w, 0, 2, fixed_c);
    setPx(src, w, 0, 3, stretch_c);
    setPx(src, w, 0, 4, stretch_c);
    setPx(src, w, 0, 5, tile_c);

    for (1..w - 1) |row| {
        for (1..w - 1) |col| {
            setPx(src, w, col, row, contentColor(col, row));
        }
    }

    const img = try scale(testing.allocator, src, WideHigh.init(@intCast(w), @intCast(w)), WideHigh.init(12, 12));
    defer testing.allocator.free(img.px);

    // native = 2 fixed + 2 tile = 4; slack = 8 into 1 stretch piece -> total 12.
    try testing.expectEqual(@as(u32, 12), img.size.wide);
    try testing.expectEqual(@as(u32, 12), img.size.high);

    // Top-left fixed corner must be a byte-exact copy of source (1,1).
    const want = contentColor(1, 1);
    try testing.expectEqualStrings(&want, img.px[0..4]);
}
