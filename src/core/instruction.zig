//! Decoding of CHIP-8 instructions, and the instruction set each belongs to.

/// The instruction sets this emulator runs, oldest first: SUPER-CHIP adds to
/// CHIP-8, and XO-CHIP to SUPER-CHIP.
pub const Platform = enum(u2) {
    chip8,
    superchip,
    xochip,

    /// The newer of two platforms: the one whose instruction set holds both.
    pub fn newer(a: Platform, b: Platform) Platform {
        return @fromBackingInt(@intCast(@max(@backingInt(a), @backingInt(b))));
    }
};

/// One CHIP-8 instruction: a 16-bit word whose four nibbles are named the way
/// every CHIP-8 reference writes opcodes, as in `DXYN`, `6XNN` or `1NNN`.
///
/// It is a packed struct over `u16`, so decoding a word is a single bit cast.
/// Zig lays out packed fields starting from the least significant bit, which
/// is why the fields below run from the last nibble to the first.
pub const Instruction = packed struct(u16) {
    /// Fourth nibble: a 4-bit constant, such as the sprite height in DXYN or
    /// the operation selector in 8XYN.
    n: u4,
    /// Third nibble: the second register operand, VY.
    y: u4,
    /// Second nibble: the first register operand, VX.
    x: u4,
    /// First nibble: the instruction group, which picks the kind of operation.
    group: u4,

    /// Splits a raw instruction word into its fields.
    pub fn decode(word: u16) Instruction {
        return @bitCast(word);
    }

    /// The raw instruction word, as it is stored in memory.
    pub fn raw(self: Instruction) u16 {
        return @bitCast(self);
    }

    /// The low byte, written NN in opcodes like 6XNN.
    pub fn nn(self: Instruction) u8 {
        return @truncate(self.raw());
    }

    /// The low 12 bits, an address written NNN in opcodes like 1NNN.
    pub fn nnn(self: Instruction) u12 {
        return @truncate(self.raw());
    }

    /// How many bytes the instruction takes in memory: 4 for XO-CHIP's
    /// F000 NNNN, whose address is the word after it, 2 for every other.
    pub fn size(self: Instruction) u3 {
        return if (self.raw() == 0xF000) 4 else 2;
    }

    /// The platform that added this instruction, which tells from the
    /// instructions a program runs what it was written for: unlike a scan of
    /// its bytes, which finds the same words in its sprites and data. DXY0
    /// counts as CHIP-8, since a CHIP-8 program can run into it and the COSMAC
    /// VIP drew nothing for it; so does a word that is no instruction.
    pub fn platform(self: Instruction) Platform {
        return switch (self.raw()) {
            // Scrolling down, sideways, exit and the two modes.
            0x00C0...0x00CF, 0x00FB...0x00FF => .superchip,
            // Scrolling up.
            0x00D0...0x00DF => .xochip,
            else => switch (self.group) {
                // 5XY2 and 5XY3, the register ranges.
                0x5 => if (self.n == 0x2 or self.n == 0x3) .xochip else .chip8,
                0xF => switch (self.nn()) {
                    // The big font and the flags.
                    0x30, 0x75, 0x85 => .superchip,
                    // The long load, the planes, the audio pattern and the pitch.
                    0x00, 0x01, 0x02, 0x3A => .xochip,
                    else => .chip8,
                },
                else => .chip8,
            },
        };
    }
};

const std = @import("std");

test "decode splits a word into nibbles" {
    const instruction: Instruction = .decode(0xD123);
    try std.testing.expectEqual(@as(u4, 0xD), instruction.group);
    try std.testing.expectEqual(@as(u4, 0x1), instruction.x);
    try std.testing.expectEqual(@as(u4, 0x2), instruction.y);
    try std.testing.expectEqual(@as(u4, 0x3), instruction.n);
    try std.testing.expectEqual(@as(u8, 0x23), instruction.nn());
    try std.testing.expectEqual(@as(u12, 0x123), instruction.nnn());
    try std.testing.expectEqual(@as(u16, 0xD123), instruction.raw());
}

test "size counts the word after F000 as part of it" {
    try std.testing.expectEqual(@as(u3, 4), Instruction.decode(0xF000).size());
    try std.testing.expectEqual(@as(u3, 2), Instruction.decode(0xF100).size());
    try std.testing.expectEqual(@as(u3, 2), Instruction.decode(0x00E0).size());
}

test "platform names the instruction set that added an instruction" {
    const cases = [_]struct { u16, Platform }{
        .{ 0x00E0, .chip8 },
        .{ 0x1234, .chip8 },
        .{ 0x5230, .chip8 },
        .{ 0xD120, .chip8 },
        .{ 0xF155, .chip8 },
        .{ 0x00FF, .superchip },
        .{ 0x00C4, .superchip },
        .{ 0x00FB, .superchip },
        .{ 0xF130, .superchip },
        .{ 0xF375, .superchip },
        .{ 0x00D4, .xochip },
        .{ 0x5232, .xochip },
        .{ 0xF000, .xochip },
        .{ 0xF201, .xochip },
        .{ 0xF002, .xochip },
        .{ 0xF43A, .xochip },
    };
    for (cases) |case| {
        try std.testing.expectEqual(case[1], Instruction.decode(case[0]).platform());
    }
}

test "newer picks the platform whose instruction set holds both" {
    try std.testing.expectEqual(Platform.superchip, Platform.chip8.newer(.superchip));
    try std.testing.expectEqual(Platform.xochip, Platform.xochip.newer(.chip8));
    try std.testing.expectEqual(Platform.chip8, Platform.chip8.newer(.chip8));
}
