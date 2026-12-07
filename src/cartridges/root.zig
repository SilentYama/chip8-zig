//! The cartridges both frontends offer: CC0 games from the CHIP-8 Archive,
//! whose ROM files sit in this folder (README.md names source and authors),
//! and what each needs to run as its authors meant: its platform, speed,
//! quirks and, on XO-CHIP, colours. The terminal UI compiles the ROMs in; the
//! browser page fetches them, and this list as JSON, which `zig build web`
//! writes from it (src/web/cartridges_json.zig).
//!
//! A new cartridge runs a while in the core with its quirks before it joins,
//! as the test at the end does, and stays out if it needs an archive option
//! the frontends cannot follow, such as a rotated screen.
//!
//! Beside them is `attract`, the console's own program, which both
//! frontends run until a cartridge is picked.

const std = @import("std");
const chip8 = @import("chip8");

/// The attract screen: the program the frontends run until a cartridge is
/// picked, in a hires and a lores version, with the quirks and speed to run
/// them at.
pub const attract = @import("attract.zig");

/// The quirk options of a CHIP-8 Archive entry, named after Octo's settings
/// (`logicQuirks` becomes `logic_quirks`), each false unless the entry sets
/// it. Some mean the opposite of the core's setting on the same subject:
/// `clip_quirks` cuts sprites off at the edges, `load_store_quirks` leaves I
/// alone and `shift_quirks` shifts VX in place.
pub const ArchiveOptions = struct {
    /// OR, AND and XOR reset VF.
    logic_quirks: bool = false,
    /// FX55 and FX65 leave I alone.
    load_store_quirks: bool = false,
    /// Drawing waits for the display, as on the COSMAC VIP.
    v_blank_quirks: bool = false,
    /// Sprites are cut off at the edges instead of wrapping.
    clip_quirks: bool = false,
    /// 8XY6 and 8XYE shift VX in place.
    shift_quirks: bool = false,
    /// BNNN jumps with VX.
    jump_quirks: bool = false,
};

/// One cartridge, as its archive entry describes it.
pub const Cartridge = struct {
    /// The ROM file in this folder.
    file: []const u8,
    /// The program's title.
    title: []const u8,
    /// The program's authors.
    authors: []const u8,
    /// The platform the archive files the program under, which puts it on
    /// that platform's shelf.
    platform: chip8.Platform = .chip8,
    /// Instructions per frame: the speed the archive recommends, unless a
    /// comment on the entry says why not.
    speed: u16,
    /// The keyboard keys the game reads, as a sentence for the status line.
    /// They come from scanning the ROM for EX9E and EXA1 or from the game's
    /// Octo source in the archive, since the archive's descriptions seldom
    /// give them. W A S D stand for keypad 5 7 8 9 and E for 6, the layout
    /// these Octo games are made for.
    keys: []const u8,
    /// The archive entry's quirk options.
    archive: ArchiveOptions = .{},
    /// The archive entry's four colours as 0xRRGGBB: the background, the
    /// first plane, the second plane and both. XO-CHIP cartridges have
    /// them; the others draw in the frontend's own colours.
    colors: ?[4]u24 = null,

    /// The core's settings for the cartridge: Octo's defaults, which the
    /// archive's options start from, with the options its entry sets.
    pub fn quirks(self: Cartridge) chip8.Quirks {
        var result: chip8.Quirks = .octo;
        if (self.archive.logic_quirks) result.vf_reset = true;
        if (self.archive.load_store_quirks) result.memory_increments_i = false;
        if (self.archive.v_blank_quirks) result.display_wait = true;
        if (self.archive.clip_quirks) result.wrap_sprites = false;
        if (self.archive.shift_quirks) result.shift_reads_vy = false;
        if (self.archive.jump_quirks) result.jump_with_vx = true;
        return result;
    }
};

