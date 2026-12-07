//! The screen: two bit planes of SUPER-CHIP's 128x64 hires pixels, the lores
//! and hires modes, and what the drawing, scrolling and clearing instructions
//! do to them. It knows nothing of memory or registers: the machine hands it
//! a sprite's bytes and the quirk settings, and puts what `draw` returns in
//! VF. Frontends read the picture from it, through `Machine.display`.
//!
//! This file is itself the `Display` struct (Zig's file-as-struct
//! convention): the fields declared below are the screen's fields.

const std = @import("std");
const Quirks = @import("quirks.zig").Quirks;

const Display = @This();

/// The screen's width in hires pixels, SUPER-CHIP's 128: the width of each
/// plane. CHIP-8's lores picture fills it too, each of its pixels a 2x2 block.
pub const hires_width = 128;
/// The screen's height in hires pixels, SUPER-CHIP's 64: the height of each plane.
pub const hires_height = 64;

/// The width of the lores picture, CHIP-8's own 64.
pub const lores_width = 64;
/// The height of the lores picture, CHIP-8's own 32.
pub const lores_height = 32;

/// The most sprite bytes a draw reads: a 16x16 sprite, 32 bytes, for each of
/// the two planes.
pub const max_sprite_bytes = 2 * 32;

/// The screen as two bit planes, each in hires pixels, row by row from the
/// top left corner, one bool per pixel. CHIP-8 and SUPER-CHIP draw on the
/// first plane alone, so their pixels are lit or dark; XO-CHIP draws on
/// either plane or both, and a pixel's two bits make one of four colours
/// (`color`). Each pixel of the 64x32 lores picture is a 2x2 block here, as
/// on the HP 48's screen, so the planes serve both modes and a half-pixel
/// scroll (`Quirks.half_pixel_scroll`) has pixels to move.
planes: [2][hires_width * hires_height]bool = @splat(@splat(false)),
/// The planes that drawing, clearing and scrolling act on, a bit each: bit 0
/// for the first plane, bit 1 for the second. XO-CHIP's FN01 sets it; it
/// starts at the first plane alone, the only one CHIP-8 and SUPER-CHIP know.
selected_planes: u2 = 0b01,
/// Whether the screen is in SUPER-CHIP's hires mode, 128x64, rather than
/// lores, CHIP-8's 64x32. 00FF and 00FE switch it.
hires: bool = false,

/// The colour of the hires pixel at column `x`, row `y`: bit 0 is its bit in
/// the first plane and bit 1 its bit in the second. 0 is the background, and
/// 1 the one other colour CHIP-8 and SUPER-CHIP draw in.
pub fn color(self: *const Display, x: usize, y: usize) u2 {
    const index = y * hires_width + x;
    return @as(u2, @intFromBool(self.planes[1][index])) << 1 | @intFromBool(self.planes[0][index]);
}

/// Whether the hires pixel at column `x`, row `y` is lit, on either plane.
pub fn pixel(self: *const Display, x: usize, y: usize) bool {
    return self.color(x, y) != 0;
}

/// Whether the screen can be shown at 64x32 with nothing lost: it is in
/// lores, and every 2x2 block of hires pixels is of one colour, as lores
/// drawing leaves it; a half-pixel scroll can split them. A frontend short of
/// room, or a text dump of the screen, can then show the lores picture, in
/// which pixel (x, y) has `color(2 * x, 2 * y)`.
pub fn fitsLores(self: *const Display) bool {
    if (self.hires) return false;
    for (0..lores_height) |y| {
        for (0..lores_width) |x| {
            const block = self.color(2 * x, 2 * y);
            if (self.color(2 * x + 1, 2 * y) != block) return false;
            if (self.color(2 * x, 2 * y + 1) != block) return false;
            if (self.color(2 * x + 1, 2 * y + 1) != block) return false;
        }
    }
    return true;
}

