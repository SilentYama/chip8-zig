//! The terminal UI: runs the machine at 60 frames per second and draws its
//! screen in the terminal through libvaxis. It plays a program from a file,
//! or shows the attract screen, then offers the cartridges (`Picker.zig`)
//! and plays the one picked, coming back to them when the game ends. A game
//! can be paused and run one instruction at a time (`Runner.zig`), with the
//! debugger's panels around the screen (`debugger.zig`). It works on the
//! alternate screen, so the shell comes back as it was on exit.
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
const debugger = @import("debugger.zig");
const FlagStore = @import("FlagStore.zig");
const FrameText = @import("FrameText.zig");
const Keypad = @import("Keypad.zig");
const Picker = @import("Picker.zig");
const Runner = @import("Runner.zig");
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

/// What surrounds the screen: the status lines alone, or the debugger's
/// panels too, which need a larger terminal.
const View = enum { plain, debugger };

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

    /// The cells the screen takes inside its one-cell border.
    fn boxWidth(size: Size) u16 {
        return size.columns() + 2;
    }

    fn boxHeight(size: Size) u16 {
        return size.rows() + 2;
    }

    /// The cells the whole layout of `view` needs: the screen's box, the
    /// debugger's panels right of it and under it, then the status lines.
    fn layoutWidth(size: Size, view: View) u16 {
        const panels: u16 = switch (view) {
            .plain => 0,
            .debugger => 1 + debugger.side_width,
        };
        return size.boxWidth() + panels;
    }

    fn layoutHeight(size: Size, view: View) u16 {
        const panels: u16 = switch (view) {
            .plain => 0,
            .debugger => debugger.bottom_height,
        };
        return size.boxHeight() + status_rows + panels;
    }

    /// Whether the whole layout of `view` fits in `win`.
    fn fits(size: Size, view: View, win: vaxis.Window) bool {
        return win.width >= size.layoutWidth(view) and win.height >= size.layoutHeight(view);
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
/// `hold_taps` starts the games holding a quick key tap until they check the
/// key (`Machine.hold_taps`), which T turns on and off during a game.
pub fn run(io: Io, gpa: Allocator, arena: Allocator, environ_map: *std.process.Environ.Map, session: Session, hold_taps: bool) !void {
    // Reported here, once the terminal is back to normal.
    if (try play(io, gpa, arena, environ_map, session, hold_taps)) |failed| {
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
fn play(io: Io, gpa: Allocator, arena: Allocator, environ_map: *std.process.Environ.Map, session: Session, hold_taps: bool) !?FailedSave {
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
        .hold_taps = hold_taps,
    };
    switch (session) {
        .file => |program| try ui.start(program),
        .cartridges => ui.startAttract(Size.large.fits(.plain, vx.window())),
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
    /// Whether the games hold a quick key tap until they check the key, for
    /// the rest of the session: from `--hold-taps`, then switched with T.
    hold_taps: bool,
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
    /// Runs `machine`: its speed, whether it is paused, and why it stopped,
    /// a reason the status line gives.
    runner: Runner = .{},
    /// Whether the debugger's panels show around a game's screen.
    debugging: bool = false,
    /// The text `draw` formats for the current frame.
    text: FrameText = .{},

    /// Starts `program` on a fresh machine, with the flags it saved last time.
    fn start(self: *Ui, program: Program) !void {
        self.noteFailedSave();
        // The core has no randomness of its own: seed its generator from the OS.
        var seed: u64 = undefined;
        self.io.random(std.mem.asBytes(&seed));
        self.machine = .init(seed, program.quirks);
        try self.machine.loadRom(program.rom);
        self.machine.setHoldTaps(self.hold_taps);
        // The store's path stays in the arena once the game ends: a few
        // dozen bytes for each game started.
        self.flag_store = try .init(self.arena, self.environ_map, program.rom);
        self.flag_store.load(self.io, &self.machine.flags);

        self.program = program;
        self.runner = .{ .speed = program.speed };
        self.colors = palette;
        if (program.colors) |colors| {
            for (&self.colors, colors) |*color, hex| color.* = .rgbFromUint(hex);
        }
        self.buzzer = .{};
        self.keypad.releaseAll();
        // Each game starts as it plays; Tab brings the panels back.
        self.debugging = false;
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
        self.runner = .{ .speed = attract.speed };
        self.colors = palette;
        self.showing = .attract;
    }

    /// Keeps the attract screen in the version `win`, the terminal's window,
    /// has room for, starting it over in the other one when a resize takes
    /// the terminal past 130x36 either way.
    fn fitAttract(self: *Ui, win: vaxis.Window) void {
        if (self.showing != .attract) return;
        const hires = Size.large.fits(.plain, win);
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
                } else if (key.matches(vaxis.Key.tab, .{})) {
                    self.debugging = !self.debugging;
                } else if (isLetter(key, 'p')) {
                    self.runner.togglePause();
                } else if (isLetter(key, 't')) {
                    self.hold_taps = !self.hold_taps;
                    self.machine.setHoldTaps(self.hold_taps);
                } else if (isLetter(key, 'n')) {
                    // Pauses a running game first. With the keys held now,
                    // so a step can read one, as EX9E and FX0A do.
                    const frames = self.runner.frames;
                    self.keypad.apply(&self.machine);
                    self.runner.step(&self.machine);
                    self.keypadFramesSince(frames);
                } else {
                    // The speed moves by about a tenth of its value, so it covers the
                    // whole range in a few dozen presses and still moves by 1 when low.
                    const speed = &self.runner.speed;
                    const step = @max(1, speed.* / 10);
                    if (key.matchesAny(&.{ '+', '=' }, .{})) speed.* = @min(speed.* + step, max_speed);
                    if (key.matches('-', .{})) speed.* = @max(speed.* -| step, min_speed);
                }
            },
        }
        return true;
    }

    /// Runs one frame of the program shown, the attract screen's or a game:
    /// its instructions with the keys held at the frame's start, then one
    /// tick of the timers, then a save of the flags if it changed them. A
    /// paused game runs nothing here, only the single steps of `handlePress`.
    /// Returns whether to ring the bell.
    fn runFrame(self: *Ui) bool {
        if (self.showing == .picker) return false;

        const frames = self.runner.frames;
        self.keypad.apply(&self.machine);
        self.runner.runFrame(&self.machine);
        self.keypadFramesSince(frames);
        // Also after a stop or a step: a game may save its high score and
        // then end.
        if (self.machine.flags_saved) {
            self.machine.flags_saved = false;
            self.flag_store.save(self.io, &self.machine.flags);
        }
        return self.buzzer.update(self.machine.isBeeping());
    }

    /// Counts the keypad's hold times down by the frames the machine has run
    /// since the count stood at `frames`. Only those count: a key tapped
    /// while the game is paused stays held until the game goes on, or until
    /// single steps run the frames, so the program still sees it.
    fn keypadFramesSince(self: *Ui, frames: u64) void {
        for (0..@intCast(self.runner.frames - frames)) |_| self.keypad.endFrame();
    }

    /// Draws the picker or the program's screen inside the console's frame,
    /// with the debugger's panels around it if they show and the status
    /// lines under it all, centred in `win`, the window of the whole
    /// terminal: `large` if there is room, otherwise `small`.
    fn draw(self: *Ui, win: vaxis.Window) void {
        win.clear();
        self.text.reset();

        const view: View = if (self.showing == .program and self.debugging) .debugger else .plain;
        const size: Size = if (Size.large.fits(view, win))
            .large
        else if (Size.small.fits(view, win))
            .small
        else {
            const needed = .{ Size.small.layoutWidth(view), Size.small.layoutHeight(view) };
            const text = switch (view) {
                .plain => self.text.print("Enlarge the terminal to at least {d}x{d} cells.", needed),
                .debugger => self.text.print("Enlarge the terminal to at least {d}x{d} cells for the debugger, or press Tab to close it.", needed),
            };
            _ = win.printSegment(.{ .text = text }, .{ .wrap = .word });
            return;
        };

        const layout_width = size.layoutWidth(view);
        const layout_height = size.layoutHeight(view);
        const left = (win.width - layout_width) / 2;
        const top = (win.height - layout_height) / 2;
        // With a border, `child` draws it and returns the area inside it.
        const inside = win.child(.{
            .x_off = left,
            .y_off = top,
            .width = size.boxWidth(),
            .height = size.boxHeight(),
            .border = .{ .where = .all },
        });
        const status = win.child(.{
            .x_off = left,
            .y_off = top + layout_height - status_rows,
            .width = layout_width,
            .height = status_rows,
        });
        if (self.showing == .picker) {
            self.picker.draw(inside, self.monochrome);
            _ = status.printSegment(.{ .text = "Arrows choose   Tab next platform   Enter plays   Esc quits" }, .{ .wrap = .none });
            _ = status.printSegment(.{ .text = "Games from the CHIP-8 Archive, free to share under CC0." }, .{ .row_offset = 1, .wrap = .none });
            return;
        }

        drawScreen(inside, &self.machine.display, size, self.colors, self.monochrome);
        if (size == .small and !self.machine.display.fitsLores()) {
            // A hires picture at half size: say so on the frame's bottom edge.
            const note = self.text.print(" Half size: enlarge the terminal to {d}x{d} for every pixel ", .{
                Size.large.layoutWidth(view),
                Size.large.layoutHeight(view),
            });
            _ = win.printSegment(.{ .text = note }, .{
                .row_offset = top + size.boxHeight() - 1,
                .col_offset = left + (size.boxWidth() -| @as(u16, @intCast(note.len))) / 2,
                .wrap = .none,
            });
        }
        if (view == .debugger) {
            const area = win.child(.{ .x_off = left, .y_off = top, .width = layout_width, .height = layout_height - status_rows });
            debugger.draw(area, size.boxWidth(), size.boxHeight(), &self.machine, &self.runner, &self.text, self.monochrome);
        }
        self.drawStatus(status, view);
    }

    /// The status lines under the attract screen or a game: what plays, at
    /// what speed or why it stopped, and the keys that control it.
    fn drawStatus(self: *Ui, status: vaxis.Window, view: View) void {
        if (self.showing == .attract) {
            _ = status.printSegment(.{ .text = "Any key shows the cartridges   Esc quits" }, .{ .wrap = .none });
            return;
        }
        const leave = if (self.has_picker) "Esc back" else "Esc to quit";
        if (self.runner.stopped) |err| {
            // The reason can be longer than a line, so it may take both.
            const text = self.text.print("{s} stopped at 0x{X:0>3}: opcode {X:0>4} {s}. {s}.", .{
                self.program.name,
                self.machine.pc,
                self.machine.fetch().raw(),
                shared.stopReason(err),
                leave,
            });
            _ = status.printSegment(.{ .text = text }, .{ .wrap = .word });
        } else if (view == .debugger) {
            // The code panel shows the instruction at pc: the lines say
            // whether it runs, and the keys.
            const state = if (self.runner.paused) "Paused" else "Running";
            const taps = if (self.hold_taps) "Taps held until read (T)" else "Taps as pressed (T)";
            const text = self.text.print("{s}   Speed {d} (- +)   {s}   {s}", .{ self.program.name, self.runner.speed, state, taps });
            _ = status.printSegment(.{ .text = text }, .{ .wrap = .none });
            const controls = if (self.runner.paused)
                self.text.print("P resumes   N runs one instruction   Tab closes the debugger   {s}", .{leave})
            else
                self.text.print("P pauses   N runs one instruction   Tab closes the debugger   {s}", .{leave});
            _ = status.printSegment(.{ .text = controls }, .{ .row_offset = 1, .wrap = .none });
        } else if (self.runner.paused) {
            // The instruction the next step runs, as code and as its word.
            var code: [chip8.disassembler.max_len]u8 = undefined;
            const instruction = self.machine.fetch();
            const text = self.text.print("{s}   Paused at 0x{X:0>3}: {X:0>4}  {s}", .{
                self.program.name,
                self.machine.pc,
                instruction.raw(),
                chip8.disassembler.text(&code, instruction, self.machine.wordAt(self.machine.pc +% 2), self.machine.quirks),
            });
            _ = status.printSegment(.{ .text = text }, .{ .wrap = .none });
            const controls = self.text.print("P resumes   N runs one instruction   Tab debugger   {s}", .{leave});
            _ = status.printSegment(.{ .text = controls }, .{ .row_offset = 1, .wrap = .none });
        } else if (self.program.keys) |keys| {
            // A cartridge says how it plays under the speed, as the page does.
            const text = self.text.print("{s}   Speed {d} (- +)   P pauses   {s}", .{ self.program.name, self.runner.speed, leave });
            _ = status.printSegment(.{ .text = text }, .{ .wrap = .none });
            _ = status.printSegment(.{ .text = keys }, .{ .row_offset = 1, .wrap = .none });
        } else {
            // A file, the one program of its session.
            const text = self.text.print("{s}   Speed {d} (- +)", .{ self.program.name, self.runner.speed });
            _ = status.printSegment(.{ .text = text }, .{ .wrap = .none });
            _ = status.printSegment(.{ .text = "P pauses   Esc to quit" }, .{ .row_offset = 1, .wrap = .none });
        }
    }
};

