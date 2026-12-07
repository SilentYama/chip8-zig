//! The CHIP-8 machine: memory, registers, stack, timers, screen and keypad,
//! plus the fetch-decode-execute step that drives them. It also runs the
//! instructions SUPER-CHIP added: the 128x64 hires mode, scrolling, 16x16
//! sprites, the big font and the flag registers; and those of XO-CHIP: the
//! 64 KiB memory with its long load (F000 NNNN), the register ranges, two bit
//! planes in four colours and the audio pattern.
//!
//! This file is itself the `Machine` struct (Zig's file-as-struct convention):
//! the fields declared below are the machine's fields, and
//! `@import("Machine.zig")` is the type.
//!
//! The machine never touches the operating system: it does not allocate, read
//! files, look at a clock or draw randomness of its own. The frontend hands it
//! the ROM bytes, a random seed, the key states, the saved flags and a 60 Hz
//! timer tick, and reads back the screen, the buzzer state and the flags to
//! save. That is what lets the same code run on the desktop, in a browser and
//! in deterministic tests.
//!
//! The SUPER-CHIP and XO-CHIP instructions run under every quirk profile. On
//! the COSMAC VIP their words were calls into machine code or no instruction
//! at all, which no CHIP-8 program can rely on, except DXY0, which drew
//! nothing there and draws SUPER-CHIP's big sprite here.

const std = @import("std");
const font = @import("font.zig");
const Instruction = @import("instruction.zig").Instruction;
const Quirks = @import("quirks.zig").Quirks;

const Machine = @This();

/// Total memory: XO-CHIP's 64 KiB, the full range of the 16-bit I. Code
/// lives in the first 4 KiB, which the 12-bit addresses of jumps and calls
/// reach and which is all a CHIP-8 or SUPER-CHIP program uses; XO-CHIP reads
/// and writes the rest as data, through I.
pub const memory_size = 0x10000;

/// Where programs are loaded and where execution starts. On the original
/// COSMAC VIP the 512 bytes below held the interpreter itself; emulators
/// keep only the font there.
pub const program_start = 0x200;

/// The largest ROM that fits between `program_start` and the end of memory.
/// Past the first 4 KiB it can only hold data, which XO-CHIP programs do.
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

/// How many flag registers FX75 and FX85 reach. SUPER-CHIP 1.1 had 8 and a
/// SUPER-CHIP program asks for no more; XO-CHIP has 16.
pub const flag_count = 16;

comptime {
    // SAFETY: both fonts must sit below the program area, or loading a ROM would overwrite them.
    std.debug.assert(font.address + font.data.len <= font.big_address);
    std.debug.assert(font.big_address + font.big_data.len <= program_start);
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
    /// 00FD: the program ended itself (SUPER-CHIP). Not a fault, but like one
    /// it stops the machine, which a frontend reports.
    Exited,
};

pub const LoadError = error{
    /// The ROM is larger than the memory after `program_start`.
    RomTooLarge,
};

/// Main memory: the fonts at `font.address` and `font.big_address`, the
/// program from `program_start`.
memory: [memory_size]u8,
/// The 16 general purpose registers V0-VF. VF doubles as the flag register
/// (carry, borrow, sprite collision), so programs should not keep data in it.
v: [16]u8,
/// The index register I, which points into memory for sprites, BCD output and
/// register dumps. Its 16 bits reach all of memory: ANNN sets it within the
/// first 4 KiB, XO-CHIP's F000 NNNN anywhere.
i: u16,
/// Program counter: the address of the next instruction. Being a `u12`, it
/// stays in the first 4 KiB, where code lives, and wraps at its end instead of
/// running past it, like the COSMAC VIP's 12-bit addresses.
pc: u12,
/// Return addresses pushed by 2NNN (call) and popped by 00EE (return).
stack: [stack_depth]u12,
/// How many return addresses are on `stack` right now.
sp: u8,
/// Counts down at 60 Hz while above zero; programs read it to time events.
delay_timer: u8,
/// Counts down at 60 Hz while above zero; the buzzer sounds until it hits zero.
sound_timer: u8,
/// XO-CHIP's audio pattern: 128 one-bit samples, bit 7 of the first byte
/// first, which the buzzer plays in a loop while the sound timer runs, at
/// `pitch`'s rate. F002 loads it. The XO-CHIP specification leaves the
/// starting pattern to each interpreter: here it is null until a program
/// loads one, and until then the frontend sounds the buzzer its own way, as
/// CHIP-8 programs expect.
audio_pattern: ?[16]u8,
/// XO-CHIP's pitch, which sets how fast the pattern plays: 4000 *
/// 2^((pitch - 64) / 48) samples per second, 4000 at the starting 64. FX3A
/// sets it.
pitch: u8,
/// The screen as two bit planes, each in hires pixels, row by row from the
/// top left corner, one bool per pixel. CHIP-8 and SUPER-CHIP draw on the
/// first plane alone, so their pixels are lit or dark; XO-CHIP draws on
/// either plane or both, and a pixel's two bits make one of four colours
/// (`color`). Each pixel of the 64x32 lores picture is a 2x2 block here, as
/// on the HP 48's screen, so the planes serve both modes and a half-pixel
/// scroll (`Quirks.half_pixel_scroll`) has pixels to move.
planes: [2][hires_width * hires_height]bool,
/// The planes that drawing, clearing and scrolling act on, a bit each: bit 0
/// for the first plane, bit 1 for the second. XO-CHIP's FN01 sets it; it
/// starts at the first plane alone, the only one CHIP-8 and SUPER-CHIP know.
selected_planes: u2,
/// Whether the screen is in SUPER-CHIP's hires mode, 128x64, rather than
/// lores, CHIP-8's 64x32. 00FF and 00FE switch it.
hires: bool,
/// SUPER-CHIP's flag registers, written by FX75 and read by FX85. On the
/// HP 48 they outlived the program, and games keep high scores in them, so
/// the frontend fills them before the program starts and saves them when
/// `flags_saved` says so.
flags: [flag_count]u8,
/// Set by FX75: the flags changed and the frontend should save them. The
/// frontend clears it once it has.
flags_saved: bool,
/// The hexadecimal keypad, indexed by key 0x0-0xF (true while held down).
keys: [16]bool,
/// The key that FX0A has seen pressed and now waits to see released, or
/// null when no FX0A is waiting on a key.
pending_key: ?u4,
/// Whether a display frame has begun since the last sprite was drawn. With
/// the `display_wait` quirk, DXYN in lores draws only then, which allows one
/// sprite per frame; `tickTimers` marks each new frame.
display_ready: bool,
/// The behaviours this machine follows where interpreters differ.
quirks: Quirks,
/// Random source for CXNN. The frontend picks the seed, so a test can replay
/// a run exactly.
prng: std.Random.DefaultPrng,

