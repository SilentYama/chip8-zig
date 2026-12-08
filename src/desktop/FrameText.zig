//! The formatted text of one frame of the terminal UI.
//!
//! libvaxis keeps a slice of every text it is given until the frame is
//! rendered, so text formatted while drawing cannot live on the stack of a
//! draw function. It goes here instead, each text after the one before, and
//! the buffer starts over with every frame.

const std = @import("std");

const FrameText = @This();

/// Room for a frame's text: the status lines and the debugger's panels take
/// about 2 KiB at most.
buffer: [4096]u8 = undefined,
/// How much of `buffer` this frame's text fills.
len: usize = 0,

/// Starts a new frame, whose text may overwrite the last one's.
pub fn reset(self: *FrameText) void {
    self.len = 0;
}

/// Formats a text that stays valid until the next `reset`. A full buffer
/// cuts it short, which shows as a line cut off rather than a crash.
pub fn print(self: *FrameText, comptime fmt: []const u8, args: anytype) []const u8 {
    var writer: std.Io.Writer = .fixed(self.buffer[self.len..]);
    writer.print(fmt, args) catch {};
    const text = writer.buffered();
    self.len += text.len;
    return text;
}

test "texts of one frame stay valid together" {
    var text: FrameText = .{};
    const first = text.print("V{X} {X:0>2}", .{ 3, 0x1F });
    const second = text.print("{s}", .{"PC"});
    try std.testing.expectEqualStrings("V3 1F", first);
    try std.testing.expectEqualStrings("PC", second);
}

test "a full buffer cuts the text short" {
    var text: FrameText = .{};
    const filler: [4090]u8 = @splat('x');
    _ = text.print("{s}", .{&filler});
    try std.testing.expectEqualStrings("123456", text.print("{d}", .{123456789}));
}
