//! The terminal UI: runs the machine at 60 frames per second and draws its
//! screen in the terminal through libvaxis. It works on the alternate screen,
//! so the shell comes back as it was on exit.
//!
//! A terminal cell is about twice as tall as it is wide, so each cell shows
//! two pixels stacked: the upper half block "▀", coloured with the top pixel
//! as its foreground and the bottom pixel as its background. The 128x64
//! screen takes 128x32 cells; a terminal too small for that still shows the
//! 64x32 lores picture, in 64x16 cells, when the screen fits it.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const chip8 = @import("chip8");
const vaxis = @import("vaxis");
const Buzzer = @import("Buzzer.zig");
const FlagStore = @import("FlagStore.zig");
const Keypad = @import("Keypad.zig");
const shared = @import("shared.zig");

const Display = chip8.Display;
const Machine = chip8.Machine;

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

/// The screen's colours, by a pixel's `Display.color`: dark for the
/// background and light for the first plane, all CHIP-8 and SUPER-CHIP use,
/// then XO-CHIP's second plane in orange and both planes in amber.
const palette = [4]vaxis.Color{
    .{ .rgb = .{ 0x18, 0x18, 0x18 } },
    .{ .rgb = .{ 0xE8, 0xE8, 0xE8 } },
    .{ .rgb = .{ 0xFF, 0x5A, 0x36 } },
    .{ .rgb = .{ 0xFF, 0xBF, 0x47 } },
};

/// Lines of status text under the screen.
const status_rows = 2;

/// How large the screen is drawn. `large` draws every hires pixel, in 128x32
/// cells; `small` draws the 64x32 lores picture, in 64x16 cells, for a
/// terminal too small for `large`. A lores program in a large terminal is
/// drawn `large`, its pixels doubled, so the size says nothing of the mode.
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

    /// Hires pixels per side of a pixel drawn: in `small` a pixel is a lores
    /// one, which covers a 2x2 block and is read from its top left pixel.
    fn scale(size: Size) usize {
        return switch (size) {
            .large => 1,
            .small => 2,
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

/// Runs `machine`, already loaded with a ROM, until the user quits.
/// `rom_name` is shown in the status line; `flag_store` saves the flags
/// whenever the program changes them.
pub fn run(io: Io, gpa: Allocator, environ_map: *std.process.Environ.Map, machine: *Machine, rom_name: []const u8, flag_store: *FlagStore) !void {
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
        .machine = machine,
        .rom_name = rom_name,
        .keypad = .{ .releases_reported = vx.caps.kitty_keyboard },
    };
    const clock: Io.Clock = .awake;
    var next_frame = clock.now(io);
    while (true) {
        while (try loop.tryEvent()) |event| switch (event) {
            .key_press => |key| if (!ui.handlePress(key)) return,
            .key_release => |key| if (keypadKey(key)) |keypad_key| ui.keypad.release(keypad_key),
            .focus_out => ui.keypad.releaseAll(),
            .winsize => |size| try vx.resize(gpa, writer, size),
        };
        ui.runFrame();
        if (machine.flags_saved) {
            machine.flags_saved = false;
            flag_store.save(io, &machine.flags);
        }
        ui.draw(vx.window());
        try vx.render(writer);
        if (ui.buzzer.update(machine.isBeeping())) {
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
    machine: *Machine,
    rom_name: []const u8,
    keypad: Keypad,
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

    /// Acts on a key press. Returns false when the key asks to quit.
    fn handlePress(self: *Ui, key: vaxis.Key) bool {
        // Checked first, since C is also a keypad key.
        if (key.matches(vaxis.Key.escape, .{}) or key.matches('c', .{ .ctrl = true })) return false;

        if (keypadKey(key)) |keypad_key| {
            self.keypad.press(keypad_key);
            return true;
        }

        // The speed moves by about a tenth of its value, so it covers the
        // whole range in a few dozen presses and still moves by 1 when low.
        const step = @max(1, self.speed / 10);
        if (key.matchesAny(&.{ '+', '=' }, .{})) self.speed = @min(self.speed + step, max_speed);
        if (key.matches('-', .{})) self.speed = @max(self.speed -| step, min_speed);
        return true;
    }

    /// Runs one frame of instructions with the keys held at its start, then
    /// ticks the timers once.
    fn runFrame(self: *Ui) void {
        defer self.keypad.endFrame();
        if (self.stopped != null) return;

        self.keypad.apply(self.machine);
        for (0..self.speed) |_| {
            self.machine.step() catch |err| {
                self.stopped = err;
                return;
            };
        }
        self.machine.tickTimers();
    }

    /// Draws the screen and the status lines, centred in `win`, the window
    /// of the whole terminal: `large` if there is room, otherwise `small` if
    /// the screen fits lores.
    fn draw(self: *Ui, win: vaxis.Window) void {
        win.clear();

        const fits_lores = self.machine.display.fitsLores();
        const size: Size = if (Size.large.fits(win))
            .large
        else if (fits_lores and Size.small.fits(win))
            .small
        else {
            // Ask for the room the smallest picture that shows everything needs.
            const needed: Size = if (fits_lores) .small else .large;
            const text = self.format("Enlarge the terminal to at least {d}x{d} cells.", .{ needed.layoutWidth(), needed.layoutHeight() });
            _ = win.printSegment(.{ .text = text }, .{ .wrap = .word });
            return;
        };

        const layout_width = size.layoutWidth();
        const left = (win.width - layout_width) / 2;
        const top = (win.height - size.layoutHeight()) / 2;
        // With a border, `child` draws it and returns the area inside it.
        const screen = win.child(.{
            .x_off = left,
            .y_off = top,
            .width = layout_width,
            .height = size.rows() + 2,
            .border = .{ .where = .all },
        });
        drawScreen(screen, &self.machine.display, size);

        const status = win.child(.{
            .x_off = left,
            .y_off = top + size.rows() + 2,
            .width = layout_width,
            .height = status_rows,
        });
        if (self.stopped) |err| {
            // The reason can be longer than a line, so it may take both.
            const text = self.format("{s} stopped at 0x{X:0>3}: opcode {X:0>4} {s}. Esc to quit.", .{
                self.rom_name,
                self.machine.pc,
                self.machine.fetch().raw(),
                shared.stopReason(err),
            });
            _ = status.printSegment(.{ .text = text }, .{ .wrap = .word });
        } else {
            const text = self.format("{s}   {d} instructions per frame", .{ self.rom_name, self.speed });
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

/// Draws the CHIP-8 screen into `win` at `size`, two pixels per cell.
fn drawScreen(win: vaxis.Window, display: *const Display, size: Size) void {
    const scale = size.scale();
    for (0..size.rows()) |row| {
        for (0..size.columns()) |column| {
            win.writeCell(@intCast(column), @intCast(row), .{
                .char = .{ .grapheme = "▀", .width = 1 },
                .style = .{
                    .fg = palette[display.color(column * scale, 2 * row * scale)],
                    .bg = palette[display.color(column * scale, (2 * row + 1) * scale)],
                },
            });
        }
    }
}
