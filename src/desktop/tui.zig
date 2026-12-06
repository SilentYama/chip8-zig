//! The terminal UI: runs the machine at 60 frames per second and draws its
//! screen in the terminal through libvaxis. It works on the alternate screen,
//! so the shell comes back as it was on exit.
//!
//! A terminal cell is about twice as tall as it is wide, so each cell shows
//! two pixels stacked: the upper half block "▀", coloured with the top pixel
//! as its foreground and the bottom pixel as its background. The 64x32 CHIP-8
//! screen fits in 64x16 cells.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const chip8 = @import("chip8");
const vaxis = @import("vaxis");
const shared = @import("shared.zig");

const Machine = chip8.Machine;

/// The events the UI reacts to; libvaxis delivers only the kinds named here.
const Event = union(enum) {
    key_press: vaxis.Key,
    winsize: vaxis.Winsize,
};

/// One frame per tick of the CHIP-8 timers: a frame runs a batch of
/// instructions, ticks the timers once and redraws the screen.
const frame_duration: Io.Duration = .fromNanoseconds(std.time.ns_per_s / 60);

/// How far behind schedule the frame loop may fall before it stops catching
/// up and restarts its schedule from the current time.
const max_lag: Io.Duration = .fromMilliseconds(250);

/// The range of the speed setting, in instructions per frame.
const min_speed = 1;
const max_speed = 1000;

const lit_color: vaxis.Color = .{ .rgb = .{ 0xE8, 0xE8, 0xE8 } };
const unlit_color: vaxis.Color = .{ .rgb = .{ 0x18, 0x18, 0x18 } };

/// Terminal rows taken by the CHIP-8 screen, at two pixels per cell.
const screen_rows = Machine.display_height / 2;
/// Lines of status text under the screen.
const status_rows = 2;
/// The cells the whole layout needs: the screen inside a one-cell border,
/// then the status lines.
const layout_width = Machine.display_width + 2;
const layout_height = screen_rows + 2 + status_rows;

/// Runs `machine`, already loaded with a ROM, until the user quits.
/// `rom_name` is shown in the status line.
pub fn run(io: Io, gpa: Allocator, environ_map: *std.process.Environ.Map, machine: *Machine, rom_name: []const u8) !void {
    var tty_buffer: [4096]u8 = undefined;
    var tty = try vaxis.Tty.init(io, &tty_buffer);
    defer tty.deinit();
    const writer = tty.writer();

    // Deinit puts the terminal back as it was: main screen, cursor shown,
    // normal input mode.
    var vx = try vaxis.init(io, gpa, environ_map, .{});
    defer vx.deinit(gpa, writer);

    // The loop reads the terminal on a thread of its own and queues the
    // events, so the frame loop below can drain them without blocking.
    var loop: vaxis.Loop(Event) = .init(io, &tty, &vx);
    try loop.start();
    defer loop.stop();

    try vx.enterAltScreen(writer);
    try vx.queryTerminal(writer, .fromSeconds(1));
    // Size the screen now: on Windows no resize event arrives at startup.
    try vx.resize(gpa, writer, try tty.getWinsize());

    var ui: Ui = .{ .machine = machine, .rom_name = rom_name };
    const clock: Io.Clock = .awake;
    var next_frame = clock.now(io);
    while (true) {
        while (try loop.tryEvent()) |event| switch (event) {
            .key_press => |key| if (!ui.handleKey(key)) return,
            .winsize => |size| try vx.resize(gpa, writer, size),
        };
        ui.runFrame();
        ui.draw(vx.window());
        try vx.render(writer);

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
    fn handleKey(self: *Ui, key: vaxis.Key) bool {
        if (key.matches(vaxis.Key.escape, .{}) or key.matches('c', .{ .ctrl = true })) return false;

        // The speed moves by about a tenth of its value, so it covers the
        // whole range in a few dozen presses and still moves by 1 when low.
        const step = @max(1, self.speed / 10);
        if (key.matchesAny(&.{ '+', '=' }, .{})) self.speed = @min(self.speed + step, max_speed);
        if (key.matches('-', .{})) self.speed = @max(self.speed -| step, min_speed);
        return true;
    }

    /// Runs one frame of instructions, then ticks the timers once.
    fn runFrame(self: *Ui) void {
        if (self.stopped != null) return;
        for (0..self.speed) |_| {
            self.machine.step() catch |err| {
                self.stopped = err;
                return;
            };
        }
        self.machine.tickTimers();
    }

    /// Draws the screen and the status lines, centred in `win`, the window
    /// of the whole terminal.
    fn draw(self: *Ui, win: vaxis.Window) void {
        win.clear();

        if (win.width < layout_width or win.height < layout_height) {
            const text = self.format("Enlarge the terminal to at least {d}x{d} cells.", .{ layout_width, layout_height });
            _ = win.printSegment(.{ .text = text }, .{ .wrap = .word });
            return;
        }

        const left = (win.width - layout_width) / 2;
        const top = (win.height - layout_height) / 2;
        // With a border, `child` draws it and returns the area inside it.
        const screen = win.child(.{
            .x_off = left,
            .y_off = top,
            .width = layout_width,
            .height = screen_rows + 2,
            .border = .{ .where = .all },
        });
        drawScreen(screen, self.machine);

        const status = win.child(.{
            .x_off = left,
            .y_off = top + screen_rows + 2,
            .width = layout_width,
            .height = status_rows,
        });
        const text = if (self.stopped) |err|
            self.format("{s} stopped at 0x{X:0>3}: opcode {X:0>4} {s}.   Esc to quit", .{
                self.rom_name,
                self.machine.pc,
                self.machine.fetch().raw(),
                shared.stopReason(err),
            })
        else
            self.format("{s}   {d} instructions per frame (- and + to change)   Esc to quit", .{ self.rom_name, self.speed });
        _ = status.printSegment(.{ .text = text }, .{ .wrap = .word });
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

/// Draws the CHIP-8 screen into `win`, two pixels per cell.
fn drawScreen(win: vaxis.Window, machine: *const Machine) void {
    for (0..screen_rows) |row| {
        for (0..Machine.display_width) |column| {
            win.writeCell(@intCast(column), @intCast(row), .{
                .char = .{ .grapheme = "▀", .width = 1 },
                .style = .{
                    .fg = pixelColor(machine.pixel(column, 2 * row)),
                    .bg = pixelColor(machine.pixel(column, 2 * row + 1)),
                },
            });
        }
    }
}

fn pixelColor(lit: bool) vaxis.Color {
    return if (lit) lit_color else unlit_color;
}
