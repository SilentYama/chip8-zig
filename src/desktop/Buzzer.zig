//! The CHIP-8 buzzer through the terminal bell.
//!
//! The buzzer is a tone that lasts as long as the sound timer runs, while the
//! bell is a single sound of the terminal's choosing (or a flash of the
//! window, with a visual bell). So the bell rings when the buzzer starts,
//! once per sound, however long the sound lasts.

const Buzzer = @This();

/// Frames to wait after a bell before the next one: about 100 ms, so a
/// program that beeps in quick bursts does not queue a bell for each beep.
pub const min_gap_frames = 6;

/// Whether the buzzer was sounding at the end of the previous frame.
was_beeping: bool = false,
/// Frames since the last bell, stopping at `min_gap_frames`.
frames_since_bell: u8 = min_gap_frames,

/// Takes the buzzer state at the end of a frame and returns whether to ring
/// the bell now: the buzzer has just started, and the last bell is far
/// enough back. Call it once per frame.
pub fn update(self: *Buzzer, beeping: bool) bool {
    const started = beeping and !self.was_beeping;
    self.was_beeping = beeping;
    if (self.frames_since_bell < min_gap_frames) self.frames_since_bell += 1;

    if (!started or self.frames_since_bell < min_gap_frames) return false;
    self.frames_since_bell = 0;
    return true;
}

const testing = @import("std").testing;

test "the bell rings once when the buzzer starts, however long it lasts" {
    var buzzer: Buzzer = .{};
    try testing.expect(!buzzer.update(false));
    try testing.expect(buzzer.update(true));
    for (0..30) |_| try testing.expect(!buzzer.update(true));
}

test "a new sound rings again once the gap has passed" {
    var buzzer: Buzzer = .{};
    try testing.expect(buzzer.update(true));
    try testing.expect(!buzzer.update(false));
    // Started again too soon: no bell.
    try testing.expect(!buzzer.update(true));
    try testing.expect(!buzzer.update(false));

    for (0..min_gap_frames) |_| _ = buzzer.update(false);
    try testing.expect(buzzer.update(true));
}
