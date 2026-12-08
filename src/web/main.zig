//! Browser frontend, the WebAssembly side: one machine in static memory, and
//! the functions the page's JavaScript calls to drive it.
//!
//! The core never allocates, so neither does this module: the machine and
//! the ROM buffer are globals, and JavaScript reaches them through pointers
//! into the module's linear memory. JavaScript owns the clock, the keyboard,
//! the canvas and the audio, and calls `runFrame` 60 times per second.

const chip8 = @import("chip8");
const attract = @import("cartridges").attract;

const Display = chip8.Display;
const Machine = chip8.Machine;

/// The machine the page shows. `load` replaces it with a fresh one.
var machine: Machine = .init(0, .cosmac_vip);

/// Where JavaScript writes a ROM's bytes before calling `load`.
var rom_buffer: [Machine.max_rom_size]u8 = undefined;

/// The newest platform among the instructions the program has run, which the
/// page shows as the program's own. Watching what runs, rather than scanning
/// the ROM, keeps data that looks like an instruction out of it: of the
/// CHIP-8 Archive's programs, all but one show their platform this way
/// within ten seconds, most in the first.
var platform_seen: chip8.Platform = .chip8;

/// What `runFrame` returns: 0 while the machine runs, otherwise why it
/// stopped. The values match the messages in the page's JavaScript.
const Status = enum(u32) {
    running = 0,
    invalid_opcode = 1,
    machine_code_call = 2,
    stack_overflow = 3,
    stack_underflow = 4,
    exited = 5,
};

/// Address of the ROM buffer, for JavaScript to copy a ROM into.
export fn romBuffer() [*]u8 {
    return &rom_buffer;
}

/// Size of the ROM buffer: the largest ROM that fits in memory.
export fn romBufferSize() u32 {
    return rom_buffer.len;
}

/// Starts a fresh machine with the first `length` bytes of the ROM buffer as
/// its program, `seed` for its random number generator and `quirks` for the
/// behaviours that differ between interpreters, packed one bit per setting as
/// `chip8.Quirks` lays them out (bit 0 vf_reset, up to bit 9 lores_dxy0_8x16).
/// Returns false if `length` is larger than the buffer.
export fn load(length: u32, seed: u32, quirks: u32) bool {
    if (length > rom_buffer.len) return false;
    machine = .init(seed, .fromBits(@truncate(quirks)));
    platform_seen = .chip8;
    // Cannot fail: `length` fits in the program area, checked above.
    machine.loadRom(rom_buffer[0..length]) catch unreachable;
    return true;
}

/// The quirk settings of one of the core's profiles, packed as `load` takes
/// them: 0 for Octo, 1 for the COSMAC VIP, 2 for SUPER-CHIP as modern
/// interpreters run it, 3 for SUPER-CHIP 1.1 on the HP 48. `PROFILES` in
/// main.js names them in this order, so change them together.
export fn profileQuirks(index: u32) u32 {
    const profiles = [_]chip8.Quirks{ .octo, .cosmac_vip, .superchip, .superchip_legacy };
    return profiles[@min(index, profiles.len - 1)].toBits();
}

/// Starts a fresh machine running the attract screen (src/cartridges/attract.zig),
/// the console's own program, until `load` starts one of the user's.
export fn loadAttract() void {
    machine = .init(0, attract.quirks);
    platform_seen = .chip8;
    // Cannot fail: the program is a little over a kilobyte.
    machine.loadRom(attract.hires.rom) catch unreachable;
}

/// Instructions per frame to run the attract screen at.
export fn attractSpeed() u32 {
    return attract.speed;
}

