//! The console's attract screen, in the page and in the terminal: a CHIP-8
//! program of our own that runs until a cartridge is picked, like an arcade
//! cabinet waiting for a coin. It draws the emulator's name on a plate over
//! rays, and blinks a message under it. It comes in two versions: `hires`,
//! in SUPER-CHIP's 128x64, for the page and a large terminal, and `lores`,
//! in CHIP-8's 64x32, for a terminal with room for half that, where the
//! hires picture scaled down would blur its small letters.
//!
//! Each ROM is built when this file compiles. The picture comes from the
//! glyphs and rays below, cut into 16x16 sprites, and the code from the
//! instructions in `program`, one per line with its comment. The blink is a
//! patch: the difference between the screen with the message and without
//! it. CHIP-8 draws by XOR, so drawing the patch turns the rays under the
//! message into the message, and drawing it again turns them back into rays.

const std = @import("std");
const chip8 = @import("chip8");

/// The behaviour to run either version with. They need only DXY0 and FX1E,
/// and `hires` the hires mode, which every profile runs alike; in lores this
/// profile's DXY0 draws 16x16, as in hires, which the sprites are.
pub const quirks: chip8.Quirks = .superchip;

/// Instructions per frame to run either version at: enough to draw the whole
/// picture in about two frames.
pub const speed = 200;

/// Frames the message stays, and then stays away: half a second each.
const blink_frames = 30;

/// The version for SUPER-CHIP's 128x64 hires: the page's, and a large terminal's.
pub const hires = Version(.{
    .hires = true,
    .title_scale = 3,
    .title_top = 8,
    .bold = true,
    .plate_top = 4,
    .plate_bottom = 44,
    .plate_margin = 5,
    .suffix_scale = 2,
    .suffix_top = 32,
    .rays_centre = .{ 64, 24 },
    .ray_sectors = 24,
    .clear_radius = 30,
    .message = "PICK A CARTRIDGE",
    .box_top = 50,
});

/// The version for CHIP-8's 64x32 lores, for a terminal with room for half
/// the hires screen. The hires message would not fit its width, so it asks
/// for a key, which is what the terminal waits for.
pub const lores = Version(.{
    .hires = false,
    .title_scale = 1,
    .title_top = 4,
    .bold = false,
    .plate_top = 2,
    .plate_bottom = 19,
    .plate_margin = 3,
    .suffix_scale = 1,
    .suffix_top = 12,
    .rays_centre = .{ 32, 10 },
    .ray_sectors = 16,
    .clear_radius = 15,
    .message = "PRESS A KEY",
    .box_top = 22,
});

// The glyphs.

/// The title's letters, 5x7.
fn bigGlyph(char: u8) []const []const u8 {
    return switch (char) {
        'C' => &.{ ".####", "#....", "#....", "#....", "#....", "#....", ".####" },
        'H' => &.{ "#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#" },
        'I' => &.{ "#####", "..#..", "..#..", "..#..", "..#..", "..#..", "#####" },
        'P' => &.{ "####.", "#...#", "#...#", "####.", "#....", "#....", "#...." },
        '-' => &.{ ".....", ".....", ".....", ".###.", ".....", ".....", "....." },
        '8' => &.{ ".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###." },
        else => unreachable,
    };
}

/// The small letters, 3x5, for ".ZIG" and the messages.
fn smallGlyph(char: u8) []const []const u8 {
    return switch (char) {
        'A' => &.{ "###", "#.#", "###", "#.#", "#.#" },
        'C' => &.{ "###", "#..", "#..", "#..", "###" },
        'D' => &.{ "##.", "#.#", "#.#", "#.#", "##." },
        'E' => &.{ "###", "#..", "##.", "#..", "###" },
        'G' => &.{ "###", "#..", "#.#", "#.#", "###" },
        'I' => &.{ "###", ".#.", ".#.", ".#.", "###" },
        'K' => &.{ "#.#", "#.#", "##.", "#.#", "#.#" },
        'P' => &.{ "###", "#.#", "###", "#..", "#.." },
        'R' => &.{ "###", "#.#", "##.", "#.#", "#.#" },
        'S' => &.{ "###", "#..", "###", "..#", "###" },
        'T' => &.{ "###", ".#.", ".#.", ".#.", ".#." },
        'Y' => &.{ "#.#", "#.#", ".#.", ".#.", ".#." },
        'Z' => &.{ "###", "..#", ".#.", "#..", "###" },
        '.' => &.{ "...", "...", "...", "...", ".#." },
        ' ' => &.{ "...", "...", "...", "...", "..." },
        else => unreachable,
    };
}