/// DXYN: draws the sprite of `height` rows at the start of `sprite` with its
/// top left corner at column `x`, row `y`, and returns what VF should hold: 1
/// if that turned off a lit pixel and 0 otherwise; in hires with the
/// `hires_vf_counts_rows` quirk, how many sprite rows turned off a pixel or
/// were cut off at the bottom edge. A `height` of 0 is DXY0, SUPER-CHIP's
/// big sprite: 16x16, two bytes per row, or 8x16 in lores with the
/// `lores_dxy0_8x16` quirk. `sprite` holds the most bytes any draw reads, so
/// the caller need not work out how many this one does.
///
/// A sprite row is 8 pixels per byte, bit 7 being the leftmost pixel. Drawing
/// XORs the sprite onto the screen: every set bit flips the pixel under it, so
/// drawing the same sprite twice in the same place erases it again, which is
/// how CHIP-8 programs move things. Games read VF as a collision check, since
/// a pixel turned off means two sprites overlapped.
///
/// Coordinates are pixels of the current mode: 128x64 in hires, 64x32 in
/// lores, where each pixel is a 2x2 block of the screen.
///
/// The sprite goes on each selected plane. With both selected, the second
/// plane's sprite follows the first's in `sprite`, so one draw paints in all
/// four colours; VF reports a pixel erased on either.
pub fn draw(self: *Display, sprite: *const [max_sprite_bytes]u8, x: u8, y: u8, height: u4, quirks: Quirks) u8 {
    const width: usize = if (self.hires) hires_width else lores_width;
    const screen_height: usize = if (self.hires) hires_height else lores_height;
    // The starting position wraps around the screen: in lores, x = 70 means
    // column 6.
    const left = x % width;
    const top = y % screen_height;

    const big = height == 0;
    const rows: usize = if (big) 16 else height;
    const columns: usize = if (big and (self.hires or !quirks.lores_dxy0_8x16)) 16 else 8;
    const bytes_per_row = columns / 8;

    // Rows that erased a pixel, on either plane, and rows cut off at the
    // bottom edge: VF counts both with the `hires_vf_counts_rows` quirk.
    var rows_erased: [16]bool = @splat(false);
    var rows_cut: usize = 0;
    // Where the sprite for the next plane drawn starts in `sprite`.
    var sprite_offset: usize = 0;
    for (0..self.planes.len) |plane| {
        if (!self.isSelected(plane)) continue;
        for (0..rows) |row| {
            // Rows past the bottom edge come back at the top with the
            // `wrap_sprites` quirk, and are cut off without it. A sprite is
            // at most 16 rows tall and 16 pixels wide, so one subtraction
            // brings any row or column back on screen.
            var screen_y = top + row;
            if (screen_y >= screen_height) {
                if (!quirks.wrap_sprites) {
                    rows_cut = rows - row;
                    break;
                }
                screen_y -= screen_height;
            }

            for (0..columns) |column| {
                var screen_x = left + column;
                if (screen_x >= width) {
                    if (!quirks.wrap_sprites) break;
                    screen_x -= width;
                }

                // Bit 7 of the row's first byte is column 0, bit 0 of its
                // second byte column 15.
                const byte = sprite[sprite_offset + row * bytes_per_row + column / 8];
                const bit = @as(u8, 0x80) >> @intCast(column % 8);
                if (byte & bit == 0) continue;

                if (self.flipPixel(plane, screen_x, screen_y)) rows_erased[row] = true;
            }
        }
        sprite_offset += rows * bytes_per_row;
    }

    const erased = std.mem.countScalar(bool, &rows_erased, true);
    return if (self.hires and quirks.hires_vf_counts_rows)
        @intCast(erased + rows_cut)
    else
        @intFromBool(erased > 0);
}

/// Whether `plane` (0 or 1) is among the selected ones.
fn isSelected(self: *const Display, plane: usize) bool {
    return self.selected_planes & (@as(u2, 1) << @intCast(plane)) != 0;
}

