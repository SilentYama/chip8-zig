//! The headless runner, `chip8 --headless <rom>`: runs the ROM for a fixed
//! number of instructions with no terminal UI, then prints the screen to
//! standard output as text. The test ROMs draw their result once and then
//! loop forever, so their final screen is the result to check.

const std = @import("std");
const Io = std.Io;
const chip8 = @import("chip8");
const shared = @import("shared.zig");

const Display = chip8.Display;
const Machine = chip8.Machine;

/// How many instructions to run before printing the screen. Test ROMs end in
/// an endless jump, so the runner needs its own point to stop.
const max_steps = 10_000;

/// Runs `machine`, already loaded with a ROM, then prints its screen. The
/// count of instructions run, and why the machine stopped early if it did, go
/// to standard error, so standard output holds the screen alone.
pub fn run(io: Io, machine: *Machine) !void {
    var steps: usize = 0;
    while (steps < max_steps) : (steps += 1) {
        if (steps % shared.default_speed == 0) machine.tickTimers();
        machine.step() catch |err| {
            // A failed step leaves `pc` on the failing instruction, so the
            // address and the opcode printed are the ones that failed.
            std.debug.print("stopped at 0x{X:0>3}: opcode {X:0>4} {s}\n", .{ machine.pc, machine.fetch().raw(), shared.stopReason(err) });
            break;
        };
    }
    std.debug.print("ran {d} instructions\n", .{steps});

    var stdout_buffer: [4096]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;
    try printScreen(machine, stdout);
    try stdout.flush();
}

/// Writes the screen as text, `#` for a lit pixel, inside a frame that shows
/// where the screen ends: the 64x32 lores picture if the screen fits it,
/// every 128x64 hires pixel otherwise. XO-CHIP's other two colours are `+`, a
/// pixel on the second plane alone, and `@`, one on both.
fn printScreen(machine: *const Machine, writer: *Io.Writer) Io.Writer.Error!void {
    const display = &machine.display;
    const lores = display.fitsLores();
    const width: usize = if (lores) Display.lores_width else Display.hires_width;
    const height: usize = if (lores) Display.lores_height else Display.hires_height;
    // Hires pixels per side of a pixel printed: a lores pixel covers a 2x2
    // block, and is read from its top left hires pixel.
    const scale: usize = if (lores) 2 else 1;

    try writer.writeByte('+');
    try writer.splatByteAll('-', width);
    try writer.writeAll("+\n");
    for (0..height) |y| {
        try writer.writeByte('|');
        for (0..width) |x| {
            try writer.writeByte(" #+@"[display.color(x * scale, y * scale)]);
        }
        try writer.writeAll("|\n");
    }
    try writer.writeByte('+');
    try writer.splatByteAll('-', width);
    try writer.writeAll("+\n");
}
