//! Desktop entry point.
//!
//! There is no window yet, so this is a headless runner: it loads a ROM, runs
//! it for a fixed number of instructions, then prints the screen to the
//! terminal as text. That is enough to check the first test ROMs, which draw
//! their result once and then loop forever.

const std = @import("std");
const Io = std.Io;
const chip8 = @import("chip8");

const Machine = chip8.Machine;

/// How many instructions to run before printing the screen. Test ROMs end in
/// an endless jump, so the runner needs its own point to stop.
const max_steps = 10_000;

/// Instructions between two 60 Hz timer ticks: 11 per tick is about 660
/// instructions per second, close to the speed of the original interpreter.
const steps_per_tick = 11;

pub fn main(init: std.process.Init) !void {
    // The arena lives as long as the process and is freed on exit, so nothing
    // read here needs a matching `free`.
    const arena = init.arena.allocator();
    const io = init.io;

    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) {
        std.debug.print("usage: {s} <rom.ch8>\n", .{args[0]});
        std.process.exit(2);
    }
    const rom_path = args[1];

    // The limit is one byte past the largest ROM that fits, so an oversized
    // file stops the read with `StreamTooLong` instead of being loaded whole.
    const rom = Io.Dir.cwd().readFileAlloc(io, rom_path, arena, .limited(Machine.max_rom_size + 1)) catch |err| switch (err) {
        error.StreamTooLong => std.process.fatal("{s}: too large, a CHIP-8 ROM is at most {d} bytes", .{ rom_path, Machine.max_rom_size }),
        else => std.process.fatal("cannot read {s}: {t}", .{ rom_path, err }),
    };

    // The core has no randomness of its own: seed its generator from the OS.
    var seed: u64 = undefined;
    io.random(std.mem.asBytes(&seed));

    var machine: Machine = .init(seed);
    try machine.loadRom(rom);

    var steps: usize = 0;
    while (steps < max_steps) : (steps += 1) {
        if (steps % steps_per_tick == 0) machine.tickTimers();
        machine.step() catch |err| {
            // A failed step leaves `pc` on the failing instruction, so the
            // address and the opcode printed are the ones that failed.
            const reason = switch (err) {
                error.UnimplementedOpcode => "is not implemented yet",
                error.InvalidOpcode => "is not a CHIP-8 instruction",
                error.MachineCodeCall => "calls COSMAC VIP machine code, which an emulator cannot run",
                error.StackOverflow => "calls a subroutine, but the stack is full",
                error.StackUnderflow => "returns from a subroutine, but none was called",
            };
            std.debug.print("stopped at 0x{X:0>3}: opcode {X:0>4} {s}\n", .{ machine.pc, machine.fetch().raw(), reason });
            break;
        };
    }
    std.debug.print("ran {d} instructions\n", .{steps});

    var stdout_buffer: [4096]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;
    try printScreen(&machine, stdout);
    try stdout.flush();
}

/// Writes the screen as text, `#` for a lit pixel, inside a frame that shows
/// where the 64x32 area ends.
fn printScreen(machine: *const Machine, writer: *Io.Writer) Io.Writer.Error!void {
    try writer.writeByte('+');
    try writer.splatByteAll('-', Machine.display_width);
    try writer.writeAll("+\n");
    for (0..Machine.display_height) |y| {
        try writer.writeByte('|');
        for (0..Machine.display_width) |x| {
            try writer.writeByte(if (machine.pixel(x, y)) '#' else ' ');
        }
        try writer.writeAll("|\n");
    }
    try writer.writeByte('+');
    try writer.splatByteAll('-', Machine.display_width);
    try writer.writeAll("+\n");
}
