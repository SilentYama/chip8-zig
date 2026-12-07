//! The terminal UI: runs the machine at 60 frames per second and draws its
//! screen in the terminal through libvaxis. It plays a program from a file,
//! or shows the attract screen, then offers the cartridges (`Picker.zig`)
//! and plays the one picked, coming back to them when the game ends. It
//! works on the alternate screen, so the shell comes back as it was on exit.
//!
//! A terminal cell is about twice as tall as it is wide, so each cell shows
//! two pixels stacked: the upper half block "▀", coloured with the top pixel
//! as its foreground and the bottom pixel as its background. The 128x64
//! screen takes 128x32 cells; a terminal too small for that shows it at half
//! size, in 64x16 cells, which loses nothing of a lores picture.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const chip8 = @import("chip8");
const cartridges = @import("cartridges");
const vaxis = @import("vaxis");
const Buzzer = @import("Buzzer.zig");
const FlagStore = @import("FlagStore.zig");
const Keypad = @import("Keypad.zig");
const Picker = @import("Picker.zig");
const shared = @import("shared.zig");

const Display = chip8.Display;
const Machine = chip8.Machine;
const attract = cartridges.attract;

/// The events the UI reacts to; libvaxis delivers only the kinds named here.
const Event = union(enum) {
    key_press: vaxis.Key,
    key_release: vaxis.Key,
    focus_out,
    winsize: vaxis.Winsize,
};

/// One frame per tick of the CHIP-8 timers: a frame runs a batch of
/// instructions, ticks the timers once and redraws the screen.
const frame_duration: Io.Duration = .fromNanoseconds(std.time.ns_per_s / 60);

/// How far behind schedule the frame loop may fall before it stops catching
/// up and restarts its schedule from the current time.
const max_lag: Io.Duration = .fromMilliseconds(250);

/// Turn the terminal's focus reports on and off (mode 1004): while they are
/// on, it sends ESC [ I when its window gains the keyboard and ESC [ O when
/// it loses it, which libvaxis delivers as `focus_in` and `focus_out`.
const focus_reports_on = "\x1b[?1004h";
const focus_reports_off = "\x1b[?1004l";

/// Whether the UI asks for focus reports itself. The Windows console sends
/// focus events without being asked; other terminals only once asked, and
/// libvaxis asks only together with mouse reports, which this UI leaves off.
const asks_focus_reports = builtin.os.tag != .windows;

/// The range of the speed setting, in instructions per frame.
const min_speed = 1;
const max_speed = 1000;

/// The screen's colours, by a pixel's `Display.color`, for a program that
/// brings none of its own: dark for the background and light for the first
/// plane, all CHIP-8 and SUPER-CHIP use, then XO-CHIP's second plane in
/// orange and both planes in amber.
const palette = [4]vaxis.Color{
    .{ .rgb = .{ 0x18, 0x18, 0x18 } },
    .{ .rgb = .{ 0xE8, 0xE8, 0xE8 } },
    .{ .rgb = .{ 0xFF, 0x5A, 0x36 } },
    .{ .rgb = .{ 0xFF, 0xBF, 0x47 } },
};

/// Lines of status text under the screen.
const status_rows = 2;

/// How large the screen is drawn. `large` draws every hires pixel, in 128x32
/// cells; `small` draws 64x32 pixels, in 64x16 cells, for a terminal too
/// small for `large`: the lores picture as it is, and a hires one at half
/// size, each 2x2 block of its pixels as one (`blockColor`). A lores program
/// in a large terminal is drawn `large`, its pixels doubled, so the size
/// says nothing of the mode.
const Size = enum {
    large,
    small,

    /// Terminal columns the screen takes, one pixel each.
    fn columns(size: Size) u16 {
        return switch (size) {
            .large => Display.hires_width,
            .small => Display.lores_width,
        };
    }

    /// Terminal rows the screen takes, two pixels each.
    fn rows(size: Size) u16 {
        return switch (size) {
            .large => Display.hires_height / 2,
            .small => Display.lores_height / 2,
        };
    }

    /// The colour of the pixel drawn at column `x`, row `y`: in `large` the
    /// hires pixel there, in `small` the 2x2 block of them it stands for.
    fn colorAt(size: Size, display: *const Display, x: usize, y: usize) u2 {
        return switch (size) {
            .large => display.color(x, y),
            .small => blockColor(display, 2 * x, 2 * y),
        };
    }

    /// The cells the whole layout needs: the screen inside a one-cell
    /// border, then the status lines.
    fn layoutWidth(size: Size) u16 {
        return size.columns() + 2;
    }

    fn layoutHeight(size: Size) u16 {
        return size.rows() + 2 + status_rows;
    }

    /// Whether the whole layout fits in `win`.
    fn fits(size: Size, win: vaxis.Window) bool {
        return win.width >= size.layoutWidth() and win.height >= size.layoutHeight();
    }
};