/// A function that gives a character's glyph, rows of `#` and `.`.
const Font = fn (u8) []const []const u8;

/// Width in pixels of `text` in `font` at `scale`, with one blank column,
/// scaled, between glyphs.
fn textWidth(text: []const u8, comptime font: Font, scale: usize) usize {
    var total: usize = 0;
    for (text) |char| total += (font(char)[0].len + 1) * scale;
    return total - scale;
}

/// Lights `text` in `font` on `screen`, a pointer to a version's `Screen`,
/// its top left corner at (`left`, `top`), every glyph pixel a `scale` by
/// `scale` square.
fn drawText(screen: anytype, text: []const u8, comptime font: Font, left: usize, top: usize, scale: usize) void {
    var x = left;
    for (text) |char| {
        const glyph = font(char);
        for (glyph, 0..) |row, gy| {
            for (row, 0..) |cell, gx| {
                if (cell != '#') continue;
                for (0..scale) |sy| {
                    for (0..scale) |sx| screen[top + gy * scale + sy][x + gx * scale + sx] = true;
                }
            }
        }
        x += (glyph[0].len + 1) * scale;
    }
}

/// The 32 bytes of the 16x16 sprite that draws `screen`'s pixels from
/// (`left`, `top`): two bytes per row, bit 7 of the first one leftmost.
fn tile(screen: anytype, left: usize, top: usize) [32]u8 {
    var bytes: [32]u8 = @splat(0);
    for (0..16) |row| {
        for (0..16) |column| {
            if (screen[top + row][left + column]) bytes[2 * row + column / 8] |= @as(u8, 0x80) >> @intCast(column % 8);
        }
    }
    return bytes;
}

// The program.

/// The labels the program jumps to or points I at.
const Label = enum { row, column, blink, patch_tile, wait, picture, patch };

/// One line of the program: an instruction, an instruction whose low 12 bits
/// are a label's address, a label for the address of what follows, or data.
const Line = union(enum) {
    op: u16,
    op_to: struct { op: u16, label: Label },
    label: Label,
    data: []const u8,

    fn size(line: Line) usize {
        return switch (line) {
            .op, .op_to => 2,
            .label => 0,
            .data => |bytes| bytes.len,
        };
    }
};

fn op(word: u16) Line {
    return .{ .op = word };
}

fn to(word: u16, label: Label) Line {
    return .{ .op_to = .{ .op = word, .label = label } };
}

/// Where a version's parts go, in pixels of its own resolution.
const Layout = struct {
    /// SUPER-CHIP's 128x64 hires, or CHIP-8's 64x32 lores.
    hires: bool,
    /// The title's letters, `bigGlyph` at this scale, with their top row.
    title_scale: usize,
    title_top: usize,
    /// Whether the title's letters are bold, with a checkered shadow: at
    /// scale 1 bold letters would touch.
    bold: bool,
    /// The plate's rows, from its top rule to just past its bottom one, and
    /// how far it reaches out to the left of the title (one more to the right,
    /// for the bold letters' extra column).
    plate_top: usize,
    plate_bottom: usize,
    plate_margin: usize,
    /// ".ZIG" under the title's end: its scale and top row.
    suffix_scale: usize,
    suffix_top: usize,
    /// The rays: their centre, the number of sectors around it, every other
    /// one lit, and the radius across of the ellipse, twice as wide as tall,
    /// around the centre that they leave dark.
    rays_centre: [2]usize,
    /// A comptime_int, so the sector's angle is worked out in comptime_float,
    /// as precise as the constant pi, and rounded to f64 only once.
    ray_sectors: comptime_int,
    clear_radius: usize,
    /// The blinking message, and the top of its dark box.
    message: []const u8,
    box_top: usize,
};