/// Runs `instructions` instructions, then ticks the timers once: one 60 Hz
/// frame. Stops early at a failing instruction, which stays at `pc`.
export fn runFrame(instructions: u32) Status {
    for (0..instructions) |_| {
        // Read before the step moves `pc` past it; it counts once it has run.
        const instruction = machine.fetch();
        machine.step() catch |err| return switch (err) {
            error.InvalidOpcode => .invalid_opcode,
            error.MachineCodeCall => .machine_code_call,
            error.StackOverflow => .stack_overflow,
            error.StackUnderflow => .stack_underflow,
            error.Exited => .exited,
        };
        platform_seen = platform_seen.newer(instruction.platform());
    }
    machine.tickTimers();
    return .running;
}

/// The newest platform among the instructions the program has run: 0 for
/// CHIP-8, 1 for SUPER-CHIP, 2 for XO-CHIP. `PLATFORMS` in main.js lists them
/// in this order, so change them together.
export fn platform() u32 {
    return @backingInt(platform_seen);
}

/// Records that keypad key `key` (0x0-0xF) was pressed or released. Keys
/// outside that range are ignored.
export fn setKey(key: u32, pressed: bool) void {
    if (key > 0xF) return;
    machine.setKey(@intCast(key), pressed);
}

/// Turns on or off, for the program loaded, holding a quick tap until the
/// program checks the key (`Machine.hold_taps`). Each `load` starts it off.
export fn setHoldTaps(on: bool) void {
    machine.setHoldTaps(on);
}

/// Address of the screen's plane `index`, 0 or 1: `screenWidth() *
/// screenHeight()` bytes, row by row from the top left corner, 1 where the
/// plane is lit and 0 elsewhere. A pixel's colour is its byte in the first
/// plane plus twice its byte in the second. The planes hold hires pixels, so
/// a lores picture shows each of its pixels as 2x2.
export fn plane(index: u32) [*]const u8 {
    // A bool is one byte holding 0 or 1, so a plane reads as bytes.
    comptime {
        if (@sizeOf(bool) != 1) @compileError("the plane export needs one byte per pixel");
    }
    return @ptrCast(&machine.display.planes[index & 1]);
}

/// Width of the screen in hires pixels, 128; the canvas in index.html is as wide.
export fn screenWidth() u32 {
    return Display.hires_width;
}

/// Height of the screen in hires pixels, 64; the canvas in index.html is as tall.
export fn screenHeight() u32 {
    return Display.hires_height;
}

/// Address of the flag registers, `flagCount()` bytes, which FX75 writes and
/// FX85 reads. The page fills them after `load` with what the program saved
/// before, and saves them when `takeFlagsSaved` says they changed.
export fn flags() [*]u8 {
    return &machine.flags;
}

/// How many flag registers there are.
export fn flagCount() u32 {
    return Machine.flag_count;
}

/// Whether FX75 has changed the flags since the last call.
export fn takeFlagsSaved() bool {
    const saved = machine.flags_saved;
    machine.flags_saved = false;
    return saved;
}

/// Whether the screen is in SUPER-CHIP's 128x64 hires mode.
export fn isHires() bool {
    return machine.display.hires;
}

/// Whether the program has loaded an audio pattern with F002 (XO-CHIP).
/// Until it does, the page sounds the buzzer as a plain tone.
export fn hasPattern() bool {
    return machine.audio_pattern != null;
}

/// Sixteen zero bytes, what `pattern` points at before there is a pattern.
const no_pattern: [16]u8 = @splat(0);

/// Address of the audio pattern's 16 bytes, 128 one-bit samples.
export fn pattern() [*]const u8 {
    if (machine.audio_pattern) |*bytes| return bytes;
    return &no_pattern;
}

/// The pitch the audio pattern plays at: 4000 * 2^((pitch - 64) / 48)
/// samples per second.
export fn pitch() u32 {
    return machine.pitch;
}

/// Whether the buzzer should be sounding right now.
export fn isBeeping() bool {
    return machine.isBeeping();
}

/// The program counter, which a stopped machine leaves on the failing
/// instruction, for the page's error message.
export fn pc() u32 {
    return machine.pc;
}

/// The instruction at `pc`, for the page's error message.
export fn opcode() u32 {
    return machine.fetch().raw();
}
