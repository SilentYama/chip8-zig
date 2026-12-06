//! The CHIP-8 machine: memory, registers, stack, timers, screen and keypad,
//! plus the fetch-decode-execute step that drives them.
//!
//! This file is itself the `Machine` struct (Zig's file-as-struct convention):
//! the fields declared below are the machine's fields, and
//! `@import("Machine.zig")` is the type.
//!
//! The machine never touches the operating system: it does not allocate, read
//! files, look at a clock or draw randomness of its own. The frontend hands it
//! the ROM bytes, a random seed, the key states and a 60 Hz timer tick, and
//! reads back the screen and the buzzer state. That is what lets the same code
//! run on the desktop, in a browser and in deterministic tests.

const std = @import("std");
const font = @import("font.zig");
const Instruction = @import("instruction.zig").Instruction;

const Machine = @This();

/// Total memory: 4 KiB, the full range of a 12-bit address.
pub const memory_size = 4096;

/// Where programs are loaded and where execution starts. On the original
/// COSMAC VIP the 512 bytes below held the interpreter itself; emulators
/// keep only the font there.
pub const program_start = 0x200;

/// The largest ROM that fits between `program_start` and the end of memory.
pub const max_rom_size = memory_size - program_start;

pub const display_width = 64;
pub const display_height = 32;

/// How many nested subroutine calls fit. The COSMAC VIP had room for 12 return
/// addresses; 16 is what most modern references and test ROMs assume.
pub const stack_depth = 16;

comptime {
    // SAFETY: the font must sit below the program area, or loading a ROM would overwrite it.
    std.debug.assert(font.address + font.data.len <= program_start);
}

/// What `step` can fail with. When it fails, the machine is left as it was
/// before the instruction, so a frontend can show where execution stopped.
pub const StepError = error{
    /// A valid instruction that this emulator does not execute yet.
    UnimplementedOpcode,
};

pub const LoadError = error{
    /// The ROM is larger than the memory after `program_start`.
    RomTooLarge,
};

/// Main memory: the font at `font.address`, the program from `program_start`.
memory: [memory_size]u8,
/// The 16 general purpose registers V0-VF. VF doubles as the flag register
/// (carry, borrow, sprite collision), so programs should not keep data in it.
v: [16]u8,
/// The index register I, which points into memory for sprites, BCD output and
/// register dumps. It is 16 bits wide even though addresses are 12 bits.
i: u16,
/// Program counter: the address of the next instruction. Being a `u12`, it
/// wraps at the end of memory instead of running past it, like the real
/// 12-bit address bus.
pc: u12,
/// Return addresses pushed by 2NNN (call) and popped by 00EE (return).
stack: [stack_depth]u12,
/// How many return addresses are on `stack` right now.
sp: u8,
/// Counts down at 60 Hz while above zero; programs read it to time events.
delay_timer: u8,
/// Counts down at 60 Hz while above zero; the buzzer sounds until it hits zero.
sound_timer: u8,
/// The screen, row by row from the top left corner, one bool per pixel
/// (true when lit).
display: [display_width * display_height]bool,
/// The hexadecimal keypad, indexed by key 0x0-0xF (true while held down).
keys: [16]bool,
/// Random source for CXNN. The frontend picks the seed, so a test can replay
/// a run exactly.
prng: std.Random.DefaultPrng,

/// A machine just switched on: all memory clear except the font, every
/// register at zero, execution about to start at `program_start`.
pub fn init(seed: u64) Machine {
    var machine: Machine = .{
        .memory = @splat(0),
        .v = @splat(0),
        .i = 0,
        .pc = program_start,
        .stack = @splat(0),
        .sp = 0,
        .delay_timer = 0,
        .sound_timer = 0,
        .display = @splat(false),
        .keys = @splat(false),
        .prng = .init(seed),
    };
    @memcpy(machine.memory[font.address..][0..font.data.len], &font.data);
    return machine;
}

/// Copies a ROM image into memory at `program_start`. Meant to be called once,
/// on a machine fresh from `init`.
pub fn loadRom(self: *Machine, rom: []const u8) LoadError!void {
    if (rom.len > max_rom_size) return error.RomTooLarge;
    @memcpy(self.memory[program_start..][0..rom.len], rom);
}

/// The instruction at `pc`, read without moving `pc`. Instructions are two
/// bytes, high byte first (big-endian).
pub fn fetch(self: *const Machine) Instruction {
    const high: u16 = self.memory[self.pc];
    // `+%` wraps instead of trapping, so an instruction split across the end
    // of memory reads its second byte from address 0, as the hardware would.
    const low: u16 = self.memory[self.pc +% 1];
    return .decode(high << 8 | low);
}

/// Runs one instruction: fetches it, moves `pc` past it, then executes it.
/// If execution fails, `pc` goes back to the failing instruction, so `fetch`
/// returns it again and the frontend can report it.
pub fn step(self: *Machine) StepError!void {
    const start_pc = self.pc;
    errdefer self.pc = start_pc;

    const instruction = self.fetch();
    self.pc +%= 2;
    try self.execute(instruction);
}