/// The keypad key that `key` stands for, or null if it is not one. The key's
/// position on a US layout comes first, where the terminal reports it, so
/// the grid stays in place on other layouts; Shift and Caps Lock change the
/// character typed but not the key.
fn keypadKey(key: vaxis.Key) ?u4 {
    return Keypad.keyAt(key.base_layout_codepoint orelse key.codepoint);
}

/// Whether `key` is the key of the lowercase ASCII `letter`, pressed alone or
/// with Shift. As for the keypad, its position on a US layout counts, and
/// Shift or Caps Lock change nothing.
fn isLetter(key: vaxis.Key, letter: u8) bool {
    if (key.mods.ctrl or key.mods.alt or key.mods.super) return false;
    const codepoint = key.base_layout_codepoint orelse key.codepoint;
    return codepoint < 128 and std.ascii.toLower(@intCast(codepoint)) == letter;
}

test isLetter {
    try std.testing.expect(isLetter(.{ .codepoint = 'p' }, 'p'));
    try std.testing.expect(isLetter(.{ .codepoint = 'P', .mods = .{ .shift = true } }, 'p'));
    try std.testing.expect(!isLetter(.{ .codepoint = 'p', .mods = .{ .ctrl = true } }, 'p'));
    try std.testing.expect(!isLetter(.{ .codepoint = 'n' }, 'p'));
    try std.testing.expect(!isLetter(.{ .codepoint = vaxis.Key.enter }, 'p'));
}