/// What the UI plays.
pub const Session = union(enum) {
    /// A program from a file, until the user quits.
    file: Program,
    /// The cartridges: the attract screen until a key is pressed, then the
    /// picker, the game picked, and the picker again when the user leaves
    /// the game.
    cartridges,
};

/// A program and how to run it.
pub const Program = struct {
    rom: []const u8,
    /// What the status line calls it: the file's name or the cartridge's title.
    name: []const u8,
    quirks: chip8.Quirks,
    /// Instructions per frame to start at.
    speed: u16 = shared.default_speed,
    /// The keys a cartridge reads, as a sentence for the status line.
    keys: ?[]const u8 = null,
    /// A cartridge's own colours as 0xRRGGBB, in place of `palette`.
    colors: ?[4]u24 = null,
};

/// Plays `session` until the user quits. Each program finds the flags it
/// saved last time and saves them whenever it changes them, in a file whose
/// path is kept in `arena`; `environ_map` locates the user's data folder.
pub fn run(io: Io, gpa: Allocator, arena: Allocator, environ_map: *std.process.Environ.Map, session: Session) !void {
    // Reported here, once the terminal is back to normal.
    if (try play(io, gpa, arena, environ_map, session)) |failed| {
        std.debug.print("could not save the flags to {s}: {t}\n", .{ failed.path, failed.err });
    }
}

/// A save of the flags that failed.
const FailedSave = struct {
    path: []const u8,
    err: anyerror,
};

/// The UI proper: sets the terminal up, runs the frames, and puts the
/// terminal back as it was on return. Returns the first save of the flags
/// that failed, if one did.
fn play(io: Io, gpa: Allocator, arena: Allocator, environ_map: *std.process.Environ.Map, session: Session) !?FailedSave {
    var tty_buffer: [4096]u8 = undefined;
    var tty = try vaxis.Tty.init(io, &tty_buffer);
    defer tty.deinit();
    const writer = tty.writer();

    // Deinit puts the terminal back as it was: main screen, cursor shown,
    // normal input mode. On a terminal that speaks the kitty keyboard
    // protocol, `report_events` asks it for key releases and repeats.
    var vx = try vaxis.init(io, gpa, environ_map, .{
        .kitty_keyboard_flags = .{ .report_events = true },
    });
    defer vx.deinit(gpa, writer);

    // The loop reads the terminal on a thread of its own and queues the
    // events, so the frame loop below can drain them without blocking.
    var loop: vaxis.Loop(Event) = .init(io, &tty, &vx);
    try loop.start();
    defer loop.stop();

    try vx.enterAltScreen(writer);
    // Focus reports let the keypad let go of its keys when another window
    // takes the keyboard: the releases of keys held then never come here.
    if (asks_focus_reports) {
        try writer.writeAll(focus_reports_on);
        try writer.flush();
    }
    // Runs before `vx.deinit`, so the shell gets no reports after exit.
    defer if (asks_focus_reports) {
        writer.writeAll(focus_reports_off) catch {};
        writer.flush() catch {};
    };
    try vx.queryTerminal(writer, .fromSeconds(1));
    // Size the screen now: on Windows no resize event arrives at startup.
    try vx.resize(gpa, writer, try tty.getWinsize());

    // A terminal with the kitty keyboard protocol, which `queryTerminal` has
    // just detected and enabled, reports releases for sure. Any other one may
    // or may not, and the keypad finds out from the first release it gets.
    var ui: Ui = .{
        .io = io,
        .arena = arena,
        .environ_map = environ_map,
        .keypad = .{ .releases_reported = vx.caps.kitty_keyboard },
        .has_picker = session == .cartridges,
        // libvaxis drops every colour when NO_COLOR is set, so the UI then
        // draws with characters what it otherwise draws with colours.
        .monochrome = vx.caps.no_color,
    };
    switch (session) {
        .file => |program| try ui.start(program),
        .cartridges => ui.startAttract(Size.large.fits(vx.window())),
    }
    const clock: Io.Clock = .awake;
    var next_frame = clock.now(io);
    while (true) {
        while (try loop.tryEvent()) |event| switch (event) {
            .key_press => |key| if (!try ui.handlePress(key)) return ui.failedSave(),
            .key_release => |key| if (keypadKey(key)) |keypad_key| ui.keypad.release(keypad_key),
            .focus_out => ui.keypad.releaseAll(),
            .winsize => |size| try vx.resize(gpa, writer, size),
        };
        ui.fitAttract(vx.window());
        const ring = ui.runFrame();
        ui.draw(vx.window());
        try vx.render(writer);
        if (ring) {
            // BEL: the terminal plays its bell sound, or flashes if it is
            // set to a visual bell.
            try writer.writeByte(0x07);
            try writer.flush();
        }

        // Each frame is due one frame duration after the previous one was
        // due, not after it ended, so a slow frame or a sleep that overshoots
        // is made up by the next ones and the rate stays at 60 on average.
        next_frame = next_frame.addDuration(frame_duration);
        const now = clock.now(io);
        if (now.compare(.gt, next_frame.addDuration(max_lag))) next_frame = now;
        const deadline: Io.Timeout = .{ .deadline = next_frame.withClock(clock) };
        try deadline.sleep(io);
    }
}

