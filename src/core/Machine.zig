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
const Quirks = @import("quirks.zig").Quirks;

const Machine = @This();

/// Total memory: 4 KiB, the full range of a 12-bit address.
pub const memory_size = 4096;

/// Where programs are loaded and where execution starts. On the original
/// COSMAC VIP the 512 bytes below held the interpreter itself; emulators
/// keep only the font there.
pub const program_start = 0x200;

/// The largest ROM that fits between `program_start` and the end of memory.
pub const max_rom_size = memory_size - program_start;

/// The screen in hires pixels, SUPER-CHIP's 128x64: the size of `display`.
/// CHIP-8's 64x32 lores picture fills it too, each of its pixels a 2x2 block.
pub const hires_width = 128;
pub const hires_height = 64;

/// The lores picture, CHIP-8's own resolution.
pub const lores_width = 64;
pub const lores_height = 32;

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
    /// A word that is not a CHIP-8 instruction, such as 5XY1.
    InvalidOpcode,
    /// 0NNN: a call into a routine written in the machine code of the COSMAC
    /// VIP's own processor, which only the original hardware could run.
    MachineCodeCall,
    /// 2NNN with `stack_depth` calls already nested: no room for the return address.
    StackOverflow,
    /// 00EE with no subroutine call to return from.
    StackUnderflow,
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
/// The screen in hires pixels, row by row from the top left corner, one bool
/// per pixel (true when lit). Each pixel of the 64x32 lores picture is a 2x2
/// block here, as on the HP 48's screen, so the one buffer will also serve
/// SUPER-CHIP's hires mode and its scrolling by half a lores pixel.
display: [hires_width * hires_height]bool,
/// The hexadecimal keypad, indexed by key 0x0-0xF (true while held down).
keys: [16]bool,
/// The key that FX0A has seen pressed and now waits to see released, or
/// null when no FX0A is waiting on a key.
pending_key: ?u4,
/// Whether a display frame has begun since the last sprite was drawn. With
/// the `display_wait` quirk, DXYN draws only then, which allows one sprite
/// per frame; `tickTimers` marks each new frame.
display_ready: bool,
/// The behaviours this machine follows where interpreters differ.
quirks: Quirks,
/// Random source for CXNN. The frontend picks the seed, so a test can replay
/// a run exactly.
prng: std.Random.DefaultPrng,

