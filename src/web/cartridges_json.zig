//! Build tool: writes the cartridge list of src/cartridges as JSON for the
//! browser page, which fetches it at start. `zig build web` runs it on the
//! build machine, whatever the target, and installs its output beside the
//! page as cartridges.json.

const std = @import("std");
const chip8 = @import("chip8");
const cartridges = @import("cartridges");

/// One cartridge as the page reads it: the list's fields, with the quirks
/// packed as the page passes them to `load`, and the colours as #rrggbb, the
/// form CSS takes them in.
const Entry = struct {
    file: []const u8,
    title: []const u8,
    authors: []const u8,
    /// "chip8", "superchip" or "xochip": the keys of `PLATFORMS` in main.js.
    platform: chip8.Platform,
    speed: u16,
    keys: []const u8,
    quirks: u16,
    colors: ?[4][7]u8,
};

/// Writes the list to the file named by the only argument.
pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) std.process.fatal("usage: {s} <cartridges.json>", .{args[0]});

    var entries: [cartridges.all.len]Entry = undefined;
    for (cartridges.all, &entries) |cartridge, *entry| entry.* = .{
        .file = cartridge.file,
        .title = cartridge.title,
        .authors = cartridge.authors,
        .platform = cartridge.platform,
        .speed = cartridge.speed,
        .keys = cartridge.keys,
        .quirks = cartridge.quirks().toBits(),
        .colors = if (cartridge.colors) |colors| hexColors(colors) else null,
    };
    const json = try std.json.Stringify.valueAlloc(arena, entries, .{ .whitespace = .indent_2 });
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[1], .data = json });
}

/// Four 0xRRGGBB colours as "#rrggbb".
fn hexColors(colors: [4]u24) [4][7]u8 {
    var hex: [4][7]u8 = undefined;
    for (colors, &hex) |color, *text| {
        // Cannot fail: "#" and six digits fill the seven bytes exactly.
        _ = std.fmt.bufPrint(text, "#{x:0>6}", .{color}) catch unreachable;
    }
    return hex;
}

test hexColors {
    const hex = hexColors(.{ 0x000000, 0x0f380f, 0xe6e6fa, 0xffffff });
    try std.testing.expectEqualStrings("#000000", &hex[0]);
    try std.testing.expectEqualStrings("#0f380f", &hex[1]);
    try std.testing.expectEqualStrings("#e6e6fa", &hex[2]);
    try std.testing.expectEqualStrings("#ffffff", &hex[3]);
}