/// Flips the pixel at column `x`, row `y` of the current mode on `plane` and
/// returns whether it was lit there. In hires that is one pixel of the
/// screen. In lores it is a 2x2 block, each of whose pixels flips on its
/// own; the block counts as lit if any of them was, which is what the HP 48
/// did once a half-pixel scroll had split a block.
fn flipPixel(self: *Display, plane: usize, x: usize, y: usize) bool {
    if (self.hires) return self.flipHiresPixel(plane, x, y);
    var was_lit = false;
    for (0..2) |dy| {
        for (0..2) |dx| {
            if (self.flipHiresPixel(plane, 2 * x + dx, 2 * y + dy)) was_lit = true;
        }
    }
    return was_lit;
}

/// Flips the hires pixel at column `x`, row `y` on `plane` and returns
/// whether it was lit there.
fn flipHiresPixel(self: *Display, plane: usize, x: usize, y: usize) bool {
    const lit = &self.planes[plane][y * hires_width + x];
    const was_lit = lit.*;
    lit.* = !was_lit;
    return was_lit;
}

/// 00E0: clears the selected planes, and leaves the others as they are.
pub fn clearSelectedPlanes(self: *Display) void {
    for (&self.planes, 0..) |*plane, index| {
        if (self.isSelected(index)) plane.* = @splat(false);
    }
}

/// 00FE and 00FF: switches to lores or to hires, and with the
/// `mode_switch_clears` quirk clears the screen, both planes of it. Without
/// it the picture stays as it is, and the next draws land on it at the new
/// mode's scale.
pub fn setMode(self: *Display, hires: bool, quirks: Quirks) void {
    self.hires = hires;
    if (quirks.mode_switch_clears) self.planes = @splat(@splat(false));
}

/// 00CN and 00DN: move the picture on the selected planes down or up
/// `pixels` pixels; the rows that come in at the edge are dark.
pub fn scrollVertically(self: *Display, pixels: u4, direction: enum { up, down }, quirks: Quirks) void {
    const shift = self.scrollDistance(pixels, quirks) * hires_width;
    for (&self.planes, 0..) |*plane, index| {
        if (!self.isSelected(index)) continue;
        switch (direction) {
            .down => {
                @memmove(plane[shift..], plane[0 .. plane.len - shift]);
                @memset(plane[0..shift], false);
            },
            .up => {
                @memmove(plane[0 .. plane.len - shift], plane[shift..]);
                @memset(plane[plane.len - shift ..], false);
            },
        }
    }
}

/// 00FB and 00FC: move the picture on the selected planes 4 pixels right or
/// left; the columns that come in at the side are dark.
pub fn scrollSideways(self: *Display, direction: enum { left, right }, quirks: Quirks) void {
    const shift = self.scrollDistance(4, quirks);
    for (&self.planes, 0..) |*plane, index| {
        if (!self.isSelected(index)) continue;
        for (0..hires_height) |y| {
            const row = plane[y * hires_width ..][0..hires_width];
            switch (direction) {
                .right => {
                    @memmove(row[shift..], row[0 .. hires_width - shift]);
                    @memset(row[0..shift], false);
                },
                .left => {
                    @memmove(row[0 .. hires_width - shift], row[shift..]);
                    @memset(row[hires_width - shift ..], false);
                },
            }
        }
    }
}

/// How many hires pixels a scroll of `pixels` pixels moves the picture: as
/// many in hires, twice as many in lores, unless the `half_pixel_scroll`
/// quirk keeps them hires pixels there too.
fn scrollDistance(self: *const Display, pixels: usize, quirks: Quirks) usize {
    return if (self.hires or quirks.half_pixel_scroll) pixels else 2 * pixels;
}

const testing = std.testing;

/// The index of hires pixel (`x`, `y`) in a plane.
fn pixelIndex(x: usize, y: usize) usize {
    return y * hires_width + x;
}

/// Whether the lores pixel at column `x`, row `y` is lit, read from the top
/// left hires pixel of its block.
fn loresPixel(display: *const Display, x: usize, y: usize) bool {
    return display.pixel(2 * x, 2 * y);
}

/// How many hires pixels are lit on the first plane.
fn litPixels(display: *const Display) usize {
    return std.mem.countScalar(bool, &display.planes[0], true);
}