/// A machine just switched on: all memory clear except the font, every
/// register at zero, execution about to start at `program_start`. `quirks`
/// is the interpreter to behave like, such as `.cosmac_vip`.
pub fn init(seed: u64, quirks: Quirks) Machine {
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
        .pending_key = null,
        .display_ready = true,
        .quirks = quirks,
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

/// Counts both timers down by one and starts a new display frame. The
/// frontend calls this 60 times per second, however many instructions it
/// runs in between.
pub fn tickTimers(self: *Machine) void {
    if (self.delay_timer > 0) self.delay_timer -= 1;
    if (self.sound_timer > 0) self.sound_timer -= 1;
    self.display_ready = true;
}

/// Whether the buzzer should be sounding right now.
pub fn isBeeping(self: *const Machine) bool {
    return self.sound_timer > 0;
}

/// Whether the hires pixel at column `x`, row `y` is lit.
pub fn pixel(self: *const Machine, x: usize, y: usize) bool {
    return self.display[y * hires_width + x];
}

/// Whether the screen can be shown at 64x32 with nothing lost: every 2x2
/// block of hires pixels is all lit or all dark, as lores drawing leaves it.
/// A frontend short of room, or a text dump of the screen, can then show the
/// lores picture, in which pixel (x, y) is `pixel(2 * x, 2 * y)`.
pub fn fitsLores(self: *const Machine) bool {
    for (0..lores_height) |y| {
        for (0..lores_width) |x| {
            const lit = self.pixel(2 * x, 2 * y);
            if (self.pixel(2 * x + 1, 2 * y) != lit) return false;
            if (self.pixel(2 * x, 2 * y + 1) != lit) return false;
            if (self.pixel(2 * x + 1, 2 * y + 1) != lit) return false;
        }
    }
    return true;
}

/// Records that keypad key `key` was pressed or released.
pub fn setKey(self: *Machine, key: u4, pressed: bool) void {
    self.keys[key] = pressed;
}

/// Executes one decoded instruction. By now `pc` already points past it,
/// which is the address jumps, calls and skips work from.
fn execute(self: *Machine, instruction: Instruction) StepError!void {
    // SAFETY: a failing instruction must return its error before changing any state; `step` restores only `pc`.
    // That is what keeps the promise of `StepError`, that a failed step
    // leaves the machine as it was.

    switch (instruction.group) {
        // The 0 group is told apart by the whole word, not by its first nibble alone.
        0x0 => switch (instruction.raw()) {
            // 00E0 clears the screen.
            0x00E0 => self.display = @splat(false),
            // 00EE returns from a subroutine.
            0x00EE => try self.returnFromSubroutine(),
            // Any other 0NNN calls COSMAC VIP machine code.
            else => return error.MachineCodeCall,
        },
        // 1NNN jumps to NNN.
        0x1 => self.pc = instruction.nnn(),
        // 2NNN calls the subroutine at NNN.
        0x2 => try self.call(instruction.nnn()),
        // 3XNN skips the next instruction if VX == NN.
        0x3 => self.skipIf(self.v[instruction.x] == instruction.nn()),
        // 4XNN skips the next instruction if VX != NN.
        0x4 => self.skipIf(self.v[instruction.x] != instruction.nn()),
        // 5XY0 skips the next instruction if VX == VY. The last nibble must
        // be 0: 5XY1-5XYF are not CHIP-8 instructions.
        0x5 => {
            if (instruction.n != 0) return error.InvalidOpcode;
            self.skipIf(self.v[instruction.x] == self.v[instruction.y]);
        },
        // 6XNN sets VX = NN.
        0x6 => self.v[instruction.x] = instruction.nn(),
        // 7XNN adds NN to VX, leaving the carry flag VF alone: a sum past 255
        // wraps around (`+%=`) and the carry is simply lost.
        0x7 => self.v[instruction.x] +%= instruction.nn(),
        // 8XY0-8XYE: arithmetic and logic between VX and VY, chosen by N.
        0x8 => try self.arithmetic(instruction),
        // 9XY0 skips the next instruction if VX != VY. As with 5XY0, the
        // last nibble must be 0.
        0x9 => {
            if (instruction.n != 0) return error.InvalidOpcode;
            self.skipIf(self.v[instruction.x] != self.v[instruction.y]);
        },
        // ANNN sets I = NNN.
        0xA => self.i = instruction.nnn(),
        // BNNN jumps to NNN + V0, or with the `jump_with_vx` quirk reads as
        // BXNN, a jump to XNN + VX: the X of BXNN is the first digit of NNN.
        // The sum can pass the end of memory, and wraps to 12 bits like `pc`.
        0xB => {
            const offset = self.v[if (self.quirks.jump_with_vx) instruction.x else 0];
            self.pc = @truncate(@as(u16, instruction.nnn()) + offset);
        },
        // CXNN sets VX to a random byte masked with NN.
        0xC => self.v[instruction.x] = self.prng.random().int(u8) & instruction.nn(),
        // DXYN draws the N-row sprite at I to (VX, VY); VF = 1 if a lit pixel was erased.
        0xD => self.draw(instruction),
        // EX9E / EXA1 skip the next instruction if the key in VX is / is not held.
        0xE => {
            // Only the low nibble of VX names a key, so no value of VX can
            // index past the keypad.
            const held = self.keys[@as(u4, @truncate(self.v[instruction.x]))];
            switch (instruction.nn()) {
                0x9E => self.skipIf(held),
                0xA1 => self.skipIf(!held),
                else => return error.InvalidOpcode,
            }
        },
        // FX07-FX65: timers, waiting for a key, I arithmetic, font, BCD, register dump and load.
        0xF => try self.miscellaneous(instruction),
    }
}

/// 2NNN: pushes the return address on the stack, then jumps to `address`.
/// The return address is the instruction after the call, which is where `pc`
/// already points.
fn call(self: *Machine, address: u12) StepError!void {
    if (self.sp == stack_depth) return error.StackOverflow;
    self.stack[self.sp] = self.pc;
    self.sp += 1;
    self.pc = address;
}

/// 00EE: pops the return address pushed by the latest 2NNN and jumps to it.
fn returnFromSubroutine(self: *Machine) StepError!void {
    if (self.sp == 0) return error.StackUnderflow;
    self.sp -= 1;
    self.pc = self.stack[self.sp];
}

/// 8XYN: the arithmetic and logic group. N picks the operation between VX and
/// VY, and the result goes to VX.
///
/// Both operands are read before anything is written, so an operation whose
/// Y is F works on VF as it was before the instruction. The operations that
/// set a flag write VF last, so when X is F the flag overwrites the result,
/// as on the COSMAC VIP.
fn arithmetic(self: *Machine, instruction: Instruction) StepError!void {
    const x = instruction.x;
    const vx = self.v[x];
    const vy = self.v[instruction.y];

    switch (instruction.n) {
        // 8XY0 sets VX = VY.
        0x0 => self.v[x] = vy,
        // 8XY1, 8XY2 and 8XY3 set VX to VX OR, AND, XOR VY, and with the
        // `vf_reset` quirk also set VF to 0.
        0x1 => self.logic(x, vx | vy),
        0x2 => self.logic(x, vx & vy),
        0x3 => self.logic(x, vx ^ vy),
        // 8XY4 adds VY to VX; VF = 1 if the sum passed 255 and wrapped.
        0x4 => {
            const sum, const carry = @addWithOverflow(vx, vy);
            self.setWithFlag(x, sum, carry);
        },
        // 8XY5 sets VX = VX - VY and 8XY7 sets VX = VY - VX. VF is the
        // opposite of a borrow: 1 when the result did not go below zero,
        // 0 when it did and wrapped around from 255.
        0x5 => self.setWithFlag(x, vx -% vy, @intFromBool(vx >= vy)),
        0x7 => self.setWithFlag(x, vy -% vx, @intFromBool(vy >= vx)),
        // 8XY6 and 8XYE shift one bit right or left and store the result in
        // VX; VF gets the bit that was shifted out. The value shifted is VY
        // with the `shift_reads_vy` quirk, VX itself otherwise.
        0x6, 0xE => {
            const source = if (self.quirks.shift_reads_vy) vy else vx;
            if (instruction.n == 0x6) {
                self.setWithFlag(x, source >> 1, @truncate(source));
            } else {
                self.setWithFlag(x, source << 1, @intCast(source >> 7));
            }
        },
        // 8XY8-8XYD and 8XYF are not CHIP-8 instructions.
        else => return error.InvalidOpcode,
    }
}

/// Writes the result of OR, AND or XOR to VX, then resets VF if the
/// `vf_reset` quirk asks for it.
fn logic(self: *Machine, x: u4, result: u8) void {
    if (self.quirks.vf_reset) {
        self.setWithFlag(x, result, 0);
    } else {
        self.v[x] = result;
    }
}

/// Writes `result` to VX, then `flag` to VF. The order matters when X is F:
/// VF ends up holding the flag, and the result is lost.
fn setWithFlag(self: *Machine, x: u4, result: u8, flag: u1) void {
    self.v[x] = result;
    self.v[0xF] = flag;
}

/// FXNN: the instructions that pair VX with a timer, the keypad, I or
/// memory. NN picks the operation.
fn miscellaneous(self: *Machine, instruction: Instruction) StepError!void {
    const x = instruction.x;
    switch (instruction.nn()) {
        // FX07 sets VX to the delay timer.
        0x07 => self.v[x] = self.delay_timer,
        // FX0A waits for a key and puts it in VX.
        0x0A => self.waitForKey(x),
        // FX15 sets the delay timer to VX.
        0x15 => self.delay_timer = self.v[x],
        // FX18 sets the sound timer to VX: the buzzer sounds for VX/60 seconds.
        0x18 => self.sound_timer = self.v[x],
        // FX1E adds VX to I and leaves VF alone. I is 16 bits wide, so the
        // sum wraps at 16 bits, not at the end of memory.
        0x1E => self.i +%= self.v[x],
        // FX29 points I at the font glyph for the digit in the low nibble of VX.
        0x29 => self.i = font.glyphAddress(@truncate(self.v[x])),
        // FX33 writes VX in decimal to I, I+1 and I+2: hundreds, tens, ones.
        0x33 => {
            const value = self.v[x];
            self.byteAtI(0).* = value / 100;
            self.byteAtI(1).* = value / 10 % 10;
            self.byteAtI(2).* = value % 10;
        },
        // FX55 stores V0 through VX in memory from I, and FX65 loads them
        // back. With the `memory_increments_i` quirk both leave I just past
        // the last byte they touched, at I + X + 1.
        0x55 => {
            for (0..@as(usize, x) + 1) |r| self.byteAtI(r).* = self.v[r];
            if (self.quirks.memory_increments_i) self.i +%= @as(u16, x) + 1;
        },
        0x65 => {
            for (0..@as(usize, x) + 1) |r| self.v[r] = self.byteAtI(r).*;
            if (self.quirks.memory_increments_i) self.i +%= @as(u16, x) + 1;
        },
        else => return error.InvalidOpcode,
    }
}

/// FX0A: waits until a key is pressed and then released, and puts that key
/// in VX.
///
/// The machine never blocks, so while it waits the instruction moves `pc`
/// back onto itself and runs again at the next step; the timers keep counting
/// down in the meantime. The wait ends on the release, as on the COSMAC VIP,
/// so one long press cannot satisfy two FX0A in a row.
fn waitForKey(self: *Machine, x: u4) void {
    if (self.pending_key) |key| {
        if (!self.keys[key]) {
            self.v[x] = key;
            self.pending_key = null;
            return;
        }
    } else if (std.mem.findScalar(bool, &self.keys, true)) |key| {
        // With several keys held, the lowest one counts.
        self.pending_key = @intCast(key);
    }
    self.pc -%= 2;
}

/// The memory byte `offset` bytes past I. The address wraps at the end of
/// memory, like `fetch`, since I may hold any 16-bit value.
fn byteAtI(self: *Machine, offset: usize) *u8 {
    const address: u12 = @truncate(self.i + offset);
    return &self.memory[address];
}

/// Skips the next instruction when `condition` holds, for 3XNN, 4XNN, 5XY0
/// and 9XY0. Every CHIP-8 instruction is two bytes long, so skipping one
/// means moving `pc` two bytes further.
fn skipIf(self: *Machine, condition: bool) void {
    if (condition) self.pc +%= 2;
}

/// DXYN: draws the sprite of N rows stored at I, with its top left corner at
/// column VX, row VY, then sets VF to 1 if that turned off a lit pixel and to
/// 0 otherwise.
///
/// A sprite is 8 pixels wide and one byte per row, bit 7 being the leftmost
/// pixel. Drawing XORs it onto the screen: every set bit flips the pixel under
/// it, so drawing the same sprite twice in the same place erases it again,
/// which is how CHIP-8 programs move things. Games read VF as a collision
/// check, since a pixel turned off means two sprites overlapped.
///
/// With the `display_wait` quirk, a draw waits for a new display frame when
/// one sprite has already been drawn in this one: like FX0A, the instruction
/// moves `pc` back onto itself and runs again at the next step.
fn draw(self: *Machine, instruction: Instruction) void {
    if (self.quirks.display_wait) {
        if (!self.display_ready) {
            self.pc -%= 2;
            return;
        }
        self.display_ready = false;
    }

    // Read both coordinates before VF changes, because X or Y may be F itself.
    // They are lores pixels, and the starting position wraps around the
    // screen: x = 70 means column 6.
    const left = self.v[instruction.x] % lores_width;
    const top = self.v[instruction.y] % lores_height;

    var erased = false;
    for (0..instruction.n) |row| {
        // Rows past the bottom edge come back at the top with the
        // `wrap_sprites` quirk, and are cut off without it. A sprite is at
        // most 15 rows tall and 8 pixels wide, so one subtraction brings any
        // row or column back on screen.
        var y = top + row;
        if (y >= lores_height) {
            if (!self.quirks.wrap_sprites) break;
            y -= lores_height;
        }

        const sprite_row = self.byteAtI(row).*;

        for (0..8) |column| {
            var x = left + column;
            if (x >= lores_width) {
                if (!self.quirks.wrap_sprites) break;
                x -= lores_width;
            }

            // Bit 7 is column 0, bit 6 column 1, and so on.
            const bit = @as(u8, 0x80) >> @intCast(column);
            if (sprite_row & bit == 0) continue;

            if (self.flipLoresPixel(x, y)) erased = true;
        }
    }
    self.v[0xF] = @intFromBool(erased);
}

/// Flips the lores pixel at column `x`, row `y`, the 2x2 block of hires
/// pixels it covers, and returns whether it was lit. Each hires pixel of the
/// block flips on its own and the block counts as lit if any of them was,
/// which is what the HP 48 did once a half-pixel scroll had split a block.
fn flipLoresPixel(self: *Machine, x: usize, y: usize) bool {
    var was_lit = false;
    for (0..2) |dy| {
        for (0..2) |dx| {
            const index = (2 * y + dy) * hires_width + 2 * x + dx;
            if (self.display[index]) was_lit = true;
            self.display[index] = !self.display[index];
        }
    }
    return was_lit;
}

const testing = std.testing;

test "init loads the font and points pc at the program" {
    const machine: Machine = .init(0, .cosmac_vip);
    try testing.expectEqualSlices(u8, &font.data, machine.memory[font.address..][0..font.data.len]);
    try testing.expectEqual(@as(u12, program_start), machine.pc);
}

test "loadRom copies the ROM to the program area" {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(&.{ 0x12, 0x34, 0x56 });
    try testing.expectEqualSlices(u8, &.{ 0x12, 0x34, 0x56 }, machine.memory[program_start..][0..3]);
}

test "loadRom refuses a ROM larger than memory" {
    var machine: Machine = .init(0, .cosmac_vip);
    const rom: [max_rom_size + 1]u8 = @splat(0);
    try testing.expectError(error.RomTooLarge, machine.loadRom(&rom));
}

test "fetch reads two bytes big-endian and wraps at the end of memory" {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(&.{ 0xA2, 0xF0 });
    try testing.expectEqual(@as(u16, 0xA2F0), machine.fetch().raw());

    machine.memory[memory_size - 1] = 0x12;
    machine.memory[0] = 0x34;
    machine.pc = memory_size - 1;
    try testing.expectEqual(@as(u16, 0x1234), machine.fetch().raw());
}

test "a failed step leaves pc on the failing instruction" {
    var machine: Machine = .init(0, .cosmac_vip);
    // 5XY1 is not a CHIP-8 instruction.
    try machine.loadRom(&.{ 0x50, 0x01 });
    try testing.expectError(error.InvalidOpcode, machine.step());
    try testing.expectEqual(@as(u12, program_start), machine.pc);
}

test "tickTimers counts down and stops at zero" {
    var machine: Machine = .init(0, .cosmac_vip);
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

/// The quirks of the instruction tests below: the COSMAC VIP's, without the
/// display wait. Those tests check what each instruction does, not when, and
/// with the wait a second DXYN would hold until a timer tick that no test
/// gives it; the quirk tests at the end cover the wait itself.
const test_quirks: Quirks = blk: {
    var quirks = Quirks.cosmac_vip;
    quirks.display_wait = false;
    break :blk quirks;
};

/// A fresh machine with `quirks` that has loaded `program` and run its first
/// `steps` instructions.
fn runWith(quirks: Quirks, program: []const u8, steps: usize) !Machine {
    var machine: Machine = .init(0, quirks);
    try machine.loadRom(program);
    for (0..steps) |_| try machine.step();
    return machine;
}

/// `runWith` with the quirks of the instruction tests.
fn testRun(program: []const u8, steps: usize) !Machine {
    return runWith(test_quirks, program, steps);
}

/// Whether the lores pixel at column `x`, row `y` is lit, read from the top
/// left hires pixel of its block.
fn loresPixel(machine: *const Machine, x: usize, y: usize) bool {
    return machine.pixel(2 * x, 2 * y);
}

/// How many lores pixels are lit, for a screen that fits lores.
fn litLoresPixels(machine: *const Machine) usize {
    return std.mem.countScalar(bool, &machine.display, true) / 4;
}

test "00E0 clears the screen" {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(&.{ 0x00, 0xE0 });
    machine.display[0] = true;
    machine.display[machine.display.len - 1] = true;
    try machine.step();
    try testing.expect(std.mem.allEqual(bool, &machine.display, false));
}

test "1NNN jumps to NNN" {
    const machine = try testRun(&.{ 0x1A, 0xBC }, 1);
    try testing.expectEqual(@as(u12, 0xABC), machine.pc);
}

test "6XNN sets VX to NN" {
    const machine = try testRun(&.{ 0x6A, 0x05 }, 1);
    try testing.expectEqual(@as(u8, 0x05), machine.v[0xA]);
}

test "7XNN adds NN to VX, wrapping past 255 without touching VF" {
    const machine = try testRun(&.{
        0x6F, 0x07, // VF = 7
        0x6A, 0xFF, // VA = 255
        0x7A, 0x02, // VA += 2
    }, 3);
    try testing.expectEqual(@as(u8, 0x01), machine.v[0xA]);
    try testing.expectEqual(@as(u8, 0x07), machine.v[0xF]);
}

test "ANNN sets I to NNN" {
    const machine = try testRun(&.{ 0xA2, 0xF0 }, 1);
    try testing.expectEqual(@as(u16, 0x2F0), machine.i);
}

/// Program for the DXYN tests: draws the two-row sprite stored at its end at
/// column 3, row 2, then draws it again in the same place.
const sprite_test_program = [_]u8{
    0x6F, 0x01, // 0x200: VF = 1, so a draw that erases nothing must clear it
    0xA2, 0x0C, // 0x202: I = 0x20C, the sprite below
    0x60, 0x03, // 0x204: V0 = 3
    0x61, 0x02, // 0x206: V1 = 2
    0xD0, 0x12, // 0x208: draw 2 rows at (V0, V1)
    0xD0, 0x12, // 0x20A: draw them again
    0xA0, // 0x20C: sprite row 0, pixels in columns 0 and 2
    0x40, // 0x20D: sprite row 1, a pixel in column 1
};

test "DXYN draws a sprite at (VX, VY) and clears VF when nothing is erased" {
    const machine = try testRun(&sprite_test_program, 5);
    try testing.expect(loresPixel(&machine, 3, 2));
    try testing.expect(!loresPixel(&machine, 4, 2));
    try testing.expect(loresPixel(&machine, 5, 2));
    try testing.expect(loresPixel(&machine, 4, 3));
    try testing.expect(machine.fitsLores());
    try testing.expectEqual(@as(usize, 3), litLoresPixels(&machine));
    try testing.expectEqual(@as(u8, 0), machine.v[0xF]);
}

test "a lores pixel is a 2x2 block of hires pixels" {
    const machine = try testRun(&.{
        0xA2, 0x06, // 0x200: I = 0x206, the sprite below
        0x60, 0x01, // 0x202: V0 = 1
        0xD0, 0x01, // 0x204: draw 1 row at (1, 1)
        0x80, // 0x206: one pixel, in column 0
    }, 3);
    for (2..4) |y| {
        for (2..4) |x| try testing.expect(machine.pixel(x, y));
    }
    try testing.expectEqual(@as(usize, 4), std.mem.countScalar(bool, &machine.display, true));
}

test "fitsLores is false once a 2x2 block is split" {
    var machine: Machine = .init(0, .cosmac_vip);
    try testing.expect(machine.fitsLores());
    machine.display[0] = true;
    try testing.expect(!machine.fitsLores());
}

test "DXYN erases a sprite drawn twice and sets VF" {
    const machine = try testRun(&sprite_test_program, 6);
    try testing.expect(std.mem.allEqual(bool, &machine.display, false));
    try testing.expectEqual(@as(u8, 1), machine.v[0xF]);
}

test "DXYN wraps the starting position but clips the sprite at the edges" {
    const machine = try testRun(&.{
        0xA2, 0x08, // 0x200: I = 0x208, the sprite below
        0x60, 0x7C, // 0x202: V0 = 124, which wraps to column 60
        0x61, 0x3F, // 0x204: V1 = 63, which wraps to row 31, the last one
        0xD0, 0x12, // 0x206: draw 2 rows at (V0, V1)
        0xFF, 0xFF, // 0x208: two full rows of 8 pixels
    }, 4);
    // Only the 4 pixels of row 31 that fit before the right edge are lit:
    // nothing comes back on the left side or on the top row.
    for (60..lores_width) |x| try testing.expect(loresPixel(&machine, x, 31));
    try testing.expectEqual(@as(usize, 4), litLoresPixels(&machine));
}

test "2NNN calls a subroutine and 00EE returns to the instruction after the call" {
    var machine = try testRun(&.{
        0x22, 0x06, // 0x200: call the subroutine at 0x206
        0x6A, 0x01, // 0x202: VA = 1, where the subroutine returns to
        0x12, 0x04, // 0x204: jump to itself
        0x6B, 0x02, // 0x206: the subroutine: VB = 2
        0x00, 0xEE, // 0x208: return
    }, 1);
    try testing.expectEqual(@as(u12, 0x206), machine.pc);
    try testing.expectEqual(@as(u8, 1), machine.sp);
    try testing.expectEqual(@as(u12, 0x202), machine.stack[0]);

    for (0..3) |_| try machine.step();
    try testing.expectEqual(@as(u8, 2), machine.v[0xB]);
    try testing.expectEqual(@as(u8, 1), machine.v[0xA]);
    try testing.expectEqual(@as(u8, 0), machine.sp);
    try testing.expectEqual(@as(u12, 0x204), machine.pc);
}

test "2NNN fails with the stack full and leaves the machine as it was" {
    // A subroutine that calls itself nests one call deeper at every step.
    var machine = try testRun(&.{ 0x22, 0x00 }, stack_depth);
    try testing.expectError(error.StackOverflow, machine.step());
    try testing.expectEqual(@as(u8, stack_depth), machine.sp);
    try testing.expectEqual(@as(u12, program_start), machine.pc);
}

test "00EE fails with no subroutine to return from" {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(&.{ 0x00, 0xEE });
    try testing.expectError(error.StackUnderflow, machine.step());
    try testing.expectEqual(@as(u12, program_start), machine.pc);
}

test "0NNN reports a call into machine code" {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(&.{ 0x02, 0x34 });
    try testing.expectError(error.MachineCodeCall, machine.step());
}

/// Where `pc` ends up after running every instruction of `program`, for the
/// skip and jump tests below.
fn pcAfter(program: []const u8) !u12 {
    const machine = try testRun(program, program.len / 2);
    return machine.pc;
}

// In the skip tests, a program of N instructions ends with `pc` on
// 0x200 + 2N, or 2 bytes further when its last instruction skipped.

test "3XNN skips the next instruction only if VX == NN" {
    try testing.expectEqual(@as(u12, 0x206), try pcAfter(&.{ 0x6A, 0x05, 0x3A, 0x05 }));
    try testing.expectEqual(@as(u12, 0x204), try pcAfter(&.{ 0x6A, 0x05, 0x3A, 0x06 }));
}

test "4XNN skips the next instruction only if VX != NN" {
    try testing.expectEqual(@as(u12, 0x204), try pcAfter(&.{ 0x6A, 0x05, 0x4A, 0x05 }));
    try testing.expectEqual(@as(u12, 0x206), try pcAfter(&.{ 0x6A, 0x05, 0x4A, 0x06 }));
}

test "5XY0 skips the next instruction only if VX == VY" {
    try testing.expectEqual(@as(u12, 0x208), try pcAfter(&.{ 0x6A, 0x05, 0x6B, 0x05, 0x5A, 0xB0 }));
    try testing.expectEqual(@as(u12, 0x206), try pcAfter(&.{ 0x6A, 0x05, 0x6B, 0x06, 0x5A, 0xB0 }));
}

test "9XY0 skips the next instruction only if VX != VY" {
    try testing.expectEqual(@as(u12, 0x206), try pcAfter(&.{ 0x6A, 0x05, 0x6B, 0x05, 0x9A, 0xB0 }));
    try testing.expectEqual(@as(u12, 0x208), try pcAfter(&.{ 0x6A, 0x05, 0x6B, 0x06, 0x9A, 0xB0 }));
}

test "5XYN and 9XYN with N other than 0 are not instructions" {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(&.{ 0x5A, 0xB1, 0x9A, 0xB1 });
    try testing.expectError(error.InvalidOpcode, machine.step());
    machine.pc += 2;
    try testing.expectError(error.InvalidOpcode, machine.step());
}

test "BNNN jumps to NNN + V0, wrapping at the end of memory" {
    try testing.expectEqual(@as(u12, 0x305), try pcAfter(&.{ 0x60, 0x05, 0xB3, 0x00 }));
    // 0xFFF + 0xFF = 0x10FE, which wraps to 0x0FE.
    try testing.expectEqual(@as(u12, 0x0FE), try pcAfter(&.{ 0x60, 0xFF, 0xBF, 0xFF }));
}

/// Sets V0 = `vx`, V1 = `vy` and VF = 7, then runs 801N, for the 8XYN tests
/// below. No operation writes 7 to VF, so a test can tell whether VF was
/// left alone.
fn testArithmetic(n: u4, vx: u8, vy: u8) !Machine {
    const program = [_]u8{
        0x60, vx, // V0 = vx
        0x61, vy, // V1 = vy
        0x6F, 0x07, // VF = 7
        0x80, 0x10 | @as(u8, n), // 801N
    };
    return testRun(&program, 4);
}

/// Checks V0, the result, and VF, the flag, after `testArithmetic`.
fn expectResultAndFlag(machine: Machine, result: u8, flag: u8) !void {
    try testing.expectEqual(result, machine.v[0]);
    try testing.expectEqual(flag, machine.v[0xF]);
}

test "8XY0 copies VY to VX and leaves VF alone" {
    try expectResultAndFlag(try testArithmetic(0x0, 0x12, 0x34), 0x34, 7);
}

test "8XY1, 8XY2 and 8XY3 compute OR, AND and XOR and reset VF" {
    try expectResultAndFlag(try testArithmetic(0x1, 0b1100, 0b1010), 0b1110, 0);
    try expectResultAndFlag(try testArithmetic(0x2, 0b1100, 0b1010), 0b1000, 0);
    try expectResultAndFlag(try testArithmetic(0x3, 0b1100, 0b1010), 0b0110, 0);
}

test "8XY4 adds VY to VX and sets VF on a carry" {
    try expectResultAndFlag(try testArithmetic(0x4, 0x12, 0x34), 0x46, 0);
    try expectResultAndFlag(try testArithmetic(0x4, 0xFF, 0x02), 0x01, 1);
}

test "8XY5 subtracts VY from VX and clears VF on a borrow" {
    try expectResultAndFlag(try testArithmetic(0x5, 5, 3), 2, 1);
    try expectResultAndFlag(try testArithmetic(0x5, 5, 5), 0, 1);
    try expectResultAndFlag(try testArithmetic(0x5, 3, 5), 0xFE, 0);
}

test "8XY7 sets VX to VY minus VX and clears VF on a borrow" {
    try expectResultAndFlag(try testArithmetic(0x7, 3, 5), 2, 1);
    try expectResultAndFlag(try testArithmetic(0x7, 5, 5), 0, 1);
    try expectResultAndFlag(try testArithmetic(0x7, 5, 3), 0xFE, 0);
}

test "8XY6 shifts VY right into VX and puts the bit shifted out in VF" {
    const machine = try testArithmetic(0x6, 0x00, 0x05);
    try expectResultAndFlag(machine, 0x02, 1);
    try testing.expectEqual(@as(u8, 0x05), machine.v[1]);
    try expectResultAndFlag(try testArithmetic(0x6, 0xFF, 0x04), 0x02, 0);
}

test "8XYE shifts VY left into VX and puts the bit shifted out in VF" {
    const machine = try testArithmetic(0xE, 0x00, 0x81);
    try expectResultAndFlag(machine, 0x02, 1);
    try testing.expectEqual(@as(u8, 0x81), machine.v[1]);
    try expectResultAndFlag(try testArithmetic(0xE, 0xFF, 0x40), 0x80, 0);
}

test "8XYN with X = F keeps the flag in VF, not the result" {
    // VF = 255 + 1 = 0 with a carry, so VF ends up 1.
    var machine = try testRun(&.{ 0x6F, 0xFF, 0x61, 0x01, 0x8F, 0x14 }, 3);
    try testing.expectEqual(@as(u8, 1), machine.v[0xF]);
    // VF = 1 - 2 = 255 with a borrow, so VF ends up 0.
    machine = try testRun(&.{ 0x6F, 0x01, 0x61, 0x02, 0x8F, 0x15 }, 3);
    try testing.expectEqual(@as(u8, 0), machine.v[0xF]);
}

test "8XYN with N of 8-D or F is not an instruction" {
    for ([_]u8{ 0x8, 0x9, 0xA, 0xB, 0xC, 0xD, 0xF }) |n| {
        var machine: Machine = .init(0, .cosmac_vip);
        try machine.loadRom(&.{ 0x80, 0x10 | n });
        try testing.expectError(error.InvalidOpcode, machine.step());
    }
}

test "CXNN sets VX to a byte from the seeded generator, masked with NN" {
    // `testRun` seeds with 0, so a generator with the same seed predicts the byte.
    var prng: std.Random.DefaultPrng = .init(0);
    const expected = prng.random().int(u8) & 0x3C;
    try testing.expectEqual(expected, (try testRun(&.{ 0xC0, 0x3C }, 1)).v[0]);
    try testing.expectEqual(@as(u8, 0), (try testRun(&.{ 0xC0, 0x00 }, 1)).v[0]);
}

/// Like `pcAfter`, with keypad key `held` held down from the start.
fn pcAfterHolding(program: []const u8, held: u4) !u12 {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(program);
    machine.setKey(held, true);
    for (0..program.len / 2) |_| try machine.step();
    return machine.pc;
}

test "EX9E skips the next instruction only if the key in VX is held" {
    try testing.expectEqual(@as(u12, 0x206), try pcAfterHolding(&.{ 0x6A, 0x05, 0xEA, 0x9E }, 5));
    try testing.expectEqual(@as(u12, 0x204), try pcAfterHolding(&.{ 0x6A, 0x05, 0xEA, 0x9E }, 6));
    // Only the low nibble of VX counts: 0x15 names key 5.
    try testing.expectEqual(@as(u12, 0x206), try pcAfterHolding(&.{ 0x6A, 0x15, 0xEA, 0x9E }, 5));
}

test "EXA1 skips the next instruction only if the key in VX is not held" {
    try testing.expectEqual(@as(u12, 0x204), try pcAfterHolding(&.{ 0x6A, 0x05, 0xEA, 0xA1 }, 5));
    try testing.expectEqual(@as(u12, 0x206), try pcAfterHolding(&.{ 0x6A, 0x05, 0xEA, 0xA1 }, 6));
}

test "EXNN and FXNN with an unknown NN are not instructions" {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(&.{ 0xE0, 0x00, 0xF0, 0x00 });
    try testing.expectError(error.InvalidOpcode, machine.step());
    machine.pc += 2;
    try testing.expectError(error.InvalidOpcode, machine.step());
}

test "FX15 and FX18 set the timers from VX, FX07 reads the delay timer" {
    const machine = try testRun(&.{
        0x60, 0x2A, // V0 = 42
        0xF0, 0x15, // delay timer = V0
        0xF0, 0x18, // sound timer = V0
        0xF1, 0x07, // V1 = delay timer
    }, 4);
    try testing.expectEqual(@as(u8, 42), machine.delay_timer);
    try testing.expectEqual(@as(u8, 42), machine.sound_timer);
    try testing.expectEqual(@as(u8, 42), machine.v[1]);
}

test "FX0A waits for a key to be pressed and released, then puts it in VX" {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(&.{ 0xF3, 0x0A });

    // No key: the instruction repeats.
    try machine.step();
    try testing.expectEqual(@as(u12, program_start), machine.pc);

    // Held down: still waiting, for the release.
    machine.setKey(0xB, true);
    try machine.step();
    try machine.step();
    try testing.expectEqual(@as(u12, program_start), machine.pc);

    // Released: the wait ends with the key in V3.
    machine.setKey(0xB, false);
    try machine.step();
    try testing.expectEqual(@as(u12, program_start + 2), machine.pc);
    try testing.expectEqual(@as(u8, 0xB), machine.v[3]);
    try testing.expectEqual(@as(?u4, null), machine.pending_key);
}

test "FX1E adds VX to I without touching VF" {
    const machine = try testRun(&.{
        0x6F, 0x07, // VF = 7
        0xA2, 0xF0, // I = 0x2F0
        0x60, 0x20, // V0 = 0x20
        0xF0, 0x1E, // I += V0
    }, 4);
    try testing.expectEqual(@as(u16, 0x310), machine.i);
    try testing.expectEqual(@as(u8, 7), machine.v[0xF]);
}

test "FX29 points I at the glyph for the low nibble of VX" {
    const machine = try testRun(&.{ 0x60, 0x1A, 0xF0, 0x29 }, 2);
    try testing.expectEqual(font.glyphAddress(0xA), machine.i);
}

test "FX33 writes the hundreds, tens and ones of VX at I" {
    const machine = try testRun(&.{
        0xA3, 0x00, // I = 0x300
        0x60, 205, // V0 = 205
        0xF0, 0x33, // BCD of V0
    }, 3);
    try testing.expectEqualSlices(u8, &.{ 2, 0, 5 }, machine.memory[0x300..][0..3]);
    try testing.expectEqual(@as(u16, 0x300), machine.i);
}

test "FX55 stores V0 to VX at I and moves I past them" {
    const machine = try testRun(&.{
        0x60, 0x01, // V0 = 1
        0x61, 0x02, // V1 = 2
        0x62, 0x03, // V2 = 3
        0x63, 0x09, // V3 = 9, which F255 must not store
        0xA3, 0x00, // I = 0x300
        0xF2, 0x55, // store V0-V2
    }, 6);
    try testing.expectEqualSlices(u8, &.{ 1, 2, 3, 0 }, machine.memory[0x300..][0..4]);
    try testing.expectEqual(@as(u16, 0x303), machine.i);
}

test "FX65 loads V0 to VX from I and moves I past them" {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(&.{
        0xA3, 0x00, // I = 0x300
        0xF2, 0x65, // load V0-V2
    });
    @memcpy(machine.memory[0x300..][0..4], &[_]u8{ 4, 5, 6, 7 });
    for (0..2) |_| try machine.step();
    try testing.expectEqualSlices(u8, &.{ 4, 5, 6, 0 }, machine.v[0..4]);
    try testing.expectEqual(@as(u16, 0x303), machine.i);
}

// The quirks, each tried with the setting on and off.

test "vf_reset decides whether OR, AND and XOR clear VF" {
    const program = [_]u8{
        0x6F, 0x07, // VF = 7
        0x80, 0x11, // V0 |= V1
    };
    try testing.expectEqual(@as(u8, 0), (try runWith(.cosmac_vip, &program, 2)).v[0xF]);
    try testing.expectEqual(@as(u8, 7), (try runWith(.octo, &program, 2)).v[0xF]);
}

test "shift_reads_vy decides whether 8XY6 shifts VY or VX" {
    const program = [_]u8{
        0x60, 0x05, // V0 = 5
        0x61, 0xFF, // V1 = 255
        0x80, 0x16, // V0 = shifted right
    };
    const vip = try runWith(.cosmac_vip, &program, 3);
    try testing.expectEqual(@as(u8, 0x7F), vip.v[0]);
    const superchip = try runWith(.superchip, &program, 3);
    try testing.expectEqual(@as(u8, 0x02), superchip.v[0]);
    try testing.expectEqual(@as(u8, 1), superchip.v[0xF]);
}

test "memory_increments_i decides whether FX55 moves I" {
    const program = [_]u8{
        0xA3, 0x00, // I = 0x300
        0xF2, 0x55, // store V0-V2
    };
    try testing.expectEqual(@as(u16, 0x303), (try runWith(.cosmac_vip, &program, 2)).i);
    try testing.expectEqual(@as(u16, 0x300), (try runWith(.superchip, &program, 2)).i);
}

test "jump_with_vx decides whether BNNN adds V0 or VX" {
    const program = [_]u8{
        0x60, 0x10, // V0 = 0x10
        0x62, 0x05, // V2 = 5
        0xB2, 0x00, // BNNN with NNN = 0x200, or BXNN with X = 2
    };
    try testing.expectEqual(@as(u12, 0x210), (try runWith(.cosmac_vip, &program, 3)).pc);
    try testing.expectEqual(@as(u12, 0x205), (try runWith(.superchip, &program, 3)).pc);
}

test "wrap_sprites decides whether a sprite past the corner comes back" {
    const program = [_]u8{
        0xA2, 0x08, // I = 0x208, the sprite below
        0x60, 0x3E, // V0 = 62, two columns from the right edge
        0x61, 0x1F, // V1 = 31, the last row
        0xD0, 0x12, // draw 2 rows at (V0, V1)
        0xC0, 0xC0, // the sprite: two rows of two pixels
    };
    const clipped = try runWith(.cosmac_vip, &program, 4);
    try testing.expectEqual(@as(usize, 2), litLoresPixels(&clipped));
    const wrapped = try runWith(.octo, &program, 4);
    try testing.expectEqual(@as(usize, 4), litLoresPixels(&wrapped));
    // The second row comes back at the top, in the same columns.
    try testing.expect(loresPixel(&wrapped, 62, 0));
    try testing.expect(loresPixel(&wrapped, 63, 0));
}

test "display_wait holds a second draw until the next frame" {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(&sprite_test_program);
    // Up to the first draw, at 0x208.
    for (0..5) |_| try machine.step();
    try testing.expectEqual(@as(u12, 0x20A), machine.pc);

    // The second draw waits, however many steps run.
    for (0..3) |_| try machine.step();
    try testing.expectEqual(@as(u12, 0x20A), machine.pc);

    // A new frame lets it through.
    machine.tickTimers();
    try machine.step();
    try testing.expectEqual(@as(u12, 0x20C), machine.pc);
    try testing.expect(std.mem.allEqual(bool, &machine.display, false));
}
