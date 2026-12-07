//! Keeps a ROM's SUPER-CHIP flags (FX75, FX85) in a file between runs, as
//! the HP 48 kept them in its memory: games use them for high scores. The
//! file sits in the user's data folder and is named after a hash of the ROM,
//! so a game finds its flags again whatever its file is called.

const FlagStore = @This();

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const chip8 = @import("chip8");

const Sha256 = std.crypto.hash.sha2.Sha256;

/// The flag registers, as the machine holds them.
pub const Flags = [chip8.Machine.flag_count]u8;

/// The name of this program's folder inside the user's data folder.
const app_folder = "chip8-zig";

/// The file that holds this ROM's flags, or null when the system names no
/// data folder: the flags then last only as long as the program.
path: ?[]const u8,
/// The first error a save ran into, for the program to report when it ends;
/// later saves are still tried.
save_error: ?anyerror = null,

/// The store for `rom`. `arena` holds the path for as long as the store is
/// used; `environ_map` gives the variables that locate the data folder.
pub fn init(arena: Allocator, environ_map: *const std.process.Environ.Map, rom: []const u8) Allocator.Error!FlagStore {
    const folder = try dataFolder(arena, builtin.os.tag, environ_map) orelse return .{ .path = null };
    var digest: [Sha256.digest_length]u8 = undefined;
    Sha256.hash(rom, &digest, .{});
    const name = try std.fmt.allocPrint(arena, "{s}.flags", .{&std.fmt.bytesToHex(digest, .lower)});
    return .{ .path = try std.fs.path.join(arena, &.{ folder, "flags", name }) };
}

/// Fills `flags` from the file, if there is one. A missing or unreadable file
/// leaves them as they are: zero, for a game that has saved nothing yet.
pub fn load(self: *const FlagStore, io: Io, flags: *Flags) void {
    const path = self.path orelse return;
    var buffer: Flags = undefined;
    const data = Io.Dir.cwd().readFile(io, path, &buffer) catch return;
    @memcpy(flags[0..data.len], data);
}

/// Writes `flags` to the file, creating its folder the first time. An error
/// goes to `save_error` instead of stopping the game.
pub fn save(self: *FlagStore, io: Io, flags: *const Flags) void {
    const path = self.path orelse return;
    write(io, path, flags) catch |err| {
        if (self.save_error == null) self.save_error = err;
    };
}

fn write(io: Io, path: []const u8, flags: *const Flags) !void {
    const cwd = Io.Dir.cwd();
    if (std.fs.path.dirname(path)) |folder| try cwd.createDirPath(io, folder);
    try cwd.writeFile(io, .{ .sub_path = path, .data = flags });
}

/// The folder for this program's data on `os`: `%APPDATA%\chip8-zig` on
/// Windows, `~/Library/Application Support/chip8-zig` on macOS, and
/// `$XDG_DATA_HOME/chip8-zig` elsewhere, which falls back to
/// `~/.local/share/chip8-zig` as the XDG specification says. Null when the
/// variables it starts from are unset.
fn dataFolder(arena: Allocator, os: std.Target.Os.Tag, environ_map: *const std.process.Environ.Map) Allocator.Error!?[]const u8 {
    switch (os) {
        .windows => {
            const app_data = variable(environ_map, "APPDATA") orelse return null;
            return try std.fs.path.join(arena, &.{ app_data, app_folder });
        },
        .macos => {
            const home = variable(environ_map, "HOME") orelse return null;
            return try std.fs.path.join(arena, &.{ home, "Library", "Application Support", app_folder });
        },
        else => {
            if (variable(environ_map, "XDG_DATA_HOME")) |data_home| {
                return try std.fs.path.join(arena, &.{ data_home, app_folder });
            }
            const home = variable(environ_map, "HOME") orelse return null;
            return try std.fs.path.join(arena, &.{ home, ".local", "share", app_folder });
        },
    }
}

/// The value of the environment variable `name`, or null when it is unset or
/// empty, which the XDG specification treats alike.
fn variable(environ_map: *const std.process.Environ.Map, name: []const u8) ?[]const u8 {
    const value = environ_map.get(name) orelse return null;
    return if (value.len == 0) null else value;
}

const testing = std.testing;

test "dataFolder follows each system's convention" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const join = std.fs.path.join;

    var environ_map: std.process.Environ.Map = .init(arena);
    try environ_map.put("APPDATA", "appdata");
    try environ_map.put("HOME", "home");
    try testing.expectEqualStrings(try join(arena, &.{ "appdata", app_folder }), (try dataFolder(arena, .windows, &environ_map)).?);
    try testing.expectEqualStrings(try join(arena, &.{ "home", "Library", "Application Support", app_folder }), (try dataFolder(arena, .macos, &environ_map)).?);
    try testing.expectEqualStrings(try join(arena, &.{ "home", ".local", "share", app_folder }), (try dataFolder(arena, .linux, &environ_map)).?);

    // XDG_DATA_HOME wins over HOME, unless it is empty.
    try environ_map.put("XDG_DATA_HOME", "data");
    try testing.expectEqualStrings(try join(arena, &.{ "data", app_folder }), (try dataFolder(arena, .linux, &environ_map)).?);
    try environ_map.put("XDG_DATA_HOME", "");
    try testing.expectEqualStrings(try join(arena, &.{ "home", ".local", "share", app_folder }), (try dataFolder(arena, .linux, &environ_map)).?);

    var empty: std.process.Environ.Map = .init(arena);
    try testing.expectEqual(null, try dataFolder(arena, .linux, &empty));
}

test "save writes the flags that load reads back, creating the folder" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    // `tmpDir` makes its folder under .zig-cache/tmp in the working directory.
    var store: FlagStore = .{
        .path = try std.fs.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path, "flags", "rom.flags" }),
    };
    var loaded: Flags = @splat(0);
    store.load(io, &loaded);
    try testing.expectEqualSlices(u8, &@as(Flags, @splat(0)), &loaded);

    var saved: Flags = undefined;
    for (&saved, 0..) |*flag, index| flag.* = @intCast(index * 3);
    store.save(io, &saved);
    try testing.expectEqual(null, store.save_error);
    store.load(io, &loaded);
    try testing.expectEqualSlices(u8, &saved, &loaded);
}
