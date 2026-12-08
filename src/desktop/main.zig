//! Desktop entry point: `chip8 <rom>` runs a ROM in the terminal UI,
//! `chip8` alone offers the cartridges there, and `chip8 --headless <rom>`
//! runs a ROM without the UI and prints the final screen as text.
//! `--quirks` picks the interpreter the ROM was written for, and
//! `--hold-taps` holds a quick key tap until the program checks the key.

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

/// Reads the options and the ROM, then runs it in the terminal UI or
/// headless; without a ROM, offers the cartridges in the terminal UI.
pub fn main(init: std.process.Init) !void {
    // The arena lives as long as the process and is freed on exit, so nothing
    // read here needs a matching `free`.
    const arena = init.arena.allocator();
    const io = init.io;

    const args = try init.minimal.args.toSlice(arena);
    var rom_path: ?[]const u8 = null;
    var run_headless = false;
    // Octo's behaviour unless told otherwise, as in the browser page: most
    // programs of the last decade, the CHIP-8 Archive's among them, were
    // written in Octo and expect it. `--quirks vip` runs the classic ones.
    var quirks: chip8.Quirks = .octo;
    var quirks_named = false;
    // Off unless asked for, as in Octo: a key counts only while it is down.
    var hold_taps = false;
    var index: usize = 1;
    while (index < args.len) : (index += 1) {
        const arg = args[index];
        if (std.mem.eql(u8, arg, "--headless")) {
            run_headless = true;
        } else if (std.mem.eql(u8, arg, "--hold-taps")) {
            hold_taps = true;
        } else if (std.mem.eql(u8, arg, "--quirks")) {
            index += 1;
            if (index == args.len) exitWithUsage(args[0]);
            quirks = profileNamed(args[index]) orelse exitWithUsage(args[0]);
            quirks_named = true;
        } else if (rom_path == null and !std.mem.startsWith(u8, arg, "-")) {
            rom_path = arg;
        } else {
            exitWithUsage(args[0]);
        }
    }
    // The headless runner reads no keys.
    if (run_headless and hold_taps) exitWithUsage(args[0]);
    // Each cartridge brings its own quirks, and the headless runner needs a ROM.
    const path = rom_path orelse {
        if (run_headless or quirks_named) exitWithUsage(args[0]);
        return tui.run(io, init.gpa, arena, init.environ_map, .cartridges, hold_taps);
    };

    // The limit is one byte past the largest ROM that fits, so an oversized
    // file stops the read with `StreamTooLong` instead of being loaded whole.
    const rom = Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(Machine.max_rom_size + 1)) catch |err| switch (err) {
        error.StreamTooLong => std.process.fatal("{s}: too large, a ROM is at most {d} bytes", .{ path, Machine.max_rom_size }),
        else => std.process.fatal("cannot read {s}: {t}", .{ path, err }),
    };

    if (run_headless) {
        // The core has no randomness of its own: seed its generator from the OS.
        var seed: u64 = undefined;
        io.random(std.mem.asBytes(&seed));
        var machine: Machine = .init(seed, quirks);
        try machine.loadRom(rom);
        // The headless runner leaves the flags file alone, so what it prints
        // depends on the ROM and nothing else.
        try headless.run(io, &machine);
    } else {
        try tui.run(io, init.gpa, arena, init.environ_map, .{ .file = .{
            .rom = rom,
            .name = std.fs.path.basename(path),
            .quirks = quirks,
        } }, hold_taps);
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
        \\usage: {0s} [--quirks octo|vip|schip|schip-legacy] [--hold-taps] <rom.ch8>
        \\       {0s} --headless [--quirks octo|vip|schip|schip-legacy] <rom.ch8>
        \\       {0s} [--hold-taps]
        \\  without a ROM, the terminal UI offers the cartridges, games from the
        \\  CHIP-8 Archive
        \\  --quirks     the interpreter the ROM was written for: Octo (the
        \\               default), which most programs of the last decade expect,
        \\               the COSMAC VIP, for classic programs, SUPER-CHIP as modern
        \\               interpreters run it, or SUPER-CHIP 1.1 as it ran on the
        \\               HP 48
        \\  --hold-taps  holds a quick key tap until the program checks the key,
        \\               for games that look at the keys every few frames; T turns
        \\               it on and off during a game
        \\
    , .{program});
    std.process.exit(2);
}

test {
    // Zig compiles, and so runs, only the tests of files something references;
    // this pulls the frontend's tested files into `zig build test`.
    _ = @import("Buzzer.zig");
    _ = @import("debugger.zig");
    _ = @import("FlagStore.zig");
    _ = @import("FrameText.zig");
    _ = @import("Keypad.zig");
    _ = @import("Picker.zig");
    _ = @import("Runner.zig");
    _ = @import("tui.zig");
}
