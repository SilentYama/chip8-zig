//! Desktop entry point: `chip8 <rom>` runs a ROM in the terminal UI,
//! `chip8 --headless <rom>` runs it without one and prints the final screen
//! as text.

const std = @import("std");
const Io = std.Io;
const chip8 = @import("chip8");
const vaxis = @import("vaxis");
const headless = @import("headless.zig");
const tui = @import("tui.zig");

const Machine = chip8.Machine;

/// On a panic, put the terminal back in its normal mode before the usual
/// panic report; otherwise the shell would be left on the alternate screen,
/// with raw input and no cursor.
pub const panic = vaxis.Panic;

pub fn main(init: std.process.Init) !void {
    // The arena lives as long as the process and is freed on exit, so nothing
    // read here needs a matching `free`.
    const arena = init.arena.allocator();
    const io = init.io;

    const args = try init.minimal.args.toSlice(arena);
    var rom_path: ?[]const u8 = null;
    var run_headless = false;
    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--headless")) {
            run_headless = true;
        } else if (rom_path == null and !std.mem.startsWith(u8, arg, "-")) {
            rom_path = arg;
        } else {
            exitWithUsage(args[0]);
        }
    }
    const path = rom_path orelse exitWithUsage(args[0]);

    // The limit is one byte past the largest ROM that fits, so an oversized
    // file stops the read with `StreamTooLong` instead of being loaded whole.
    const rom = Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(Machine.max_rom_size + 1)) catch |err| switch (err) {
        error.StreamTooLong => std.process.fatal("{s}: too large, a CHIP-8 ROM is at most {d} bytes", .{ path, Machine.max_rom_size }),
        else => std.process.fatal("cannot read {s}: {t}", .{ path, err }),
    };

    // The core has no randomness of its own: seed its generator from the OS.
    var seed: u64 = undefined;
    io.random(std.mem.asBytes(&seed));

    var machine: Machine = .init(seed);
    try machine.loadRom(rom);

    if (run_headless) {
        try headless.run(io, &machine);
    } else {
        try tui.run(io, init.gpa, init.environ_map, &machine, std.fs.path.basename(path));
    }
}

fn exitWithUsage(program: []const u8) noreturn {
    std.debug.print("usage: {s} [--headless] <rom.ch8>\n", .{program});
    std.process.exit(2);
}

test {
    // Zig compiles, and so runs, only the tests of files something references;
    // this pulls the frontend's tested files into `zig build test`.
    _ = @import("Buzzer.zig");
    _ = @import("Keypad.zig");
}