/// A machine just switched on: all memory clear except the fonts, every
/// register at zero, the screen in lores, execution about to start at
/// `program_start`. `quirks` is the interpreter to behave like, such as
/// `.cosmac_vip`.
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
        .audio_pattern = null,
        .pitch = 64,
        .planes = @splat(@splat(false)),
        .selected_planes = 0b01,
        .hires = false,
        .flags = @splat(0),
        .flags_saved = false,
        .keys = @splat(false),
        .pending_key = null,
        .display_ready = true,
        .quirks = quirks,
        .prng = .init(seed),
    };
    @memcpy(machine.memory[font.address..][0..font.data.len], &font.data);
    @memcpy(machine.memory[font.big_address..][0..font.big_data.len], &font.big_data);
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
    return .decode(self.wordAt(self.pc));
}

/// The two bytes at `address` as one word, high byte first. `+%` wraps
/// instead of trapping, so a word split across the end of the first 4 KiB
/// reads its second byte from address 0, as the hardware would.
fn wordAt(self: *const Machine, address: u12) u16 {
    const high: u16 = self.memory[address];
    const low: u16 = self.memory[address +% 1];
    return high << 8 | low;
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

/// The colour of the hires pixel at column `x`, row `y`: bit 0 is its bit in
/// the first plane and bit 1 its bit in the second. 0 is the background, and
/// 1 the one other colour CHIP-8 and SUPER-CHIP draw in.
pub fn color(self: *const Machine, x: usize, y: usize) u2 {
    const index = y * hires_width + x;
    return @as(u2, @intFromBool(self.planes[1][index])) << 1 | @intFromBool(self.planes[0][index]);
}

/// Whether the hires pixel at column `x`, row `y` is lit, on either plane.
pub fn pixel(self: *const Machine, x: usize, y: usize) bool {
    return self.color(x, y) != 0;
}

/// Whether the screen can be shown at 64x32 with nothing lost: the machine is
/// in lores, and every 2x2 block of hires pixels is of one colour, as lores
/// drawing leaves it; a half-pixel scroll can split them. A frontend short of
/// room, or a text dump of the screen, can then show the lores picture, in
/// which pixel (x, y) has `color(2 * x, 2 * y)`.
pub fn fitsLores(self: *const Machine) bool {
    if (self.hires) return false;
    for (0..lores_height) |y| {
        for (0..lores_width) |x| {
            const block = self.color(2 * x, 2 * y);
            if (self.color(2 * x + 1, 2 * y) != block) return false;
            if (self.color(2 * x, 2 * y + 1) != block) return false;
            if (self.color(2 * x + 1, 2 * y + 1) != block) return false;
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
            // 00CN scrolls the picture down N pixels (SUPER-CHIP), 00DN up
            // (XO-CHIP).
            0x00C0...0x00CF => self.scrollVertically(instruction.n, .down),
            0x00D0...0x00DF => self.scrollVertically(instruction.n, .up),
            // 00E0 clears the screen: the selected planes of it.
            0x00E0 => self.clearSelectedPlanes(),
            // 00EE returns from a subroutine.
            0x00EE => try self.returnFromSubroutine(),
            // 00FB and 00FC scroll the picture 4 pixels right and left (SUPER-CHIP).
            0x00FB => self.scrollSideways(.right),
            0x00FC => self.scrollSideways(.left),
            // 00FD ends the program (SUPER-CHIP).
            0x00FD => return error.Exited,
            // 00FE and 00FF switch to lores and to hires (SUPER-CHIP).
            0x00FE => self.setMode(false),
            0x00FF => self.setMode(true),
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
        // 5XY0 skips the next instruction if VX == VY; 5XY2 and 5XY3 save and
        // load the registers from VX to VY (XO-CHIP). Any other last nibble,
        // as in 5XY1, is not an instruction.
        0x5 => switch (instruction.n) {
            0x0 => self.skipIf(self.v[instruction.x] == self.v[instruction.y]),
            0x2 => self.registerRange(instruction.x, instruction.y, .save),
            0x3 => self.registerRange(instruction.x, instruction.y, .load),
            else => return error.InvalidOpcode,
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
        // DXYN draws the N-row sprite at I to (VX, VY); VF = 1 if a lit pixel
        // was erased. DXY0 draws SUPER-CHIP's big sprite.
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
        // FX07-FX85: timers, waiting for a key, I arithmetic, fonts, BCD,
        // register dump and load, flags.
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
        // F000 NNNN loads NNNN, the word after it, into I and moves pc past
        // that word (XO-CHIP). FX00 with any X but 0 is not an instruction.
        0x00 => {
            if (x != 0) return error.InvalidOpcode;
            self.i = self.wordAt(self.pc);
            self.pc +%= 2;
        },
        // FN01 selects the planes that drawing, clearing and scrolling act
        // on, by the bits of N (XO-CHIP). Bits past the second are ignored.
        0x01 => self.selected_planes = @truncate(x),
        // F002 loads the 16 bytes at I into the audio pattern (XO-CHIP).
        // FX02 with any X but 0 is not an instruction.
        0x02 => {
            if (x != 0) return error.InvalidOpcode;
            var pattern: [16]u8 = undefined;
            for (&pattern, 0..) |*byte, offset| byte.* = self.byteAtI(offset).*;
            self.audio_pattern = pattern;
        },
        // FX1E adds VX to I and leaves VF alone. I is 16 bits wide, so the
        // sum wraps at 16 bits, the end of memory.
        0x1E => self.i +%= self.v[x],
        // FX29 points I at the font glyph for the digit in the low nibble of VX.
        0x29 => self.i = font.glyphAddress(@truncate(self.v[x])),
        // FX30 points I at the big glyph for the digit in the low nibble of
        // VX (SUPER-CHIP).
        0x30 => self.i = font.bigGlyphAddress(@truncate(self.v[x])),
        // FX3A sets the pitch the audio pattern plays at to VX (XO-CHIP).
        0x3A => self.pitch = self.v[x],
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
        // FX75 saves V0 through VX in the flags, for the frontend to keep,
        // and FX85 loads them back (SUPER-CHIP).
        0x75 => {
            @memcpy(self.flags[0 .. @as(usize, x) + 1], self.v[0 .. @as(usize, x) + 1]);
            self.flags_saved = true;
        },
        0x85 => @memcpy(self.v[0 .. @as(usize, x) + 1], self.flags[0 .. @as(usize, x) + 1]),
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
/// memory, at 16 bits like I itself.
fn byteAtI(self: *Machine, offset: usize) *u8 {
    const address: u16 = @truncate(self.i + offset);
    return &self.memory[address];
}

/// Skips the next instruction when `condition` holds, for 3XNN, 4XNN, 5XY0,
/// 9XY0, EX9E and EXA1. Instructions are two bytes long except XO-CHIP's
/// F000 NNNN, which takes four, so a skip over it moves `pc` four bytes on.
/// No CHIP-8 program runs into an F000 word, which is no CHIP-8 instruction.
fn skipIf(self: *Machine, condition: bool) void {
    if (!condition) return;
    self.pc +%= if (self.wordAt(self.pc) == 0xF000) 4 else 2;
}

/// 5XY2 and 5XY3: copy the registers from VX to VY, in that order, to memory
/// from I, or from memory back into them (XO-CHIP). X may be above Y, and
/// the registers then go in descending order. I does not change.
fn registerRange(self: *Machine, x: u4, y: u4, direction: enum { save, load }) void {
    const count = @as(usize, if (x <= y) y - x else x - y) + 1;
    for (0..count) |offset| {
        const register: u4 = @intCast(if (x <= y) x + offset else x - offset);
        switch (direction) {
            .save => self.byteAtI(offset).* = self.v[register],
            .load => self.v[register] = self.byteAtI(offset).*,
        }
    }
}

/// DXYN: draws the sprite of N rows stored at I, with its top left corner at
/// column VX, row VY, then sets VF to 1 if that turned off a lit pixel and to
/// 0 otherwise. DXY0 draws SUPER-CHIP's big sprite instead: 16x16, two bytes
/// per row, or 8x16 in lores with the `lores_dxy0_8x16` quirk.
///
/// A sprite row is 8 pixels per byte, bit 7 being the leftmost pixel. Drawing
/// XORs the sprite onto the screen: every set bit flips the pixel under it, so
/// drawing the same sprite twice in the same place erases it again, which is
/// how CHIP-8 programs move things. Games read VF as a collision check, since
/// a pixel turned off means two sprites overlapped.
///
/// Coordinates are pixels of the current mode: 128x64 in hires, 64x32 in
/// lores, where each pixel is a 2x2 block of the screen.
///
/// The sprite goes on each selected plane (`selected_planes`). With both
/// selected, the second plane's sprite follows the first's in memory, so one
/// draw paints in all four colours; VF reports a pixel erased on either.
///
/// With the `display_wait` quirk, a draw in lores waits for a new display
/// frame when one sprite has already been drawn in this one: like FX0A, the
/// instruction moves `pc` back onto itself and runs again at the next step.
fn draw(self: *Machine, instruction: Instruction) void {
    if (self.quirks.display_wait and !self.hires) {
        if (!self.display_ready) {
            self.pc -%= 2;
            return;
        }
        self.display_ready = false;
    }

    const width: usize = if (self.hires) hires_width else lores_width;
    const height: usize = if (self.hires) hires_height else lores_height;
    // Read both coordinates before VF changes, because X or Y may be F itself.
    // The starting position wraps around the screen: in lores, x = 70 means
    // column 6.
    const left = self.v[instruction.x] % width;
    const top = self.v[instruction.y] % height;

    const big = instruction.n == 0;
    const rows: usize = if (big) 16 else instruction.n;
    const columns: usize = if (big and (self.hires or !self.quirks.lores_dxy0_8x16)) 16 else 8;
    const bytes_per_row = columns / 8;

    // Rows that erased a pixel, on either plane, and rows cut off at the
    // bottom edge: VF counts both with the `hires_vf_counts_rows` quirk.
    var rows_erased: [16]bool = @splat(false);
    var rows_cut: usize = 0;
    // Where the sprite for the next plane drawn starts, past I.
    var sprite_offset: usize = 0;
    for (0..self.planes.len) |plane| {
        if (!self.isSelected(plane)) continue;
        for (0..rows) |row| {
            // Rows past the bottom edge come back at the top with the
            // `wrap_sprites` quirk, and are cut off without it. A sprite is
            // at most 16 rows tall and 16 pixels wide, so one subtraction
            // brings any row or column back on screen.
            var y = top + row;
            if (y >= height) {
                if (!self.quirks.wrap_sprites) {
                    rows_cut = rows - row;
                    break;
                }
                y -= height;
            }

            for (0..columns) |column| {
                var x = left + column;
                if (x >= width) {
                    if (!self.quirks.wrap_sprites) break;
                    x -= width;
                }

                // Bit 7 of the row's first byte is column 0, bit 0 of its
                // second byte column 15.
                const byte = self.byteAtI(sprite_offset + row * bytes_per_row + column / 8).*;
                const bit = @as(u8, 0x80) >> @intCast(column % 8);
                if (byte & bit == 0) continue;

                if (self.flipPixel(plane, x, y)) rows_erased[row] = true;
            }
        }
        sprite_offset += rows * bytes_per_row;
    }

    const erased = std.mem.countScalar(bool, &rows_erased, true);
    self.v[0xF] = if (self.hires and self.quirks.hires_vf_counts_rows)
        @intCast(erased + rows_cut)
    else
        @intFromBool(erased > 0);
}

/// Whether `plane` (0 or 1) is among the selected ones.
fn isSelected(self: *const Machine, plane: usize) bool {
    return self.selected_planes & (@as(u2, 1) << @intCast(plane)) != 0;
}

/// Flips the pixel at column `x`, row `y` of the current mode on `plane` and
/// returns whether it was lit there. In hires that is one pixel of the
/// screen. In lores it is a 2x2 block, each of whose pixels flips on its
/// own; the block counts as lit if any of them was, which is what the HP 48
/// did once a half-pixel scroll had split a block.
fn flipPixel(self: *Machine, plane: usize, x: usize, y: usize) bool {
    if (self.hires) return self.flipHiresPixel(plane, x, y);
    var was_lit = false;
    for (0..2) |dy| {
        for (0..2) |dx| {
            if (self.flipHiresPixel(plane, 2 * x + dx, 2 * y + dy)) was_lit = true;
        }
    }
    return was_lit;
}

/// Flips the hires pixel at column `x`, row `y` on `plane` and returns
/// whether it was lit there.
fn flipHiresPixel(self: *Machine, plane: usize, x: usize, y: usize) bool {
    const lit = &self.planes[plane][y * hires_width + x];
    const was_lit = lit.*;
    lit.* = !was_lit;
    return was_lit;
}

/// 00E0: clears the selected planes, and leaves the others as they are.
fn clearSelectedPlanes(self: *Machine) void {
    for (&self.planes, 0..) |*plane, index| {
        if (self.isSelected(index)) plane.* = @splat(false);
    }
}

/// 00FE and 00FF: switches to lores or to hires, and with the
/// `mode_switch_clears` quirk clears the screen, both planes of it. Without
/// it the picture stays as it is, and the next draws land on it at the new
/// mode's scale.
fn setMode(self: *Machine, hires: bool) void {
    self.hires = hires;
    if (self.quirks.mode_switch_clears) self.planes = @splat(@splat(false));
}

/// 00CN and 00DN: move the picture on the selected planes down or up
/// `pixels` pixels; the rows that come in at the edge are dark.
fn scrollVertically(self: *Machine, pixels: u4, direction: enum { up, down }) void {
    const shift = self.scrollDistance(pixels) * hires_width;
    for (&self.planes, 0..) |*plane, index| {
        if (!self.isSelected(index)) continue;
        switch (direction) {
            .down => {
                @memmove(plane[shift..], plane[0 .. plane.len - shift]);
                @memset(plane[0..shift], false);
            },
            .up => {
                @memmove(plane[0 .. plane.len - shift], plane[shift..]);
                @memset(plane[plane.len - shift ..], false);
            },
        }
    }
}

/// 00FB and 00FC: move the picture on the selected planes 4 pixels right or
/// left; the columns that come in at the side are dark.
fn scrollSideways(self: *Machine, direction: enum { left, right }) void {
    const shift = self.scrollDistance(4);
    for (&self.planes, 0..) |*plane, index| {
        if (!self.isSelected(index)) continue;
        for (0..hires_height) |y| {
            const row = plane[y * hires_width ..][0..hires_width];
            switch (direction) {
                .right => {
                    @memmove(row[shift..], row[0 .. hires_width - shift]);
                    @memset(row[0..shift], false);
                },
                .left => {
                    @memmove(row[0 .. hires_width - shift], row[shift..]);
                    @memset(row[hires_width - shift ..], false);
                },
            }
        }
    }
}

/// How many hires pixels a scroll of `pixels` pixels moves the picture: as
/// many in hires, twice as many in lores, unless the `half_pixel_scroll`
/// quirk keeps them hires pixels there too.
fn scrollDistance(self: *const Machine, pixels: usize) usize {
    return if (self.hires or self.quirks.half_pixel_scroll) pixels else 2 * pixels;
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

test "fetch reads two bytes big-endian and wraps at the end of the first 4 KiB" {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(&.{ 0xA2, 0xF0 });
    try testing.expectEqual(@as(u16, 0xA2F0), machine.fetch().raw());

    machine.memory[0xFFF] = 0x12;
    machine.memory[0x1000] = 0x56;
    machine.memory[0] = 0x34;
    machine.pc = 0xFFF;
    try testing.expectEqual(@as(u16, 0x1234), machine.fetch().raw());
}

test "loadRom takes a ROM that fills all 64 KiB" {
    var machine: Machine = .init(0, .octo);
    var rom: [max_rom_size]u8 = @splat(0);
    rom[rom.len - 1] = 0xAB;
    try machine.loadRom(&rom);
    try testing.expectEqual(@as(u8, 0xAB), machine.memory[memory_size - 1]);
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

/// How many lores pixels are lit on the first plane, for a screen that fits
/// lores.
fn litLoresPixels(machine: *const Machine) usize {
    return std.mem.countScalar(bool, &machine.planes[0], true) / 4;
}

test "00E0 clears the screen" {
    var machine: Machine = .init(0, .cosmac_vip);
    try machine.loadRom(&.{ 0x00, 0xE0 });
    machine.planes[0][0] = true;
    machine.planes[0][machine.planes[0].len - 1] = true;
    try machine.step();
    try testing.expect(std.mem.allEqual(bool, &machine.planes[0], false));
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
    try testing.expectEqual(@as(usize, 4), std.mem.countScalar(bool, &machine.planes[0], true));
}

test "fitsLores is false once a 2x2 block is split" {
    var machine: Machine = .init(0, .cosmac_vip);
    try testing.expect(machine.fitsLores());
    machine.planes[0][0] = true;
    try testing.expect(!machine.fitsLores());
}

test "DXYN erases a sprite drawn twice and sets VF" {
    const machine = try testRun(&sprite_test_program, 6);
    try testing.expect(std.mem.allEqual(bool, &machine.planes[0], false));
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
    try machine.loadRom(&.{ 0xE0, 0x00, 0xF0, 0xFF });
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
    try testing.expect(std.mem.allEqual(bool, &machine.planes[0], false));
}

test "display_wait never holds a draw in hires" {
    var machine: Machine = .init(0, .superchip_legacy);
    try machine.loadRom(&.{
        0x00, 0xFF, // 0x200: hires
        0xD0, 0x01, // 0x202: draw a row of the font at I = 0
        0xD0, 0x01, // 0x204: draw it again, in the same frame
    });
    for (0..3) |_| try machine.step();
    try testing.expectEqual(@as(u12, 0x206), machine.pc);
}

// The SUPER-CHIP instructions.

test "00FF switches to hires and 00FE back to lores, each clearing the screen" {
    var machine: Machine = .init(0, .superchip);
    try machine.loadRom(&.{
        0x00, 0xFF, // 0x200: hires
        0xA2, 0x0A, // 0x202: I = 0x20A, the sprite below
        0x60, 0x01, // 0x204: V0 = 1
        0xD0, 0x01, // 0x206: draw 1 row at (1, 1)
        0x00, 0xFE, // 0x208: lores
        0x80, // 0x20A: one pixel, in column 0
    });
    machine.planes[0][0] = true;
    try machine.step();
    try testing.expect(machine.hires);
    try testing.expect(std.mem.allEqual(bool, &machine.planes[0], false));

    // In hires a sprite pixel is one pixel of the screen.
    for (0..3) |_| try machine.step();
    try testing.expect(machine.pixel(1, 1));
    try testing.expectEqual(@as(usize, 1), std.mem.countScalar(bool, &machine.planes[0], true));
    try testing.expect(!machine.fitsLores());

    try machine.step();
    try testing.expect(!machine.hires);
    try testing.expect(std.mem.allEqual(bool, &machine.planes[0], false));
}

test "mode_switch_clears decides whether a mode switch keeps the picture" {
    var machine: Machine = .init(0, .superchip_legacy);
    try machine.loadRom(&.{ 0x00, 0xFF }); // hires
    machine.planes[0][0] = true;
    try machine.step();
    try testing.expect(machine.hires);
    try testing.expect(machine.planes[0][0]);
}

/// A 16x16 sprite with its first and last columns lit: two bytes per row,
/// 0x80 and 0x01.
const edge_columns_sprite: [32]u8 = blk: {
    var sprite: [32]u8 = undefined;
    for (0..16) |row| {
        sprite[2 * row] = 0x80;
        sprite[2 * row + 1] = 0x01;
    }
    break :blk sprite;
};

test "DXY0 draws a 16x16 sprite, two bytes per row" {
    const program = [_]u8{
        0x00, 0xFF, // 0x200: hires
        0xA2, 0x06, // 0x202: I = 0x206, the sprite below
        0xD0, 0x00, // 0x204: draw the big sprite at (0, 0)
    } ++ edge_columns_sprite;
    const machine = try runWith(.superchip, &program, 3);
    for (0..16) |y| {
        try testing.expect(machine.pixel(0, y));
        try testing.expect(machine.pixel(15, y));
    }
    try testing.expectEqual(@as(usize, 32), std.mem.countScalar(bool, &machine.planes[0], true));
}

test "lores_dxy0_8x16 decides the size of DXY0 in lores" {
    const program = [_]u8{
        0xA2, 0x04, // 0x200: I = 0x204, the sprite below
        0xD0, 0x00, // 0x202: draw the big sprite at (0, 0)
    } ++ @as([32]u8, @splat(0xFF));
    const modern = try runWith(.superchip, &program, 2);
    try testing.expectEqual(@as(usize, 16 * 16), litLoresPixels(&modern));
    const legacy = try runWith(.superchip_legacy, &program, 2);
    try testing.expectEqual(@as(usize, 8 * 16), litLoresPixels(&legacy));
}

test "hires_vf_counts_rows decides what VF says after a draw in hires" {
    const program = [_]u8{
        0x00, 0xFF, // 0x200: hires
        0xA2, 0x0A, // 0x202: I = 0x20A, the sprite below
        0x60, 0x3E, // 0x204: V0 = 62, two rows from the bottom
        0xD1, 0x03, // 0x206: draw 3 rows at (V1, V0) = (0, 62): the last one is cut off
        0xD1, 0x03, // 0x208: draw them again, erasing the two rows on screen
        0x80, 0x80, 0x80, // 0x20A: three rows of one pixel
    };
    // Counting rows: 1 cut off, then 2 erased and 1 cut off.
    var legacy = try runWith(.superchip_legacy, &program, 4);
    try testing.expectEqual(@as(u8, 1), legacy.v[0xF]);
    try legacy.step();
    try testing.expectEqual(@as(u8, 3), legacy.v[0xF]);
    // Otherwise: nothing erased, then something erased.
    var modern = try runWith(.superchip, &program, 4);
    try testing.expectEqual(@as(u8, 0), modern.v[0xF]);
    try modern.step();
    try testing.expectEqual(@as(u8, 1), modern.v[0xF]);
}

/// Program for the lores scroll tests: draws one lores pixel at (0, 0), then
/// runs `scroll`, a scroll instruction.
fn loresScrollProgram(scroll: u8) [7]u8 {
    return .{
        0xA2, 0x06, // 0x200: I = 0x206, the sprite below
        0xD0, 0x01, // 0x202: draw 1 row at (0, 0)
        0x00, scroll, // 0x204: the scroll
        0x80, // 0x206: one pixel, in column 0
    };
}

test "00CN scrolls the picture down N pixels, or N hires pixels with half_pixel_scroll" {
    const program = loresScrollProgram(0xC1);
    const modern = try runWith(.superchip, &program, 3);
    try testing.expect(!loresPixel(&modern, 0, 0));
    try testing.expect(loresPixel(&modern, 0, 1));
    try testing.expect(modern.fitsLores());

    // Half a lores pixel: the block now straddles two lores rows.
    const legacy = try runWith(.superchip_legacy, &program, 3);
    try testing.expect(!legacy.pixel(0, 0));
    try testing.expect(legacy.pixel(0, 1));
    try testing.expect(legacy.pixel(0, 2));
    try testing.expect(!legacy.fitsLores());
}

test "00FB scrolls the picture 4 pixels right, or 4 hires pixels with half_pixel_scroll" {
    const program = loresScrollProgram(0xFB);
    const modern = try runWith(.superchip, &program, 3);
    try testing.expect(loresPixel(&modern, 4, 0));
    try testing.expectEqual(@as(usize, 1), litLoresPixels(&modern));
    const legacy = try runWith(.superchip_legacy, &program, 3);
    try testing.expect(loresPixel(&legacy, 2, 0));
    try testing.expectEqual(@as(usize, 1), litLoresPixels(&legacy));
}

test "00CN, 00FB and 00FC scroll by hires pixels in hires" {
    var machine = try runWith(.superchip, &.{
        0x00, 0xFF, // 0x200: hires
        0xA2, 0x0E, // 0x202: I = 0x20E, the sprite below
        0x60, 0x08, // 0x204: V0 = 8
        0xD0, 0x01, // 0x206: draw 1 row at (8, 8)
        0x00, 0xC3, // 0x208: scroll down 3
        0x00, 0xFB, // 0x20A: scroll right 4
        0x00, 0xFC, // 0x20C: scroll left 4
        0x80, // 0x20E: one pixel, in column 0
    }, 5);
    try testing.expect(machine.pixel(8, 11));
    try machine.step();
    try testing.expect(machine.pixel(12, 11));
    try machine.step();
    try testing.expect(machine.pixel(8, 11));
    try testing.expectEqual(@as(usize, 1), std.mem.countScalar(bool, &machine.planes[0], true));
}

test "00FC drops the pixels pushed past the left edge" {
    var machine: Machine = .init(0, .superchip);
    try machine.loadRom(&.{ 0x00, 0xFC });
    // Lores pixel (1, 0), which a scroll of 4 lores pixels pushes off the screen.
    for (0..2) |y| {
        for (2..4) |x| machine.planes[0][y * hires_width + x] = true;
    }
    try machine.step();
    try testing.expect(std.mem.allEqual(bool, &machine.planes[0], false));
}

test "00FD ends the program and leaves pc on it" {
    var machine: Machine = .init(0, .superchip);
    try machine.loadRom(&.{ 0x00, 0xFD });
    try testing.expectError(error.Exited, machine.step());
    try testing.expectEqual(@as(u12, program_start), machine.pc);
}

test "FX75 saves V0 to VX in the flags and FX85 loads them back" {
    var machine = try testRun(&.{
        0x60, 0x11, // 0x200: V0 = 0x11
        0x61, 0x22, // 0x202: V1 = 0x22
        0x62, 0x33, // 0x204: V2 = 0x33, which F175 must not save
        0xF1, 0x75, // 0x206: save V0-V1 in the flags
        0x60, 0x00, // 0x208: V0 = 0
        0x61, 0x00, // 0x20A: V1 = 0
        0xF1, 0x85, // 0x20C: load V0-V1 from the flags
    }, 4);
    try testing.expectEqualSlices(u8, &.{ 0x11, 0x22, 0 }, machine.flags[0..3]);
    try testing.expect(machine.flags_saved);

    for (0..3) |_| try machine.step();
    try testing.expectEqualSlices(u8, &.{ 0x11, 0x22, 0x33 }, machine.v[0..3]);
}

test "FX85 loads the flags a frontend restored" {
    var machine: Machine = .init(0, .superchip);
    try machine.loadRom(&.{ 0xFF, 0x85 }); // load V0-VF from the flags
    for (&machine.flags, 0..) |*flag, index| flag.* = @intCast(index + 1);
    try machine.step();
    try testing.expectEqualSlices(u8, &machine.flags, &machine.v);
    try testing.expect(!machine.flags_saved);
}

// The XO-CHIP instructions.

test "F000 NNNN loads a 16-bit address into I and moves pc past it" {
    const machine = try testRun(&.{
        0xF0, 0x00, 0xAB, 0xCD, // 0x200: I = 0xABCD
        0x6A, 0x01, // 0x204: VA = 1, where pc goes next
    }, 2);
    try testing.expectEqual(@as(u16, 0xABCD), machine.i);
    try testing.expectEqual(@as(u8, 1), machine.v[0xA]);
    try testing.expectEqual(@as(u12, 0x206), machine.pc);
}

test "FX00 with X other than 0 is not an instruction" {
    var machine: Machine = .init(0, .octo);
    try machine.loadRom(&.{ 0xF1, 0x00 });
    try testing.expectError(error.InvalidOpcode, machine.step());
}

test "a skip jumps over all four bytes of F000 NNNN" {
    const machine = try testRun(&.{
        0x6A, 0x05, // 0x200: VA = 5
        0x3A, 0x05, // 0x202: skip the next instruction, since VA == 5
        0xF0, 0x00, 0x12, 0x34, // 0x204: I = 0x1234, skipped
    }, 2);
    try testing.expectEqual(@as(u12, 0x208), machine.pc);
    try testing.expectEqual(@as(u16, 0), machine.i);
}

test "I reaches all 64 KiB and wraps at its end" {
    const machine = try testRun(&.{
        0xF0, 0x00, 0xFF, 0xFF, // 0x200: I = 0xFFFF, the last byte of memory
        0x60, 0x11, // 0x204: V0 = 0x11
        0x61, 0x22, // 0x206: V1 = 0x22
        0xF1, 0x55, // 0x208: store V0-V1 at I
    }, 4);
    try testing.expectEqual(@as(u8, 0x11), machine.memory[0xFFFF]);
    try testing.expectEqual(@as(u8, 0x22), machine.memory[0x0000]);
}

test "5XY2 saves VX to VY from I in their order, leaving I alone" {
    const program = [_]u8{
        0x61, 0x11, // 0x200: V1 = 0x11
        0x62, 0x22, // 0x202: V2 = 0x22
        0x63, 0x33, // 0x204: V3 = 0x33
        0xA3, 0x00, // 0x206: I = 0x300
        0x51, 0x32, // 0x208: save V1 to V3
        0xA3, 0x10, // 0x20A: I = 0x310
        0x53, 0x12, // 0x20C: save V3 down to V1
    };
    const machine = try testRun(&program, 7);
    try testing.expectEqualSlices(u8, &.{ 0x11, 0x22, 0x33 }, machine.memory[0x300..][0..3]);
    try testing.expectEqualSlices(u8, &.{ 0x33, 0x22, 0x11 }, machine.memory[0x310..][0..3]);
    try testing.expectEqual(@as(u16, 0x310), machine.i);
}

test "5XY3 loads VX to VY from I in their order, leaving I alone" {
    var machine: Machine = .init(0, .octo);
    try machine.loadRom(&.{
        0xA3, 0x00, // 0x200: I = 0x300
        0x5A, 0xC3, // 0x202: load VA to VC
        0x5F, 0xE3, // 0x204: load VF down to VE
    });
    @memcpy(machine.memory[0x300..][0..3], &[_]u8{ 7, 8, 9 });
    for (0..3) |_| try machine.step();
    try testing.expectEqualSlices(u8, &.{ 7, 8, 9 }, machine.v[0xA..0xD]);
    try testing.expectEqualSlices(u8, &.{ 8, 7 }, machine.v[0xE..0x10]);
    try testing.expectEqual(@as(u16, 0x300), machine.i);
}

/// The index of hires pixel (`x`, `y`) in a plane.
fn pixelIndex(x: usize, y: usize) usize {
    return y * hires_width + x;
}

test "FN01 picks the planes a sprite goes on, and color reads both" {
    const machine = try testRun(&.{
        0x00, 0xFF, // 0x200: hires
        0xA2, 0x14, // 0x202: I = 0x214, the sprites below
        0xF2, 0x01, // 0x204: select the second plane
        0xD0, 0x01, // 0x206: draw 1 row at (V0, V0) = (0, 0)
        0x60, 0x02, // 0x208: V0 = 2
        0xF3, 0x01, // 0x20A: select both planes
        0xD0, 0x01, // 0x20C: draw 1 row at (2, 2), the first plane's then the second's
        0xF1, 0x01, // 0x20E: select the first plane
        0x60, 0x04, // 0x210: V0 = 4
        0xD0, 0x01, // 0x212: draw 1 row at (4, 4)
        0x80, 0xC0, // 0x214: a row for the first plane, then one for the second
    }, 10);
    try testing.expectEqual(@as(u2, 2), machine.color(0, 0));
    try testing.expectEqual(@as(u2, 3), machine.color(2, 2));
    try testing.expectEqual(@as(u2, 2), machine.color(3, 2));
    try testing.expectEqual(@as(u2, 1), machine.color(4, 4));
    try testing.expect(!machine.pixel(5, 4));
    // Drawing on two planes leaves I where it was.
    try testing.expectEqual(@as(u16, 0x214), machine.i);
}

test "a pixel erased on the second plane sets VF" {
    var machine: Machine = .init(0, .octo);
    try machine.loadRom(&.{
        0x00, 0xFF, // 0x200: hires
        0xF2, 0x01, // 0x202: select the second plane
        0xA2, 0x08, // 0x204: I = 0x208, the sprite below
        0xD0, 0x01, // 0x206: draw 1 row at (0, 0)
        0x80, // 0x208: one pixel, in column 0
    });
    try machine.step();
    machine.planes[1][pixelIndex(0, 0)] = true;
    for (0..3) |_| try machine.step();
    try testing.expectEqual(@as(u8, 1), machine.v[0xF]);
    try testing.expect(!machine.pixel(0, 0));
}

test "with no plane selected a sprite draws nothing and clears VF" {
    const machine = try testRun(&.{
        0x6F, 0x07, // 0x200: VF = 7
        0xF0, 0x01, // 0x202: select no plane
        0xA2, 0x08, // 0x204: I = 0x208, the sprite below
        0xD0, 0x01, // 0x206: draw 1 row at (0, 0)
        0xFF, // 0x208: a full row
    }, 4);
    try testing.expectEqual(@as(u8, 0), machine.v[0xF]);
    try testing.expect(std.mem.allEqual(bool, &machine.planes[0], false));
}

test "00E0 clears only the selected planes" {
    var machine: Machine = .init(0, .octo);
    try machine.loadRom(&.{
        0xF2, 0x01, // 0x200: select the second plane
        0x00, 0xE0, // 0x202: clear
    });
    machine.planes[0][0] = true;
    machine.planes[1][0] = true;
    for (0..2) |_| try machine.step();
    try testing.expect(machine.planes[0][0]);
    try testing.expect(!machine.planes[1][0]);
}

test "00DN scrolls the selected planes up, and the others stay" {
    var machine: Machine = .init(0, .octo);
    try machine.loadRom(&.{
        0x00, 0xFF, // 0x200: hires, which clears both planes
        0xF2, 0x01, // 0x202: select the second plane
        0x00, 0xD3, // 0x204: scroll up 3 pixels
    });
    try machine.step();
    machine.planes[0][pixelIndex(5, 10)] = true;
    machine.planes[1][pixelIndex(5, 10)] = true;
    for (0..2) |_| try machine.step();
    try testing.expect(machine.planes[0][pixelIndex(5, 10)]);
    try testing.expect(!machine.planes[1][pixelIndex(5, 10)]);
    try testing.expect(machine.planes[1][pixelIndex(5, 7)]);
}

test "fitsLores is false when a block's pixels differ in colour" {
    var machine: Machine = .init(0, .octo);
    for (0..2) |y| {
        for (0..2) |x| machine.planes[0][pixelIndex(x, y)] = true;
    }
    try testing.expect(machine.fitsLores());
    machine.planes[1][pixelIndex(0, 0)] = true;
    try testing.expect(!machine.fitsLores());
}

test "F002 loads the audio pattern from I, which starts out null" {
    var machine: Machine = .init(0, .octo);
    try machine.loadRom(&.{
        0xA2, 0x04, // 0x200: I = 0x204, the pattern below
        0xF0, 0x02, // 0x202: load the audio pattern
        0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, // 0x204: the pattern
        0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF,
    });
    try testing.expectEqual(null, machine.audio_pattern);
    for (0..2) |_| try machine.step();
    try testing.expectEqualSlices(u8, machine.memory[0x204..][0..16], &machine.audio_pattern.?);
}

test "FX02 with X other than 0 is not an instruction" {
    var machine: Machine = .init(0, .octo);
    try machine.loadRom(&.{ 0xF1, 0x02 });
    try testing.expectError(error.InvalidOpcode, machine.step());
}

test "FX3A sets the pitch to VX, from 64" {
    const machine = try testRun(&.{ 0x65, 0xC8, 0xF5, 0x3A }, 1);
    try testing.expectEqual(@as(u8, 64), machine.pitch);
    var after = machine;
    try after.step();
    try testing.expectEqual(@as(u8, 200), after.pitch);
}

test "FX30 points I at the big glyph for the low nibble of VX" {
    const machine = try testRun(&.{ 0x60, 0x17, 0xF0, 0x30 }, 2);
    try testing.expectEqual(font.bigGlyphAddress(0x7), machine.i);
    try testing.expectEqualSlices(u8, font.big_data[70..80], machine.memory[machine.i..][0..10]);
}