/// What the UI keeps between frames.
const Ui = struct {
    io: Io,
    arena: Allocator,
    environ_map: *const std.process.Environ.Map,
    keypad: Keypad,
    /// Whether the session offers the cartridges, which Esc goes back to
    /// from a game; without them Esc quits.
    has_picker: bool,
    /// Whether the terminal shows no colours: the screen's pixels and the
    /// cartridges' tiles are then drawn with characters alone.
    monochrome: bool,
    /// What the frames show.
    showing: enum { attract, picker, program } = .picker,
    /// Which version of the attract screen runs while it shows: hires, or
    /// lores for a terminal too small for the hires one.
    attract_hires: bool = false,
    picker: Picker = .{},
    /// The program shown, or the last one, set by `start` with its machine.
    program: Program = undefined,
    machine: Machine = undefined,
    /// The screen's colours: `palette`, or the program's own.
    colors: [4]vaxis.Color = palette,
    /// Where the program's flags are kept between runs.
    flag_store: FlagStore = .{ .path = null },
    /// The first save of the flags that failed, kept for the report on exit.
    failed_save: ?FailedSave = null,
    buzzer: Buzzer = .{},
    /// Instructions run per frame.
    speed: u16 = shared.default_speed,
    /// Why the machine stopped, or null while it runs. A stopped machine
    /// stays on screen as it was, with the reason in the status line.
    stopped: ?Machine.StepError = null,
    /// The status text of the current frame. libvaxis keeps slices of the
    /// text it is given until the frame is rendered, so the text lives here
    /// rather than on the stack of `draw`.
    status_buffer: [256]u8 = undefined,

    /// Starts `program` on a fresh machine, with the flags it saved last time.
    fn start(self: *Ui, program: Program) !void {
        self.noteFailedSave();
        // The core has no randomness of its own: seed its generator from the OS.
        var seed: u64 = undefined;
        self.io.random(std.mem.asBytes(&seed));
        self.machine = .init(seed, program.quirks);
        try self.machine.loadRom(program.rom);
        // The store's path stays in the arena once the game ends: a few
        // dozen bytes for each game started.
        self.flag_store = try .init(self.arena, self.environ_map, program.rom);
        self.flag_store.load(self.io, &self.machine.flags);

        self.program = program;
        self.speed = program.speed;
        self.colors = palette;
        if (program.colors) |colors| {
            for (&self.colors, colors) |*color, hex| color.* = .rgbFromUint(hex);
        }
        self.stopped = null;
        self.buzzer = .{};
        self.keypad.releaseAll();
        self.showing = .program;
    }

    /// Runs the attract screen, the console's own program, until a key is
    /// pressed: its `hires` version, or its lores one for a terminal with
    /// room only for half the hires screen.
    fn startAttract(self: *Ui, hires: bool) void {
        self.machine = .init(0, attract.quirks);
        // Cannot fail: either version is a little over a kilobyte.
        self.machine.loadRom(if (hires) attract.hires.rom else attract.lores.rom) catch unreachable;
        self.attract_hires = hires;
        self.speed = attract.speed;
        self.colors = palette;
        self.stopped = null;
        self.showing = .attract;
    }

    /// Keeps the attract screen in the version `win`, the terminal's window,
    /// has room for, starting it over in the other one when a resize takes
    /// the terminal past 130x36 either way.
    fn fitAttract(self: *Ui, win: vaxis.Window) void {
        if (self.showing != .attract) return;
        const hires = Size.large.fits(win);
        if (hires != self.attract_hires) self.startAttract(hires);
    }

    /// Starts the cartridge chosen in the picker.
    fn startChosen(self: *Ui) !void {
        const index = self.picker.chosen();
        const cartridge = cartridges.all[index];
        try self.start(.{
            .rom = cartridges.roms[index],
            .name = cartridge.title,
            .quirks = cartridge.quirks(),
            .speed = cartridge.speed,
            .keys = cartridge.keys,
            .colors = cartridge.colors,
        });
    }

    /// Keeps the current store's failed save, unless an earlier one is kept.
    fn noteFailedSave(self: *Ui) void {
        if (self.failed_save != null) return;
        if (self.flag_store.save_error) |err| self.failed_save = .{ .path = self.flag_store.path.?, .err = err };
    }

    /// The first save of the flags that failed in the whole session.
    fn failedSave(self: *Ui) ?FailedSave {
        self.noteFailedSave();
        return self.failed_save;
    }

    /// Acts on a key press. Returns false when the key asks to quit.
    fn handlePress(self: *Ui, key: vaxis.Key) !bool {
        // Checked first, since C is also a keypad key.
        if (key.matches('c', .{ .ctrl = true })) return false;

        switch (self.showing) {
            .attract => {
                if (key.matches(vaxis.Key.escape, .{})) return false;
                // Any key but F1 to F35: the answer to the cursor position
                // query libvaxis makes at startup, ESC [ 1 ; 1 R, reads as F3
                // when it comes after libvaxis has stopped waiting for it, as
                // in Windows Terminal, and would skip the attract screen
                // before anyone saw it.
                if (key.codepoint >= vaxis.Key.f1 and key.codepoint <= vaxis.Key.f35) return true;
                self.showing = .picker;
            },
            .picker => {
                if (key.matches(vaxis.Key.escape, .{})) return false;
                if (key.matchesAny(&.{ vaxis.Key.enter, vaxis.Key.space }, .{})) {
                    try self.startChosen();
                } else if (pickerMove(key)) |direction| {
                    self.picker.move(direction);
                }
            },
            .program => {
                if (key.matches(vaxis.Key.escape, .{})) {
                    if (!self.has_picker) return false;
                    self.keypad.releaseAll();
                    self.showing = .picker;
                } else if (keypadKey(key)) |keypad_key| {
                    self.keypad.press(keypad_key);
                } else {
                    // The speed moves by about a tenth of its value, so it covers the
                    // whole range in a few dozen presses and still moves by 1 when low.
                    const step = @max(1, self.speed / 10);
                    if (key.matchesAny(&.{ '+', '=' }, .{})) self.speed = @min(self.speed + step, max_speed);
                    if (key.matches('-', .{})) self.speed = @max(self.speed -| step, min_speed);
                }
            },
        }
        return true;
    }

    /// Runs one frame of the program shown, the attract screen's or a game:
    /// its instructions with the keys held at the frame's start, then one
    /// tick of the timers, then a save of the flags if it changed them.
    /// Returns whether to ring the bell.
    fn runFrame(self: *Ui) bool {
        defer self.keypad.endFrame();
        if (self.showing == .picker) return false;

        if (self.stopped == null) {
            self.keypad.apply(&self.machine);
            for (0..self.speed) |_| {
                self.machine.step() catch |err| {
                    self.stopped = err;
                    break;
                };
            } else self.machine.tickTimers();
        }
        // Also after a stop: a game may save its high score and then end.
        if (self.machine.flags_saved) {
            self.machine.flags_saved = false;
            self.flag_store.save(self.io, &self.machine.flags);
        }
        return self.buzzer.update(self.machine.isBeeping());
    }

    /// Draws the picker or the program's screen inside the console's frame,
    /// with the status lines under it, centred in `win`, the window of the
    /// whole terminal: `large` if there is room, otherwise `small`.
    fn draw(self: *Ui, win: vaxis.Window) void {
        win.clear();

        const size: Size = if (Size.large.fits(win))
            .large
        else if (Size.small.fits(win))
            .small
        else {
            const text = self.format("Enlarge the terminal to at least {d}x{d} cells.", .{ Size.small.layoutWidth(), Size.small.layoutHeight() });
            _ = win.printSegment(.{ .text = text }, .{ .wrap = .word });
            return;
        };
        const picking = self.showing == .picker;

        const layout_width = size.layoutWidth();
        const left = (win.width - layout_width) / 2;
        const top = (win.height - size.layoutHeight()) / 2;
        // With a border, `child` draws it and returns the area inside it.
        const inside = win.child(.{
            .x_off = left,
            .y_off = top,
            .width = layout_width,
            .height = size.rows() + 2,
            .border = .{ .where = .all },
        });
        const status = win.child(.{
            .x_off = left,
            .y_off = top + size.rows() + 2,
            .width = layout_width,
            .height = status_rows,
        });
        if (picking) {
            self.picker.draw(inside, self.monochrome);
            _ = status.printSegment(.{ .text = "Arrows choose   Tab next platform   Enter plays   Esc quits" }, .{ .wrap = .none });
            _ = status.printSegment(.{ .text = "Games from the CHIP-8 Archive, free to share under CC0." }, .{ .row_offset = 1, .wrap = .none });
            return;
        }

        drawScreen(inside, &self.machine.display, size, self.colors, self.monochrome);
        if (size == .small and !self.machine.display.fitsLores()) {
            // A hires picture at half size: say so on the frame's bottom edge.
            const note = " Half size: enlarge the terminal to 130x36 for every pixel ";
            _ = win.printSegment(.{ .text = note }, .{
                .row_offset = top + size.rows() + 1,
                .col_offset = left + (layout_width - @as(u16, note.len)) / 2,
                .wrap = .none,
            });
        }
        if (self.showing == .attract) {
            _ = status.printSegment(.{ .text = "Any key shows the cartridges   Esc quits" }, .{ .wrap = .none });
            return;
        }
        const leave = if (self.has_picker) "Esc back" else "Esc to quit";
        if (self.stopped) |err| {
            // The reason can be longer than a line, so it may take both.
            const text = self.format("{s} stopped at 0x{X:0>3}: opcode {X:0>4} {s}. {s}.", .{
                self.program.name,
                self.machine.pc,
                self.machine.fetch().raw(),
                shared.stopReason(err),
                leave,
            });
            _ = status.printSegment(.{ .text = text }, .{ .wrap = .word });
        } else if (self.program.keys) |keys| {
            // A cartridge says how it plays under the speed, as the page does.
            const text = self.format("{s}   {d} instructions per frame (- +)   {s}", .{ self.program.name, self.speed, leave });
            _ = status.printSegment(.{ .text = text }, .{ .wrap = .none });
            _ = status.printSegment(.{ .text = keys }, .{ .row_offset = 1, .wrap = .none });
        } else {
            // A file, the one program of its session.
            const text = self.format("{s}   {d} instructions per frame", .{ self.program.name, self.speed });
            _ = status.printSegment(.{ .text = text }, .{ .wrap = .none });
            _ = status.printSegment(.{ .text = "- and + change the speed   Esc to quit" }, .{ .row_offset = 1, .wrap = .none });
        }
    }

    /// Formats status text into `status_buffer`, cut short if it does not fit.
    fn format(self: *Ui, comptime fmt: []const u8, args: anytype) []const u8 {
        var writer: Io.Writer = .fixed(&self.status_buffer);
        // A full buffer only cuts the text short, which the two status
        // lines would do anyway.
        writer.print(fmt, args) catch {};
        return writer.buffered();
    }
};

