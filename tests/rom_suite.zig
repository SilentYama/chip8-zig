//! Runs the ROMs of Timendus' CHIP-8 test suite with no frontend and compares
//! the screen each one ends on with a reference in `tests/screens/`.
//!
//! The ROMs are third-party files kept out of git, in `roms/test-suite/`; a
//! test whose ROM is missing is skipped. A reference is plain text, one line
//! per screen row with `#` for a lit pixel and `.` for an unlit one, so a
//! change to it reads as a diff. It holds the 64x32 lores picture when the
//! screen fits it, as everything CHIP-8 draws does, and all 128x64 hires
//! pixels otherwise.
//!
//! `zig build test -Dupdate-screens` writes the screens the ROMs end on into
//! the references instead of comparing them; check the result before
//! committing it, since a reference is only as right as the screen it shows.
//!
//! Three ROMs of the suite are left out: the keypad and beep tests need a
//! person to press keys and to listen, and the scrolling test checks
//! SUPER-CHIP and XO-CHIP instructions, which the core does not run.

const std = @import("std");
const chip8 = @import("chip8");
const options = @import("options");

const Machine = chip8.Machine;

/// Instructions per 60 Hz frame. Fixed here rather than taken from a
/// frontend, so the references do not change with a frontend's settings.
const instructions_per_frame = 11;

/// Frames each ROM runs for: 10 seconds of machine time. The slowest ROM,
/// the quirks test, draws its last result after about 4.5 seconds.
const frames = 600;

/// Where the ROMs and the references are, from the project root, which is
/// where the build runs these tests.
const rom_dir = "roms/test-suite/";
const screen_dir = "tests/screens/";

/// One run of a ROM of the suite.
const Case = struct {
    /// The ROM file name without `.ch8`, and the reference's name without
    /// `.txt` unless `screen` names another.
    name: []const u8,
    /// The reference's name without `.txt`, for a ROM run more than once.
    screen: ?[]const u8 = null,
    /// Stored at 0x1FF before the ROM starts. The suite's ROMs with a menu
    /// read the choice from there, if it is set, and skip the menu.
    menu_choice: ?u8 = null,
    /// The interpreter to behave like.
    quirks: chip8.Quirks = .cosmac_vip,
};

test "1-chip8-logo" {
    try check(.{ .name = "1-chip8-logo" });
}

test "2-ibm-logo" {
    try check(.{ .name = "2-ibm-logo" });
}

test "3-corax+" {
    try check(.{ .name = "3-corax+" });
}

test "4-flags" {
    try check(.{ .name = "4-flags" });
}

// The quirks test on the CHIP-8 platform, choice 1 of its menu. Its SUPER-CHIP
// and XO-CHIP platforms, choices 2 and 3, start by switching the screen to
// 128x64 with 00FF, a SUPER-CHIP instruction the core does not run.
test "5-quirks on CHIP-8" {
    try check(.{ .name = "5-quirks", .screen = "5-quirks-chip8", .menu_choice = 1, .quirks = .cosmac_vip });
}

/// Runs the ROM of `case` for `frames` frames, then compares its screen with
/// the reference, or writes the screen into the reference with
/// `-Dupdate-screens`.
fn check(case: Case) !void {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    const cwd = std.Io.Dir.cwd();
    var path_buffer: [256]u8 = undefined;

    const rom_path = try std.fmt.bufPrint(&path_buffer, rom_dir ++ "{s}.ch8", .{case.name});
    const rom = cwd.readFileAlloc(io, rom_path, gpa, .limited(Machine.max_rom_size + 1)) catch |err| switch (err) {
        error.FileNotFound => return error.SkipZigTest,
        else => return err,
    };
    defer gpa.free(rom);

    var machine: Machine = .init(0, case.quirks);
    try machine.loadRom(rom);
    if (case.menu_choice) |choice| machine.memory[0x1FF] = choice;
    for (0..frames) |_| {
        for (0..instructions_per_frame) |_| machine.step() catch |err| {
            std.debug.print("{s} stopped at 0x{X:0>3}: {t}\n", .{ case.name, machine.pc, err });
            return err;
        };
        machine.tickTimers();
    }
    var text_buffer: [max_screen_text_len]u8 = undefined;
    const actual = screenText(&machine, &text_buffer);

    const screen_path = try std.fmt.bufPrint(&path_buffer, screen_dir ++ "{s}.txt", .{case.screen orelse case.name});
    if (options.update_screens) {
        try cwd.writeFile(io, .{ .sub_path = screen_path, .data = actual });
        return;
    }
    const expected = try cwd.readFileAlloc(io, screen_path, gpa, .limited(max_screen_text_len + 1));
    defer gpa.free(expected);
    try std.testing.expectEqualStrings(expected, actual);
}

/// Length of the largest screen as text, the hires one: a character for each
/// pixel and a newline for each row.
const max_screen_text_len = (Machine.hires_width + 1) * Machine.hires_height;

/// The screen as text, in the format of the references, written into
/// `buffer`: the lores picture if the screen fits it, every hires pixel
/// otherwise. Returns the part of `buffer` it filled.
fn screenText(machine: *const Machine, buffer: *[max_screen_text_len]u8) []const u8 {
    const lores = machine.fitsLores();
    const width: usize = if (lores) Machine.lores_width else Machine.hires_width;
    const height: usize = if (lores) Machine.lores_height else Machine.hires_height;
    // Hires pixels per side of a pixel written: a lores pixel covers a 2x2
    // block, and is read from its top left hires pixel.
    const scale: usize = if (lores) 2 else 1;

    var len: usize = 0;
    for (0..height) |y| {
        for (0..width) |x| {
            buffer[len] = if (machine.pixel(x * scale, y * scale)) '#' else '.';
            len += 1;
        }
        buffer[len] = '\n';
        len += 1;
    }
    return buffer[0..len];
}