test "a key tapped while the game is paused is held when it goes on" {
    var ui: Ui = .{
        // Unused by `runFrame` while the program saves no flags.
        .io = undefined,
        .arena = undefined,
        .environ_map = undefined,
        .keypad = .{ .releases_reported = true },
        .has_picker = false,
        .monochrome = false,
        .hold_taps = false,
        .showing = .program,
        .machine = .init(0, .octo),
    };
    // 200: JP 0x200.
    try ui.machine.loadRom(&.{ 0x12, 0x00 });
    ui.runner.togglePause();
    ui.keypad.press(0x5);
    ui.keypad.release(0x5);
    // Half a second of the UI, paused.
    for (0..30) |_| _ = ui.runFrame();
    try std.testing.expect(ui.machine.keys[0x5]);
    // Going on, the program sees the key for the frames a tap is held.
    ui.runner.togglePause();
    for (0..Keypad.min_hold_frames) |_| {
        _ = ui.runFrame();
        try std.testing.expect(ui.machine.keys[0x5]);
    }
    _ = ui.runFrame();
    try std.testing.expect(!ui.machine.keys[0x5]);
}

test "with hold_taps a quick tap reaches a program that checks the keys late" {
    for ([_]bool{ false, true }) |hold_taps| {
        var ui: Ui = .{
            // Unused by `runFrame` while the program saves no flags.
            .io = undefined,
            .arena = undefined,
            .environ_map = undefined,
            .keypad = .{ .releases_reported = true },
            .has_picker = false,
            .monochrome = false,
            .hold_taps = hold_taps,
            .showing = .program,
            .machine = .init(0, .octo),
        };
        // Waits 20 frames on the delay timer, then checks key 5 once and
        // draws the 5 of the font only if it is held:
        // 200: V0 = 5; 202: V1 = 20; 204: DT = V1; 206: V1 = DT;
        // 208: skip if V1 == 0; 20A: jump 206; 20C: skip if key V0;
        // 20E: jump 20E; 210: I = glyph of V0; 212: draw it; 214: jump 214.
        try ui.machine.loadRom(&.{ 0x60, 0x05, 0x61, 0x14, 0xF1, 0x15, 0xF1, 0x07, 0x31, 0x00, 0x12, 0x06, 0xE0, 0x9E, 0x12, 0x0E, 0xF0, 0x29, 0xD2, 0x25, 0x12, 0x14 });
        ui.machine.setHoldTaps(hold_taps);
        ui.keypad.press(0x5);
        ui.keypad.release(0x5);
        for (0..40) |_| _ = ui.runFrame();
        const drawn = std.mem.findScalar(bool, &ui.machine.display.planes[0], true) != null;
        try std.testing.expectEqual(hold_taps, drawn);
    }
}

test "T switches the holding of quick taps, in the game and for the next" {
    var ui: Ui = .{
        // Unused by `handlePress` for T.
        .io = undefined,
        .arena = undefined,
        .environ_map = undefined,
        .keypad = .{ .releases_reported = true },
        .has_picker = false,
        .monochrome = false,
        .hold_taps = false,
        .showing = .program,
        .machine = .init(0, .octo),
    };
    try std.testing.expect(try ui.handlePress(.{ .codepoint = 't' }));
    try std.testing.expect(ui.hold_taps);
    try std.testing.expect(ui.machine.hold_taps);
    _ = try ui.handlePress(.{ .codepoint = 'T', .mods = .{ .shift = true } });
    try std.testing.expect(!ui.machine.hold_taps);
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