/// A sprite of one pixel, in column 0, with room for every draw to read.
const dot: [max_sprite_bytes]u8 = .{0x80} ++ @as([max_sprite_bytes - 1]u8, @splat(0));

/// `sprite`, padded with zeros to the bytes a draw may read.
fn padded(comptime sprite: []const u8) [max_sprite_bytes]u8 {
    return sprite[0..sprite.len].* ++ @as([max_sprite_bytes - sprite.len]u8, @splat(0));
}

test "a lores pixel is a 2x2 block of hires pixels" {
    var display: Display = .{};
    _ = display.draw(&dot, 1, 1, 1, .cosmac_vip);
    for (2..4) |y| {
        for (2..4) |x| try testing.expect(display.pixel(x, y));
    }
    try testing.expectEqual(@as(usize, 4), litPixels(&display));
}

test "draw flips pixels, and reports one turned off" {
    var display: Display = .{};
    // Columns 0 and 2 of row 0, column 1 of row 1.
    const sprite = padded(&.{ 0xA0, 0x40 });
    try testing.expectEqual(@as(u8, 0), display.draw(&sprite, 3, 2, 2, .cosmac_vip));
    try testing.expect(loresPixel(&display, 3, 2));
    try testing.expect(!loresPixel(&display, 4, 2));
    try testing.expect(loresPixel(&display, 5, 2));
    try testing.expect(loresPixel(&display, 4, 3));
    try testing.expectEqual(@as(usize, 3 * 4), litPixels(&display));

    // Drawn again in the same place, the sprite erases itself.
    try testing.expectEqual(@as(u8, 1), display.draw(&sprite, 3, 2, 2, .cosmac_vip));
    try testing.expectEqual(@as(usize, 0), litPixels(&display));
}

test "draw wraps the starting position but clips the sprite at the edges" {
    var display: Display = .{};
    // 124 wraps to column 60, 63 to row 31, the last one.
    _ = display.draw(&padded(&.{ 0xFF, 0xFF }), 124, 63, 2, .cosmac_vip);
    // Only the 4 pixels of row 31 that fit before the right edge are lit:
    // nothing comes back on the left side or on the top row.
    for (60..lores_width) |x| try testing.expect(loresPixel(&display, x, 31));
    try testing.expectEqual(@as(usize, 4 * 4), litPixels(&display));
}

test "wrap_sprites decides whether a sprite past the corner comes back" {
    // Two rows of two pixels, two columns from the right edge, on the last row.
    const sprite = padded(&.{ 0xC0, 0xC0 });
    var clipped: Display = .{};
    _ = clipped.draw(&sprite, 62, 31, 2, .cosmac_vip);
    try testing.expectEqual(@as(usize, 2 * 4), litPixels(&clipped));
    var wrapped: Display = .{};
    _ = wrapped.draw(&sprite, 62, 31, 2, .octo);
    try testing.expectEqual(@as(usize, 4 * 4), litPixels(&wrapped));
    // The second row comes back at the top, in the same columns.
    try testing.expect(loresPixel(&wrapped, 62, 0));
    try testing.expect(loresPixel(&wrapped, 63, 0));
}

test "in hires a sprite pixel is one pixel of the screen" {
    var display: Display = .{ .hires = true };
    _ = display.draw(&dot, 1, 1, 1, .superchip);
    try testing.expect(display.pixel(1, 1));
    try testing.expectEqual(@as(usize, 1), litPixels(&display));
}

test "a big sprite is 16x16, two bytes per row" {
    var display: Display = .{ .hires = true };
    // The first and last columns lit.
    var sprite: [max_sprite_bytes]u8 = @splat(0);
    for (0..16) |row| {
        sprite[2 * row] = 0x80;
        sprite[2 * row + 1] = 0x01;
    }
    _ = display.draw(&sprite, 0, 0, 0, .superchip);
    for (0..16) |y| {
        try testing.expect(display.pixel(0, y));
        try testing.expect(display.pixel(15, y));
    }
    try testing.expectEqual(@as(usize, 32), litPixels(&display));
}

