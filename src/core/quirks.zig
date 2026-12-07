//! The behaviours that differ between CHIP-8 interpreters, one setting each.

/// Programs were written for many interpreters over the years, and some rely
/// on how theirs did a handful of things: whether OR resets VF, whether a
/// register dump moves I, and so on. The first six settings are the
/// behaviours Timendus' quirks test ROM checks; the other four are where
/// SUPER-CHIP 1.x on the HP 48 differs from the SUPER-CHIP of modern
/// interpreters. A program runs as its author intended only with the
/// settings it was written for; the profiles below cover the common cases.
///
/// Each field is true when the machine behaves as the field's name says. The
/// struct is packed into 16 bits, field by field from the lowest bit, so a
/// frontend outside Zig, such as the browser page, can pass all the settings
/// as one number.
pub const Quirks = packed struct(u16) {
    /// Bit 0. 8XY1, 8XY2 and 8XY3 (OR, AND, XOR) set VF to 0, a side effect
    /// of how the COSMAC VIP's interpreter ran them.
    vf_reset: bool,
    /// Bit 1. FX55 and FX65 leave I just past the last register stored or
    /// loaded, at I + X + 1; otherwise I does not change.
    memory_increments_i: bool,
    /// Bit 2. In lores, DXYN waits for the display to start a new frame, so
    /// at most one sprite is drawn per 60 Hz frame. The COSMAC VIP drew
    /// during the display's vertical blank; SUPER-CHIP on the HP 48 kept
    /// that pace in lores, its compatibility mode, and drew freely in hires,
    /// the mode it described as the faster one. No interpreter waits in
    /// hires, so neither does this setting.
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
    /// Bit 6. In lores, scrolling moves the screen by hires pixels, half a
    /// lores pixel, as SUPER-CHIP 1.x did on the HP 48, whose scrolling
    /// worked on the calculator's own pixels; otherwise it moves by pixels
    /// of the current mode.
    half_pixel_scroll: bool,
    /// Bit 7. 00FE and 00FF, which switch between lores and hires, clear the
    /// screen; otherwise the picture stays, as on the HP 48.
    mode_switch_clears: bool,
    /// Bit 8. In hires, DXYN sets VF to the number of sprite rows that erased
    /// a lit pixel plus the rows cut off at the bottom edge, as SUPER-CHIP
    /// 1.1 did; otherwise VF is 1 when any pixel was erased, in both modes.
    hires_vf_counts_rows: bool,
    /// Bit 9. In lores, DXY0 draws a sprite 8 pixels wide and 16 tall, one
    /// byte per row, as SUPER-CHIP 1.x did; otherwise DXY0 draws 16x16, two
    /// bytes per row, in both modes.
    lores_dxy0_8x16: bool,
    _: u6 = 0,

    /// The original interpreter, on the RCA COSMAC VIP of 1977: what the
    /// oldest programs and Timendus' CHIP-8 platform expect. The VIP had no
    /// SUPER-CHIP instructions, so the settings for them follow the modern
    /// interpreters.
    pub const cosmac_vip: Quirks = .{
        .vf_reset = true,
        .memory_increments_i = true,
        .display_wait = true,
        .wrap_sprites = false,
        .shift_reads_vy = true,
        .jump_with_vx = false,
        .half_pixel_scroll = false,
        .mode_switch_clears = true,
        .hires_vf_counts_rows = false,
        .lores_dxy0_8x16 = false,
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
        .half_pixel_scroll = false,
        .mode_switch_clears = true,
        .hires_vf_counts_rows = false,
        .lores_dxy0_8x16 = false,
    };

    /// SUPER-CHIP as modern interpreters run it, which almost every program
    /// written for SUPER-CHIP expects: shifts and register dumps that ignore
    /// VY and I, BXNN, sprites cut off at the edges and no display wait.
    pub const superchip: Quirks = .{
        .vf_reset = false,
        .memory_increments_i = false,
        .display_wait = false,
        .wrap_sprites = false,
        .shift_reads_vy = false,
        .jump_with_vx = true,
        .half_pixel_scroll = false,
        .mode_switch_clears = true,
        .hires_vf_counts_rows = false,
        .lores_dxy0_8x16 = false,
    };

    /// SUPER-CHIP 1.1 as it ran on HP 48 calculators: the modern profile,
    /// plus the display wait in lores, half-pixel scrolling in lores, mode
    /// switches that keep the picture, VF counting rows in hires and 8x16
    /// big sprites in lores. Timendus' test suite calls it the legacy
    /// flavour; most programs for it also run with `superchip`.
    pub const superchip_legacy: Quirks = .{
        .vf_reset = false,
        .memory_increments_i = false,
        .display_wait = true,
        .wrap_sprites = false,
        .shift_reads_vy = false,
        .jump_with_vx = true,
        .half_pixel_scroll = true,
        .mode_switch_clears = false,
        .hires_vf_counts_rows = true,
        .lores_dxy0_8x16 = true,
    };

    /// The settings packed into 16 bits: the form a frontend outside Zig
    /// passes them in.
    pub fn toBits(self: Quirks) u16 {
        return @bitCast(self);
    }

    /// The settings from their packed form; the unused high bits are ignored.
    pub fn fromBits(bits: u16) Quirks {
        var quirks: Quirks = @bitCast(bits);
        quirks._ = 0;
        return quirks;
    }
};

test "the packed form keeps every setting" {
    const std = @import("std");
    for ([_]Quirks{ .cosmac_vip, .octo, .superchip, .superchip_legacy }) |quirks| {
        try std.testing.expectEqual(quirks, Quirks.fromBits(quirks.toBits()));
    }
    // Bit 0 is vf_reset, bit 3 wrap_sprites and bit 9 lores_dxy0_8x16, in
    // declaration order.
    try std.testing.expectEqual(@as(u16, 0b10_0000_1001), (Quirks{
        .vf_reset = true,
        .memory_increments_i = false,
        .display_wait = false,
        .wrap_sprites = true,
        .shift_reads_vy = false,
        .jump_with_vx = false,
        .half_pixel_scroll = false,
        .mode_switch_clears = false,
        .hires_vf_counts_rows = false,
        .lores_dxy0_8x16 = true,
    }).toBits());
}
