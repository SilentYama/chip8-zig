//! Desktop entry point: `chip8 <rom>` runs a ROM in the terminal UI,
//! `chip8 --headless <rom>` runs it without one and prints the final screen
//! as text. `--quirks` picks the interpreter the ROM was written for.

const std = @import("std");
const Io = std.Io;
const chip8 = @import("chip8");
const vaxis = @import("vaxis");
const FlagStore = @import("FlagStore.zig");
const headless = @import("headless.zig");
const tui = @import("tui.zig");

const Machine = chip8.Machine;

/// On a panic, put the terminal back in its normal mode before the usual
/// panic report; otherwise the shell would be left on the alternate screen,
/// with raw input and no cursor.
pub const panic = vaxis.Panic;

/// Reads the options and the ROM, then runs it in the terminal UI or headless.
pub fn main(init: std.process.Init) !void {
    // The arena lives as long as the process and is freed on exit, so nothing
    // read here needs a matching `free`.
    const arena = init.arena.allocator();
    const io = init.io;

    const args = try init.minimal.args.toSlice(arena);
    var rom_path: ?[]const u8 = null;
    var run_headless = false;
    // The original interpreter's behaviour unless told otherwise: what most
    // classic programs, and the ones found without a note on their target,
    // were written for.
    var quirks: chip8.Quirks = .cosmac_vip;
    var index: usize = 1;
    while (index < args.len) : (index += 1) {
        const arg = args[index];
        if (std.mem.eql(u8, arg, "--headless")) {
            run_headless = true;
        } else if (std.mem.eql(u8, arg, "--quirks")) {
            index += 1;
            if (index == args.len) exitWithUsage(args[0]);
            quirks = profileNamed(args[index]) orelse exitWithUsage(args[0]);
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
        error.StreamTooLong => std.process.fatal("{s}: too large, a ROM is at most {d} bytes", .{ path, Machine.max_rom_size }),
        else => std.process.fatal("cannot read {s}: {t}", .{ path, err }),
    };

    // The core has no randomness of its own: seed its generator from the OS.
    var seed: u64 = undefined;
    io.random(std.mem.asBytes(&seed));

    var machine: Machine = .init(seed, quirks);
    try machine.loadRom(rom);

    if (run_headless) {
        // The headless runner leaves the flags file alone, so what it prints
        // depends on the ROM and nothing else.
        try headless.run(io, &machine);
    } else {
        var flag_store: FlagStore = try .init(arena, init.environ_map, rom);
        flag_store.load(io, &machine.flags);
        try tui.run(io, init.gpa, init.environ_map, &machine, std.fs.path.basename(path), &flag_store);
        // Reported here, once the terminal is back to normal.
        if (flag_store.save_error) |err| {
            std.debug.print("could not save the flags to {s}: {t}\n", .{ flag_store.path.?, err });
        }
    }
}

/// The quirk profile a `--quirks` value names, or null for an unknown name.
fn profileNamed(name: []const u8) ?chip8.Quirks {
    if (std.mem.eql(u8, name, "vip")) return .cosmac_vip;
    if (std.mem.eql(u8, name, "octo")) return .octo;
    if (std.mem.eql(u8, name, "schip")) return .superchip;
    if (std.mem.eql(u8, name, "schip-legacy")) return .superchip_legacy;
    return null;
}

fn exitWithUsage(program: []const u8) noreturn {
    std.debug.print(
        \\usage: {s} [--headless] [--quirks vip|octo|schip|schip-legacy] <rom.ch8>
        \\  --quirks  the interpreter the ROM was written for: the COSMAC VIP (the
        \\            default), Octo, which most programs of the last decade
        \\            expect, SUPER-CHIP as modern interpreters run it, or
        \\            SUPER-CHIP 1.1 as it ran on the HP 48
        \\
    , .{program});
    std.process.exit(2);
}

test {
    // Zig compiles, and so runs, only the tests of files something references;
    // this pulls the frontend's tested files into `zig build test`.
    _ = @import("Buzzer.zig");
    _ = @import("FlagStore.zig");
    _ = @import("Keypad.zig");
}
