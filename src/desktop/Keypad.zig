//! The CHIP-8 keypad on the computer keyboard: which keyboard key stands for
//! which keypad key, and when a key counts as held.
//!
//! The 16 keys sit on the left block of the keyboard, in the same 4x4 grid as
//! the COSMAC VIP's keypad. The match is by key position on a US layout,
//! where the terminal reports it, so other layouts keep the same grid:
//!
//!     keypad      keyboard
//!     1 2 3 C     1 2 3 4
//!     4 5 6 D     Q W E R
//!     7 8 9 E     A S D F
//!     A 0 B F     Z X C V
//!
//! A held key is held from its press to its release, with two exceptions:
//! - A key stays held for at least `min_hold_frames`, so a tap whose press
//!   and release both reach the UI within one frame still shows up to the
//!   program, which only looks at the keys while it runs.
//! - Until a release of a keypad key has arrived, the keypad cannot count on
//!   one, so a key lets go `auto_release_frames` after its last press;
//!   holding it down keeps it held through the terminal's key repeat. Which
//!   terminals report releases cannot be told from the platform alone: the
//!   Windows console reports them in Windows Terminal, but in the VS Code
//!   terminal panel the release of a typed character never arrives.

const std = @import("std");
const chip8 = @import("chip8");

const Keypad = @This();

/// Frames a key stays held after a press, even if its release comes sooner:
/// about 67 ms, long enough for programs that check the keys every few frames.
pub const min_hold_frames = 4;

/// Frames after its last press that a key lets go by itself, while releases
/// are not known to be reported: about 133 ms, longer than the gap between
/// two presses of a typical key repeat.
pub const auto_release_frames = 8;

/// One keypad key as the UI tracks it.
const KeyState = struct {
    held: bool = false,
    /// Frames left before the key may let go.
    frames_left: u8 = 0,
    /// The key lets go as soon as `frames_left` reaches zero. Set by a release
    /// that arrives early, or at the press itself when releases are not reported.
    releasing: bool = false,
};

keys: [16]KeyState = @splat(.{}),
/// Whether the terminal is known to report key releases: set at the start
/// when the terminal says so, or by the first release of a keypad key.
releases_reported: bool,

/// The keypad key at the position of keyboard key `codepoint`, or null if
/// that key is not part of the keypad. Letters match in either case.
pub fn keyAt(codepoint: u21) ?u4 {
    return switch (codepoint) {
        '1' => 0x1,
        '2' => 0x2,
        '3' => 0x3,
        '4' => 0xC,
        'q', 'Q' => 0x4,
        'w', 'W' => 0x5,
        'e', 'E' => 0x6,
        'r', 'R' => 0xD,
        'a', 'A' => 0x7,
        's', 'S' => 0x8,
        'd', 'D' => 0x9,
        'f', 'F' => 0xE,
        'z', 'Z' => 0xA,
        'x', 'X' => 0x0,
        'c', 'C' => 0xB,
        'v', 'V' => 0xF,
        else => null,
    };
}

/// Records a press of `key`, or a repeat of one while the key is held down.
pub fn press(self: *Keypad, key: u4) void {
    self.keys[key] = .{
        .held = true,
        .frames_left = if (self.releases_reported) min_hold_frames else auto_release_frames,
        .releasing = !self.releases_reported,
    };
}

/// Records a release of `key`. It takes effect at once if the key has been
/// held long enough, otherwise when `min_hold_frames` have passed.
pub fn release(self: *Keypad, key: u4) void {
    // A release arrived, so the terminal reports them: from the next press
    // on, keys wait for their release instead of letting go by themselves.
    self.releases_reported = true;
    const state = &self.keys[key];
    if (state.frames_left == 0) state.* = .{} else state.releasing = true;
}

/// Lets go of every key, for when the terminal loses focus: the releases of
/// keys held at that moment go to another window and never arrive here.
pub fn releaseAll(self: *Keypad) void {
    self.keys = @splat(.{});
}

/// Counts down the hold time of every key by one frame, and lets go of the
/// keys whose time ran out with a release pending. Call it once for each
/// frame the machine runs, after it has run: frames in which it is paused
/// do not count, so a key tapped then is still held when it goes on.
pub fn endFrame(self: *Keypad) void {
    for (&self.keys) |*state| {
        if (state.frames_left > 0) state.frames_left -= 1;
        if (state.frames_left == 0 and state.releasing) state.* = .{};
    }
}

/// Hands the held state of every key to `machine`.
pub fn apply(self: *const Keypad, machine: *chip8.Machine) void {
    for (self.keys, 0..) |state, key| machine.setKey(@intCast(key), state.held);
}

const testing = std.testing;

test "keyAt maps the left block of the keyboard to the keypad grid" {
    try testing.expectEqual(@as(?u4, 0x1), keyAt('1'));
    try testing.expectEqual(@as(?u4, 0xC), keyAt('4'));
    try testing.expectEqual(@as(?u4, 0x0), keyAt('x'));
    try testing.expectEqual(@as(?u4, 0xF), keyAt('V'));
    try testing.expectEqual(@as(?u4, null), keyAt('5'));
    try testing.expectEqual(@as(?u4, null), keyAt('t'));
}

/// Runs `frames` frames on `keypad`, as the UI does between machine runs.
fn endFrames(keypad: *Keypad, frames: usize) void {
    for (0..frames) |_| keypad.endFrame();
}

test "a key stays held from its press to its release" {
    var keypad: Keypad = .{ .releases_reported = true };
    keypad.press(0x5);
    endFrames(&keypad, 20);
    try testing.expect(keypad.keys[0x5].held);
    keypad.release(0x5);
    try testing.expect(!keypad.keys[0x5].held);
}

test "a quick tap stays held for the minimum number of frames" {
    var keypad: Keypad = .{ .releases_reported = true };
    keypad.press(0x5);
    keypad.release(0x5);
    endFrames(&keypad, min_hold_frames - 1);
    try testing.expect(keypad.keys[0x5].held);
    keypad.endFrame();
    try testing.expect(!keypad.keys[0x5].held);
}

test "without reported releases a key lets go after its last press" {
    var keypad: Keypad = .{ .releases_reported = false };
    keypad.press(0x5);
    endFrames(&keypad, auto_release_frames - 1);
    // A repeat of the key restarts its time.
    keypad.press(0x5);
    endFrames(&keypad, auto_release_frames - 1);
    try testing.expect(keypad.keys[0x5].held);
    keypad.endFrame();
    try testing.expect(!keypad.keys[0x5].held);
}

test "the first release switches the keypad to waiting for releases" {
    var keypad: Keypad = .{ .releases_reported = false };
    keypad.press(0x5);
    keypad.release(0x5);
    try testing.expect(keypad.releases_reported);

    // The next press is held until its release, however long that takes.
    endFrames(&keypad, auto_release_frames);
    keypad.press(0x6);
    endFrames(&keypad, auto_release_frames * 4);
    try testing.expect(keypad.keys[0x6].held);
}

test "apply hands the held keys to the machine" {
    var keypad: Keypad = .{ .releases_reported = true };
    var machine: chip8.Machine = .init(0, .cosmac_vip);
    keypad.press(0xA);
    keypad.apply(&machine);
    try testing.expect(machine.keys[0xA]);
    try testing.expect(!machine.keys[0xB]);

    keypad.releaseAll();
    keypad.apply(&machine);
    try testing.expect(!machine.keys[0xA]);
}