/// The attract screen drawn with `layout`: its picture, its patch and the
/// program that draws them, assembled into `rom`.
fn Version(comptime layout: Layout) type {
    return struct {
        const width: usize = if (layout.hires) chip8.Display.hires_width else chip8.Display.lores_width;
        const height: usize = if (layout.hires) chip8.Display.hires_height else chip8.Display.lores_height;

        /// A whole screen, one bool per pixel (true when lit).
        const Screen = [height][width]bool;

        /// The program, ready for `Machine.loadRom`.
        pub const rom: []const u8 = &assemble();

        /// Rays: every other sector around the centre, left out near it,
        /// where the title's plate covers them.
        fn drawRays(screen: *Screen) void {
            const sector = 2 * std.math.pi / @as(comptime_float, layout.ray_sectors);
            const radius: f64 = @floatFromInt(layout.clear_radius);
            for (0..height) |y| {
                for (0..width) |x| {
                    const dx = @as(f64, @floatFromInt(x)) - @as(f64, @floatFromInt(layout.rays_centre[0]));
                    const dy = @as(f64, @floatFromInt(y)) - @as(f64, @floatFromInt(layout.rays_centre[1]));
                    var angle = std.math.atan2(dy, dx);
                    if (angle < 0) angle += 2 * std.math.pi;
                    const even = @as(usize, @intFromFloat(angle / sector)) % 2 == 0;
                    // An ellipse twice as wide as tall, like the plate.
                    const outside = dx * dx + (2 * dy) * (2 * dy) > radius * radius;
                    if (even and outside) screen[y][x] = true;
                }
            }
        }

        const title = "CHIP-8";
        const title_width = textWidth(title, bigGlyph, layout.title_scale);
        const title_left = (width - title_width) / 2;

        /// The title plate: a dark band across the rays, ruled at the top and
        /// the bottom, with CHIP-8 over it and .ZIG under its end.
        fn drawTitle(screen: *Screen) void {
            for (layout.plate_top..layout.plate_bottom) |y| {
                for (title_left - layout.plate_margin..title_left + title_width + layout.plate_margin + 1) |x| {
                    screen[y][x] = y == layout.plate_top or y == layout.plate_bottom - 1;
                }
            }

            if (layout.bold) {
                var letters: Screen = @splat(@splat(false));
                drawText(&letters, title, bigGlyph, title_left - 1, layout.title_top, layout.title_scale);
                // Bold: every pixel of a letter also lights the ones right of and below it.
                var bold: Screen = @splat(@splat(false));
                for (0..height - 1) |y| {
                    for (0..width - 1) |x| {
                        if (!letters[y][x]) continue;
                        bold[y][x] = true;
                        bold[y][x + 1] = true;
                        bold[y + 1][x] = true;
                        bold[y + 1][x + 1] = true;
                    }
                }
                // The shadow: the bold letters moved 2 pixels down and right,
                // every other pixel lit, where no letter covers it.
                for (2..height) |y| {
                    for (2..width) |x| {
                        if (bold[y - 2][x - 2] and !bold[y][x] and (x + y) % 2 == 0) screen[y][x] = true;
                        if (bold[y][x]) screen[y][x] = true;
                    }
                }
            } else {
                drawText(screen, title, bigGlyph, title_left, layout.title_top, layout.title_scale);
            }

            const suffix = ".ZIG";
            const suffix_left = title_left + title_width - textWidth(suffix, smallGlyph, layout.suffix_scale);
            drawText(screen, suffix, smallGlyph, suffix_left, layout.suffix_top, layout.suffix_scale);
        }

        const message_width = textWidth(layout.message, smallGlyph, 1);
        const message_left = (width - message_width) / 2;

        /// The dark box around the message: two rows above and below its
        /// five, and three pixels wider than the text on each side.
        const box_top = layout.box_top;
        const box_bottom = box_top + 9;
        const box_left = message_left - 3;
        const box_right = message_left + message_width + 3;

        /// The message, in a dark box over the rays.
        fn drawMessage(screen: *Screen) void {
            for (box_top..box_bottom) |y| {
                for (box_left..box_right) |x| screen[y][x] = false;
            }
            drawText(screen, layout.message, smallGlyph, message_left, box_top + 2, 1);
        }

        /// The screen without the message: the title plate over complete rays.
        const background: Screen = blk: {
            @setEvalBranchQuota(10_000_000);
            var screen: Screen = @splat(@splat(false));
            drawRays(&screen);
            drawTitle(&screen);
            break :blk screen;
        };

        /// The screen with the message.
        const with_message: Screen = blk: {
            @setEvalBranchQuota(1_000_000);
            var screen = background;
            drawMessage(&screen);
            break :blk screen;
        };

        /// The background as 16x16 sprites, row by row from the top left corner.
        const picture: [width / 16 * (height / 16) * 32]u8 = blk: {
            @setEvalBranchQuota(1_000_000);
            var bytes: [width / 16 * (height / 16) * 32]u8 = undefined;
            for (0..height / 16) |row| {
                for (0..width / 16) |column| {
                    bytes[(row * (width / 16) + column) * 32 ..][0..32].* = tile(background, column * 16, row * 16);
                }
            }
            break :blk bytes;
        };

        /// How many sprites, side by side, the patch takes to cover the box.
        const patch_tiles = (box_right - box_left + 15) / 16;
        /// Where the patch's 16x16 sprites start: at the left of the message's
        /// box, or further left when that would take them past the right
        /// edge, and as low as the screen allows.
        const patch_left: usize = @min(box_left, width - patch_tiles * 16);
        const patch_top = height - 16;

        /// The patch: the pixels that differ between the screen with the
        /// message and without it, as 16x16 sprites from left to right.
        const patch: [patch_tiles * 32]u8 = blk: {
            @setEvalBranchQuota(1_000_000);
            var difference: Screen = undefined;
            for (0..height) |y| {
                for (0..width) |x| difference[y][x] = background[y][x] != with_message[y][x];
            }
            var bytes: [patch_tiles * 32]u8 = undefined;
            for (0..patch_tiles) |index| bytes[index * 32 ..][0..32].* = tile(difference, patch_left + index * 16, patch_top);
            break :blk bytes;
        };

        const program = [_]Line{
            // Hires, which also clears the screen; lores starts clear.
            op(if (layout.hires) 0x00FF else 0x00E0),
            op(0x6220), // V2 = 32, the bytes of a 16x16 sprite
            op(0x6100), // V1 = 0: the rows of the picture start at the top
            to(0xA000, .picture), // I = the picture's first sprite
            .{ .label = .row },
            op(0x6000), // V0 = 0: each row starts at the left edge
            .{ .label = .column },
            op(0xD010), // draw the 16x16 sprite at I to (V0, V1)
            op(0xF21E), // I += V2: the next sprite
            op(0x7010), // V0 += 16
            op(0x3000 | width), // skip the jump once V0 is the width, past the right edge
            to(0x1000, .column),
            op(0x7110), // V1 += 16
            op(0x3100 | height), // skip the jump once V1 is the height, past the bottom
            to(0x1000, .row),

            // The blink, forever: the patch, then half a second's wait.
            .{ .label = .blink },
            to(0xA000, .patch), // I = the patch's first sprite
            op(0x6000 | patch_left), // V0 = the patch's left edge
            op(0x6100 | patch_top), // V1 = its top
            op(0x6300 | patch_tiles), // V3 = the sprites left to draw
            .{ .label = .patch_tile },
            op(0xD010), // draw the 16x16 sprite at I to (V0, V1)
            op(0xF21E), // I += V2: the next sprite
            op(0x7010), // V0 += 16
            op(0x73FF), // V3 -= 1, by adding 255
            op(0x3300), // skip the jump once V3 is 0
            to(0x1000, .patch_tile),
            op(0x6400 | blink_frames), // V4 = frames until the next blink
            op(0xF415), // delay timer = V4
            .{ .label = .wait },
            op(0xF407), // V4 = delay timer
            op(0x3400), // skip the jump once V4 is 0
            to(0x1000, .wait),
            to(0x1000, .blink),

            .{ .label = .picture },
            .{ .data = &picture },
            .{ .label = .patch },
            .{ .data = &patch },
        };

        /// The ROM's size in bytes.
        const rom_size = blk: {
            var total: usize = 0;
            for (program) |line| total += line.size();
            break :blk total;
        };

        /// Turns `program` into the ROM's bytes: a first pass finds each
        /// label's address, a second writes the instructions, high byte
        /// first, and the data.
        fn assemble() [rom_size]u8 {
            @setEvalBranchQuota(100_000);
            // Checked here, as `rom` is built when this file compiles, so a
            // layout that breaks them stops the build.
            // SAFETY: the plate and the box must stay on the screen, and the patch must cover the whole box without leaving it, or the blink would leave traces.
            std.debug.assert(title_left >= layout.plate_margin and title_left + title_width + layout.plate_margin + 1 <= width);
            std.debug.assert(message_left >= 3 and box_right <= width and box_bottom <= height);
            std.debug.assert(patch_top <= box_top and patch_left <= box_left and patch_left + patch_tiles * 16 >= box_right);
            std.debug.assert(patch_left + patch_tiles * 16 <= width);
            var addresses: std.EnumArray(Label, u12) = .initUndefined();
            var address: usize = chip8.Machine.program_start;
            for (program) |line| {
                if (line == .label) addresses.set(line.label, @intCast(address));
                address += line.size();
            }

            var bytes: [rom_size]u8 = undefined;
            var offset: usize = 0;
            for (program) |line| {
                switch (line) {
                    .op => |word| std.mem.writeInt(u16, bytes[offset..][0..2], word, .big),
                    .op_to => |target| std.mem.writeInt(u16, bytes[offset..][0..2], target.op | addresses.get(target.label), .big),
                    .label => {},
                    .data => |data| @memcpy(bytes[offset..][0..data.len], data),
                }
                offset += line.size();
            }
            return bytes;
        }
    };
}