/// The keypad key that `key` stands for, or null if it is not one. The key's
/// position on a US layout comes first, where the terminal reports it, so
/// the grid stays in place on other layouts; Shift and Caps Lock change the
/// character typed but not the key.
fn keypadKey(key: vaxis.Key) ?u4 {
    return Keypad.keyAt(key.base_layout_codepoint orelse key.codepoint);
}

/// Where `key` moves the picker's choice, or null if it moves nothing: the
/// arrows, and Tab and Shift+Tab to the next and previous platform.
fn pickerMove(key: vaxis.Key) ?Picker.Move {
    if (key.matches(vaxis.Key.tab, .{ .shift = true })) return .previous_shelf;
    if (key.matches(vaxis.Key.tab, .{})) return .next_shelf;
    if (key.matches(vaxis.Key.left, .{})) return .left;
    if (key.matches(vaxis.Key.right, .{})) return .right;
    if (key.matches(vaxis.Key.up, .{})) return .up;
    if (key.matches(vaxis.Key.down, .{})) return .down;
    return null;
}

/// Draws the machine's screen into `win` at `size`, two pixels per cell, in
/// `colors`, indexed by `Display.color`. A `monochrome` terminal shows the
/// lit pixels, whatever their colour, as blocks in its own text colour.
fn drawScreen(win: vaxis.Window, display: *const Display, size: Size, colors: [4]vaxis.Color, monochrome: bool) void {
    for (0..size.rows()) |row| {
        for (0..size.columns()) |column| {
            const top = size.colorAt(display, column, 2 * row);
            const bottom = size.colorAt(display, column, 2 * row + 1);
            win.writeCell(@intCast(column), @intCast(row), if (monochrome) .{
                .char = .{ .grapheme = block(top != 0, bottom != 0), .width = 1 },
            } else .{
                .char = .{ .grapheme = "▀", .width = 1 },
                .style = .{ .fg = colors[top], .bg = colors[bottom] },
            });
        }
    }
}