/// Every cartridge, shelf by shelf in the order of `chip8.Platform`, each
/// shelf in the order the frontends show it.
pub const all = [_]Cartridge{
    .{
        .file = "br8kout.ch8",
        .title = "Br8kout",
        .authors = "SharpenedSpoon",
        .speed = 7,
        .keys = "A and D move the paddle.",
    },
    .{
        .file = "superpong.ch8",
        .title = "Super Pong",
        .authors = "offstatic",
        .speed = 30,
        .keys = "W A S D move, E is the action key.",
    },
    .{
        .file = "flightrunner.ch8",
        .title = "Flight Runner",
        .authors = "TodPunk",
        .speed = 15,
        .keys = "W A S D steer.",
    },
    .{
        .file = "dinorun.ch8",
        .title = "Dino Run",
        .authors = "Andrezinrc",
        .speed = 15,
        .keys = "W jumps.",
        .archive = .{ .logic_quirks = true, .clip_quirks = true, .v_blank_quirks = true },
    },
    .{
        .file = "spacejam.ch8",
        .title = "Spacejam!",
        .authors = "WilliamDonnelly",
        .speed = 100,
        .keys = "Any key starts, then W A S D fly the ship.",
    },
    .{
        .file = "fuse.ch8",
        .title = "Fuse",
        .authors = "JohnEarnest",
        .speed = 15,
        .keys = "Any key starts, then W A S D move and E lays the next piece of the fuse.",
    },
    .{
        .file = "outlaw.ch8",
        .title = "Outlaw",
        .authors = "JohnEarnest",
        .speed = 15,
        .keys = "W A S D move, E fires.",
    },
    // The archive recommends 1000, at which the bullets are hard to follow.
    .{
        .file = "danm8ku.ch8",
        .title = "Danm8ku",
        .authors = "buffi",
        .speed = 500,
        .keys = "Any key starts, then W A S D dodge the bullets.",
    },

    .{
        .file = "snake.ch8",
        .title = "Snake",
        .authors = "TimoTriisa",
        .platform = .superchip,
        .speed = 15,
        .keys = "W A S D start and steer. There are no walls: the snake comes back on the other side.",
    },
    .{
        .file = "eaty.ch8",
        .title = "Eaty The Alien",
        .authors = "JohnEarnest",
        .platform = .superchip,
        .speed = 200,
        .keys = "W A S D move, E stretches Eaty's neck.",
    },
    .{
        .file = "blackrainbow.ch8",
        .title = "Black Rainbow",
        .authors = "JohnEarnest",
        .platform = .superchip,
        .speed = 20,
        .keys = "W A S D move, X pauses.",
    },
    .{
        .file = "rockto.ch8",
        .title = "Rockto",
        .authors = "SupSuper",
        .platform = .superchip,
        .speed = 15,
        .keys = "W A S D dig, 1 restarts the level.",
    },
    .{
        .file = "octopeg.ch8",
        .title = "Octopeg",
        .authors = "Chromatophore",
        .platform = .superchip,
        .speed = 200,
        .keys = "W A S D aim, E fires, Q frees a ball that is stuck.",
    },

    .{
        .file = "civiliz8n.ch8",
        .title = "Civiliz8n",
        .authors = "tann",
        .platform = .xochip,
        .speed = 100,
        .keys = "1 to 4 pick a game, then 1 2 3 choose a tile and Q W E A S D place it; R plays again.",
        .colors = .{ 0x141421, 0x754d27, 0x738c3a, 0xe2cb8a },
    },
    .{
        .file = "garlicscape.ch8",
        .title = "Into The GarlicScape",
        .authors = "JohnEarnest",
        .platform = .xochip,
        .speed = 1000,
        .keys = "W A S D move, E carries on.",
        .colors = .{ 0x001000, 0xe0ffff, 0x7fffd4, 0x7fffd4 },
    },
    .{
        .file = "superneatboy.ch8",
        .title = "Super NeatBoy",
        .authors = "JohnEarnest",
        .platform = .xochip,
        .speed = 1000,
        .keys = "A and D run, E jumps.",
        .archive = .{ .clip_quirks = true },
        .colors = .{ 0x100010, 0xe6e6fa, 0xff1493, 0xff1493 },
    },
    .{
        .file = "skyward.ch8",
        .title = "Skyward",
        .authors = "tann and JackieKircher",
        .platform = .xochip,
        .speed = 1000,
        .keys = "1 starts, then A and D move, W jumps and jumps again in the air, S throws a spear.",
        .archive = .{ .load_store_quirks = true },
        .colors = .{ 0x121212, 0x4b636f, 0xaf2d3d, 0xaf2d3d },
    },
    .{
        .file = "flutterby.ch8",
        .title = "Flutter By",
        .authors = "TomRintjema",
        .platform = .xochip,
        .speed = 7,
        .keys = "W and S fly up and down.",
        .colors = .{ 0x0f380f, 0x9bbc0f, 0x8bac0f, 0x306230 },
    },
};

/// The ROM of each cartridge of `all`, in the same order, compiled into the
/// program that uses it.
pub const roms: [all.len][]const u8 = blk: {
    var bytes: [all.len][]const u8 = undefined;
    for (all, &bytes) |cartridge, *rom| rom.* = @embedFile(cartridge.file);
    break :blk bytes;
};

const testing = std.testing;

test {
    // Pulls the attract screen's own test into this module's.
    _ = attract;
}

test "the shelves follow the order of the platforms" {
    for (all[0 .. all.len - 1], all[1..]) |cartridge, next| {
        try testing.expect(@backingInt(cartridge.platform) <= @backingInt(next.platform));
    }
}

test "XO-CHIP cartridges, and only they, bring their colours" {
    for (all) |cartridge| try testing.expectEqual(cartridge.platform == .xochip, cartridge.colors != null);
}

test "the archive options change Octo's defaults" {
    const plain: Cartridge = .{ .file = "", .title = "", .authors = "", .speed = 1, .keys = "" };
    try testing.expectEqual(chip8.Quirks.octo, plain.quirks());

    var cartridge = plain;
    cartridge.archive = .{ .logic_quirks = true, .clip_quirks = true, .v_blank_quirks = true };
    var expected: chip8.Quirks = .octo;
    expected.vf_reset = true;
    expected.wrap_sprites = false;
    expected.display_wait = true;
    try testing.expectEqual(expected, cartridge.quirks());

    cartridge.archive = .{ .load_store_quirks = true, .shift_quirks = true, .jump_quirks = true };
    expected = .octo;
    expected.memory_increments_i = false;
    expected.shift_reads_vy = false;
    expected.jump_with_vx = true;
    try testing.expectEqual(expected, cartridge.quirks());
}

test "every cartridge plays on the core with its quirks" {
    // Ten seconds of each game at its speed, with W A S D E 1 Q pressed in
    // turn so the games leave their title screens: no instruction may stop
    // the machine.
    const keys = [_]u4{ 0x5, 0x7, 0x8, 0x9, 0x6, 0x1, 0x4 };
    for (all, roms) |cartridge, rom| {
        var machine: chip8.Machine = .init(0, cartridge.quirks());
        try machine.loadRom(rom);
        for (0..600) |frame| {
            machine.setKey(keys[frame / 20 % keys.len], frame % 20 < 4);
            for (0..cartridge.speed) |_| machine.step() catch |err| {
                std.debug.print("{s} stopped in frame {d}: {t}\n", .{ cartridge.title, frame, err });
                return err;
            };
            machine.tickTimers();
        }
    }
}
