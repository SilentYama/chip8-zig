//! The behaviours that differ between CHIP-8 interpreters, one setting each.

/// Programs were written for many interpreters over the years, and some rely
/// on how theirs did a handful of things: whether OR resets VF, whether a
/// register dump moves I, and so on. These are the six behaviours Timendus'
/// quirks test ROM checks. A program runs as its author intended only with
/// the settings it was written for; the profiles below cover the common cases.
///
/// Each field is true when the machine behaves as the field's name says. The
/// struct is packed into one byte, field by field from the lowest bit, so a
/// frontend outside Zig, such as the browser page, can pass all the settings
/// as one number.
pub const Quirks = packed struct(u8) {
    /// Bit 0. 8XY1, 8XY2 and 8XY3 (OR, AND, XOR) set VF to 0, a side effect
    /// of how the COSMAC VIP's interpreter ran them.
    vf_reset: bool,
    /// Bit 1. FX55 and FX65 leave I just past the last register stored or
    /// loaded, at I + X + 1; otherwise I does not change.
    memory_increments_i: bool,
    /// Bit 2. DXYN waits for the display to start a new frame, so at most one
    /// sprite is drawn per 60 Hz frame, as on the COSMAC VIP, where the
    /// interpreter drew during the display's vertical blank.
    display_wait: bool,
    /// Bit 3. Sprites that cross an edge of the screen come back on the
    /// opposite side; otherwise the part past the edge is cut off. The
    /// sprite's starting position wraps either way.
    wrap_sprites: bool,
    /// Bit 4. 8XY6 and 8XYE shift VY and store the result in VX; otherwise
    /// they shift VX in place and ignore VY.
    shift_reads_vy: bool,
    /// Bit 5. BNNN is read as BXNN, a jump to XNN + VX; otherwise it jumps to
    /// NNN + V0.
    jump_with_vx: bool,
    _: u2 = 0,

    /// The original interpreter, on the RCA COSMAC VIP of 1977: what the
    /// oldest programs and Timendus' CHIP-8 platform expect.
    pub const cosmac_vip: Quirks = .{
        .vf_reset = true,
        .memory_increments_i = true,
        .display_wait = true,
        .wrap_sprites = false,
        .shift_reads_vy = true,
        .jump_with_vx = false,
    };

    /// The defaults of Octo, the tool most CHIP-8 programs of the last decade
    /// were written in, which the XO-CHIP extension also specifies: the
    /// COSMAC VIP's behaviour with sprites that wrap, no VF reset and no
    /// display wait. Most of the CHIP-8 Archive's programs expect these.
    pub const octo: Quirks = .{
        .vf_reset = false,
        .memory_increments_i = true,
        .display_wait = false,
        .wrap_sprites = true,
        .shift_reads_vy = true,
        .jump_with_vx = false,
    };

    /// SUPER-CHIP as it ran on HP 48 calculators, the behaviour programs
    /// written for it expect: shifts and register dumps that ignore VY and
    /// I, and BXNN.
    pub const superchip: Quirks = .{
        .vf_reset = false,
        .memory_increments_i = false,
        .display_wait = false,
        .wrap_sprites = false,
        .shift_reads_vy = false,
        .jump_with_vx = true,
    };

    /// The settings packed into one byte: the form a frontend outside Zig
    /// passes them in.
    pub fn toBits(self: Quirks) u8 {
        return @bitCast(self);
    }

    /// The settings from their packed form; the two unused high bits are
    /// ignored.
    pub fn fromBits(bits: u8) Quirks {
        var quirks: Quirks = @bitCast(bits);
        quirks._ = 0;
        return quirks;
    }
};

test "the packed form keeps every setting" {
    const std = @import("std");
    for ([_]Quirks{ .cosmac_vip, .octo, .superchip }) |quirks| {
        try std.testing.expectEqual(quirks, Quirks.fromBits(quirks.toBits()));
    }
    // Bit 0 is vf_reset and bit 3 wrap_sprites, in declaration order.
    try std.testing.expectEqual(@as(u8, 0b0000_1001), (Quirks{
        .vf_reset = true,
        .memory_increments_i = false,
        .display_wait = false,
        .wrap_sprites = true,
        .shift_reads_vy = false,
        .jump_with_vx = false,
    }).toBits());
}