const testing = std.testing;

/// Runs `frames` frames of the program at `speed`.
fn runFrames(machine: *chip8.Machine, frames: usize) !void {
    for (0..frames) |_| {
        for (0..speed) |_| try machine.step();
        machine.tickTimers();
    }
}

/// Checks that the machine shows `expected`, a screen of `V`'s resolution,
/// on its first plane, and that the second, which the program never draws
/// on, is empty.
fn expectScreen(machine: *const chip8.Machine, comptime V: type, expected: V.Screen) !void {
    // A lores pixel is a 2x2 block of the display's hires ones.
    const scale = chip8.Display.hires_width / V.width;
    if (scale > 1) try testing.expect(machine.display.fitsLores());
    for (0..V.height) |y| {
        for (0..V.width) |x| try testing.expectEqual(expected[y][x], machine.display.pixel(x * scale, y * scale));
    }
    try testing.expect(std.mem.allEqual(bool, &machine.display.planes[1], false));
}

test "each version draws the title over rays, then blinks the message in and out" {
    inline for (.{ hires, lores }) |V| {
        var machine: chip8.Machine = .init(0, quirks);
        try machine.loadRom(V.rom);

        // The picture takes about two frames, then the message shows.
        try runFrames(&machine, 5);
        try testing.expectEqual(V.width == chip8.Display.hires_width, machine.display.hires);
        try expectScreen(&machine, V, V.with_message);

        // Half a second later it is gone, and the rays under it are whole.
        try runFrames(&machine, blink_frames);
        try expectScreen(&machine, V, V.background);

        // And back.
        try runFrames(&machine, blink_frames);
        try expectScreen(&machine, V, V.with_message);
    }
}