/// Counts both timers down by one. The frontend calls this 60 times per
/// second, however many instructions it runs in between.
pub fn tickTimers(self: *Machine) void {
    if (self.delay_timer > 0) self.delay_timer -= 1;
    if (self.sound_timer > 0) self.sound_timer -= 1;
}

/// Whether the buzzer should be sounding right now.
pub fn isBeeping(self: *const Machine) bool {
    return self.sound_timer > 0;
}

/// Whether the pixel at column `x`, row `y` is lit.
pub fn pixel(self: *const Machine, x: usize, y: usize) bool {
    return self.display[y * display_width + x];
}

/// Records that keypad key `key` was pressed or released.
pub fn setKey(self: *Machine, key: u4, pressed: bool) void {
    self.keys[key] = pressed;
}

/// Executes one decoded instruction. By now `pc` already points past it,
/// which is the address jumps, calls and skips work from.
fn execute(self: *Machine, instruction: Instruction) StepError!void {
    _ = self;
    // TODO: implement the instruction groups; every arm below still reports its instruction as unimplemented.
    switch (instruction.group) {
        // 00E0 clears the screen, 00EE returns from a subroutine. 0NNN, a call
        // into COSMAC VIP machine code, cannot be emulated and is ignored.
        0x0 => return error.UnimplementedOpcode,
        // 1NNN jumps to NNN.
        0x1 => return error.UnimplementedOpcode,
        // 2NNN calls the subroutine at NNN.
        0x2 => return error.UnimplementedOpcode,
        // 3XNN skips the next instruction if VX == NN.
        0x3 => return error.UnimplementedOpcode,
        // 4XNN skips the next instruction if VX != NN.
        0x4 => return error.UnimplementedOpcode,
        // 5XY0 skips the next instruction if VX == VY.
        0x5 => return error.UnimplementedOpcode,
        // 6XNN sets VX = NN.
        0x6 => return error.UnimplementedOpcode,
        // 7XNN adds NN to VX, leaving the carry flag VF alone.
        0x7 => return error.UnimplementedOpcode,
        // 8XY0-8XYE: arithmetic and logic between VX and VY, chosen by N.
        0x8 => return error.UnimplementedOpcode,
        // 9XY0 skips the next instruction if VX != VY.
        0x9 => return error.UnimplementedOpcode,
        // ANNN sets I = NNN.
        0xA => return error.UnimplementedOpcode,
        // BNNN jumps to NNN + V0.
        0xB => return error.UnimplementedOpcode,
        // CXNN sets VX to a random byte masked with NN.
        0xC => return error.UnimplementedOpcode,
        // DXYN draws the N-row sprite at I to (VX, VY); VF = 1 if a lit pixel was erased.
        0xD => return error.UnimplementedOpcode,
        // EX9E / EXA1 skip the next instruction if the key in VX is / is not held.
        0xE => return error.UnimplementedOpcode,
        // FX07-FX65: timers, waiting for a key, I arithmetic, font, BCD, register dump and load.
        0xF => return error.UnimplementedOpcode,
    }
}

const testing = std.testing;

test "init loads the font and points pc at the program" {
    const machine: Machine = .init(0);
    try testing.expectEqualSlices(u8, &font.data, machine.memory[font.address..][0..font.data.len]);
    try testing.expectEqual(@as(u12, program_start), machine.pc);
}

test "loadRom copies the ROM to the program area" {
    var machine: Machine = .init(0);
    try machine.loadRom(&.{ 0x12, 0x34, 0x56 });
    try testing.expectEqualSlices(u8, &.{ 0x12, 0x34, 0x56 }, machine.memory[program_start..][0..3]);
}

test "loadRom refuses a ROM larger than memory" {
    var machine: Machine = .init(0);
    const rom: [max_rom_size + 1]u8 = @splat(0);
    try testing.expectError(error.RomTooLarge, machine.loadRom(&rom));
}

test "fetch reads two bytes big-endian and wraps at the end of memory" {
    var machine: Machine = .init(0);
    try machine.loadRom(&.{ 0xA2, 0xF0 });
    try testing.expectEqual(@as(u16, 0xA2F0), machine.fetch().raw());

    machine.memory[memory_size - 1] = 0x12;
    machine.memory[0] = 0x34;
    machine.pc = memory_size - 1;
    try testing.expectEqual(@as(u16, 0x1234), machine.fetch().raw());
}

test "a failed step leaves pc on the failing instruction" {
    var machine: Machine = .init(0);
    try machine.loadRom(&.{ 0x00, 0xE0 });
    try testing.expectError(error.UnimplementedOpcode, machine.step());
    try testing.expectEqual(@as(u12, program_start), machine.pc);
}

test "tickTimers counts down and stops at zero" {
    var machine: Machine = .init(0);
    machine.delay_timer = 2;
    machine.sound_timer = 1;
    try testing.expect(machine.isBeeping());

    machine.tickTimers();
    try testing.expectEqual(@as(u8, 1), machine.delay_timer);
    try testing.expect(!machine.isBeeping());

    machine.tickTimers();
    machine.tickTimers();
    try testing.expectEqual(@as(u8, 0), machine.delay_timer);
    try testing.expectEqual(@as(u8, 0), machine.sound_timer);
}