test "lores_dxy0_8x16 decides the size of a big sprite in lores" {
    const sprite: [max_sprite_bytes]u8 = @splat(0xFF);
    var modern: Display = .{};
    _ = modern.draw(&sprite, 0, 0, 0, .superchip);
    try testing.expectEqual(@as(usize, 16 * 16 * 4), litPixels(&modern));
    var legacy: Display = .{};
    _ = legacy.draw(&sprite, 0, 0, 0, .superchip_legacy);
    try testing.expectEqual(@as(usize, 8 * 16 * 4), litPixels(&legacy));
}

test "hires_vf_counts_rows decides what a draw in hires reports" {
    // Three rows of one pixel, two rows from the bottom: the last row is cut off.
    const sprite = padded(&.{ 0x80, 0x80, 0x80 });
    // Counting rows: 1 cut off, then 2 erased and 1 cut off.
    var legacy: Display = .{ .hires = true };
    try testing.expectEqual(@as(u8, 1), legacy.draw(&sprite, 0, 62, 3, .superchip_legacy));
    try testing.expectEqual(@as(u8, 3), legacy.draw(&sprite, 0, 62, 3, .superchip_legacy));
    // Otherwise: nothing erased, then something erased.
    var modern: Display = .{ .hires = true };
    try testing.expectEqual(@as(u8, 0), modern.draw(&sprite, 0, 62, 3, .superchip));
    try testing.expectEqual(@as(u8, 1), modern.draw(&sprite, 0, 62, 3, .superchip));
}

test "the selected planes take the sprite, the second's after the first's" {
    var display: Display = .{ .hires = true };
    // A row for the first plane, then one for the second.
    const sprite = padded(&.{ 0x80, 0xC0 });
    display.selected_planes = 0b10;
    _ = display.draw(&sprite, 0, 0, 1, .octo);
    display.selected_planes = 0b11;
    _ = display.draw(&sprite, 2, 2, 1, .octo);
    display.selected_planes = 0b01;
    _ = display.draw(&sprite, 4, 4, 1, .octo);
    // The second plane alone takes the sprite's first row.
    try testing.expectEqual(@as(u2, 2), display.color(0, 0));
    try testing.expectEqual(@as(u2, 3), display.color(2, 2));
    try testing.expectEqual(@as(u2, 2), display.color(3, 2));
    try testing.expectEqual(@as(u2, 1), display.color(4, 4));
    try testing.expect(!display.pixel(5, 4));
}

test "a pixel turned off on the second plane counts" {
    var display: Display = .{ .hires = true, .selected_planes = 0b10 };
    display.planes[1][pixelIndex(0, 0)] = true;
    try testing.expectEqual(@as(u8, 1), display.draw(&dot, 0, 0, 1, .octo));
    try testing.expect(!display.pixel(0, 0));
}

test "with no plane selected a sprite draws nothing" {
    var display: Display = .{ .selected_planes = 0 };
    try testing.expectEqual(@as(u8, 0), display.draw(&padded(&.{0xFF}), 0, 0, 1, .octo));
    try testing.expectEqual(@as(usize, 0), litPixels(&display));
}

test "fitsLores needs lores and blocks of one colour" {
    var display: Display = .{};
    try testing.expect(display.fitsLores());
    for (0..2) |y| {
        for (0..2) |x| display.planes[0][pixelIndex(x, y)] = true;
    }
    try testing.expect(display.fitsLores());
    // A block split in colour.
    display.planes[1][pixelIndex(0, 0)] = true;
    try testing.expect(!display.fitsLores());
    // A block split in half.
    display.planes[1][pixelIndex(0, 0)] = false;
    display.planes[0][pixelIndex(1, 1)] = false;
    try testing.expect(!display.fitsLores());
    // Hires never fits.
    var hires: Display = .{ .hires = true };
    try testing.expect(!hires.fitsLores());
}

