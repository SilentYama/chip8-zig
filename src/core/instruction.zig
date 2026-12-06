//! Decoding of CHIP-8 instructions.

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
};

test "decode splits a word into nibbles" {
    const std = @import("std");
    const instruction: Instruction = .decode(0xD123);
    try std.testing.expectEqual(@as(u4, 0xD), instruction.group);
    try std.testing.expectEqual(@as(u4, 0x1), instruction.x);
    try std.testing.expectEqual(@as(u4, 0x2), instruction.y);
    try std.testing.expectEqual(@as(u4, 0x3), instruction.n);
    try std.testing.expectEqual(@as(u8, 0x23), instruction.nn());
    try std.testing.expectEqual(@as(u12, 0x123), instruction.nnn());
    try std.testing.expectEqual(@as(u16, 0xD123), instruction.raw());
}