/// The colour that stands for the 2x2 block of hires pixels whose top left
/// pixel is at column `x`, row `y`: the most frequent colour among its lit
/// pixels, the later one on a tie, or the background when none is lit. A
/// lores picture's blocks are of one colour each and show as they are; a
/// hires one loses detail but no line, however thin.
fn blockColor(display: *const Display, x: usize, y: usize) u2 {
    var counts: [4]u8 = @splat(0);
    for (0..2) |dy| {
        for (0..2) |dx| counts[display.color(x + dx, y + dy)] += 1;
    }
    var result: u2 = 0;
    var most: u8 = 0;
    for (1..4) |color| {
        if (counts[color] != 0 and counts[color] >= most) {
            result = @intCast(color);
            most = counts[color];
        }
    }
    return result;
}

test blockColor {
    var display: Display = .{};
    // Lights the hires pixel at `x`, `y` in `color`.
    const paint = struct {
        fn paint(screen: *Display, x: usize, y: usize, color: u2) void {
            const index = y * Display.hires_width + x;
            screen.planes[0][index] = color & 1 != 0;
            screen.planes[1][index] = color & 2 != 0;
        }
    }.paint;
    try std.testing.expectEqual(@as(u2, 0), blockColor(&display, 0, 0));
    // One lit pixel of four keeps the block lit.
    paint(&display, 1, 1, 1);
    try std.testing.expectEqual(@as(u2, 1), blockColor(&display, 0, 0));
    // The most frequent of the lit colours wins, the later one on a tie.
    paint(&display, 0, 0, 2);
    try std.testing.expectEqual(@as(u2, 2), blockColor(&display, 0, 0));
    paint(&display, 1, 0, 1);
    try std.testing.expectEqual(@as(u2, 1), blockColor(&display, 0, 0));
    // A block of one colour, as lores draws them, keeps it.
    for (0..2) |dy| {
        for (0..2) |dx| paint(&display, 2 + dx, dy, 3);
    }
    try std.testing.expectEqual(@as(u2, 3), blockColor(&display, 2, 0));
}

/// The character for a cell whose upper pixel is lit if `top` and lower
/// pixel if `bottom`, drawn in the terminal's own colours.
fn block(top: bool, bottom: bool) []const u8 {
    if (top) return if (bottom) "█" else "▀";
    return if (bottom) "▄" else " ";
}

test block {
    try std.testing.expectEqualStrings(" ", block(false, false));
    try std.testing.expectEqualStrings("▀", block(true, false));
    try std.testing.expectEqualStrings("▄", block(false, true));
    try std.testing.expectEqualStrings("█", block(true, true));
}