test "clearSelectedPlanes clears only the selected planes" {
    var display: Display = .{ .selected_planes = 0b10 };
    display.planes[0][0] = true;
    display.planes[1][0] = true;
    display.clearSelectedPlanes();
    try testing.expect(display.planes[0][0]);
    try testing.expect(!display.planes[1][0]);
}

test "mode_switch_clears decides whether a mode switch keeps the picture" {
    var cleared: Display = .{};
    cleared.planes[0][0] = true;
    cleared.planes[1][0] = true;
    cleared.setMode(true, .superchip);
    try testing.expect(cleared.hires);
    try testing.expect(!cleared.pixel(0, 0));

    var kept: Display = .{};
    kept.planes[0][0] = true;
    kept.setMode(true, .superchip_legacy);
    try testing.expect(kept.hires);
    try testing.expect(kept.pixel(0, 0));
}

test "a scroll down moves N pixels of the mode, or N hires pixels with half_pixel_scroll" {
    var modern: Display = .{};
    _ = modern.draw(&dot, 0, 0, 1, .superchip);
    modern.scrollVertically(1, .down, .superchip);
    try testing.expect(!loresPixel(&modern, 0, 0));
    try testing.expect(loresPixel(&modern, 0, 1));
    try testing.expect(modern.fitsLores());

    // Half a lores pixel: the block now straddles two lores rows.
    var legacy: Display = .{};
    _ = legacy.draw(&dot, 0, 0, 1, .superchip_legacy);
    legacy.scrollVertically(1, .down, .superchip_legacy);
    try testing.expect(!legacy.pixel(0, 0));
    try testing.expect(legacy.pixel(0, 1));
    try testing.expect(legacy.pixel(0, 2));
    try testing.expect(!legacy.fitsLores());
}

test "a scroll right moves 4 pixels of the mode, or 4 hires pixels with half_pixel_scroll" {
    var modern: Display = .{};
    _ = modern.draw(&dot, 0, 0, 1, .superchip);
    modern.scrollSideways(.right, .superchip);
    try testing.expect(loresPixel(&modern, 4, 0));
    try testing.expectEqual(@as(usize, 4), litPixels(&modern));

    var legacy: Display = .{};
    _ = legacy.draw(&dot, 0, 0, 1, .superchip_legacy);
    legacy.scrollSideways(.right, .superchip_legacy);
    try testing.expect(loresPixel(&legacy, 2, 0));
    try testing.expectEqual(@as(usize, 4), litPixels(&legacy));
}

test "in hires every scroll moves hires pixels" {
    var display: Display = .{ .hires = true };
    _ = display.draw(&dot, 8, 8, 1, .superchip);
    display.scrollVertically(3, .down, .superchip);
    try testing.expect(display.pixel(8, 11));
    display.scrollVertically(2, .up, .superchip);
    try testing.expect(display.pixel(8, 9));
    display.scrollSideways(.right, .superchip);
    try testing.expect(display.pixel(12, 9));
    display.scrollSideways(.left, .superchip);
    try testing.expect(display.pixel(8, 9));
    try testing.expectEqual(@as(usize, 1), litPixels(&display));
}

test "a scroll drops the pixels pushed past the edge" {
    var display: Display = .{};
    // Lores pixel (1, 0), which a scroll of 4 lores pixels pushes off the screen.
    for (0..2) |y| {
        for (2..4) |x| display.planes[0][pixelIndex(x, y)] = true;
    }
    display.scrollSideways(.left, .superchip);
    try testing.expectEqual(@as(usize, 0), litPixels(&display));
}

test "a scroll moves only the selected planes" {
    var display: Display = .{ .hires = true, .selected_planes = 0b10 };
    display.planes[0][pixelIndex(5, 10)] = true;
    display.planes[1][pixelIndex(5, 10)] = true;
    display.scrollVertically(3, .up, .octo);
    try testing.expect(display.planes[0][pixelIndex(5, 10)]);
    try testing.expect(!display.planes[1][pixelIndex(5, 10)]);
    try testing.expect(display.planes[1][pixelIndex(5, 7)]);
}
