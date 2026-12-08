//! How the terminal UI runs the machine: a frame at a time while it plays,
//! `speed` instructions and then one tick of the timers, and one instruction
//! at a time, which pauses the frames, to follow what the program does.
//!
//! Single steps count toward the frame: the timers tick once `speed`
//! instructions have run since the last tick, whether frames or steps ran
//! them, so a program stepped through keeps the timing it has at full speed,
//! and a frame run after a few steps only finishes the frame they began.
//!
//! An instruction that waits, a DXYN for the next frame with the
//! `display_wait` quirk, an FX0A for a key or a jump to itself, runs again
//! and again at full speed until the frame ends, and changes nothing else.
//! A single step that lands on such a wait goes straight to the end of the
//! frame and runs the instruction once more in the next, so a draw that
//! waits takes one step rather than a frame's worth.
//!
//! For the debugger it also keeps the addresses of the last instructions
//! run, and the registers as they were before the last frame or step.

const chip8 = @import("chip8");
const shared = @import("shared.zig");

const Machine = chip8.Machine;

const Runner = @This();

/// How many addresses the trail of instructions run keeps: more than the
/// debugger's tallest code panel shows.
pub const trail_len = 16;

/// The registers that the debugger marks when an instruction changes them.
pub const Registers = struct {
    v: [16]u8 = @splat(0),
    i: u16 = 0,
};

/// Instructions per frame.
speed: u16 = shared.default_speed,
/// Instructions run since the timers last ticked: zero between frames, more
/// after single steps.
done: u16 = 0,
/// The frames the machine has run, by frames or single steps: the ticks of
/// its timers. The keypad's hold times count these, not the frames of the UI.
frames: u64 = 0,
/// Whether the frames are held, for single steps.
paused: bool = false,
/// Why the machine stopped, or null while it can run. A stopped machine
/// runs neither frames nor steps, and stays on screen as it was.
stopped: ?Machine.StepError = null,
/// The registers as they were before the last frame or step ran.
previous: Registers = .{},
/// The addresses of the last instructions run, a ring whose newest entry
/// sits just before `trail_end`. An address run several times in a row, as
/// by a loop that jumps to itself or an FX0A waiting for a key, is kept once.
trail: [trail_len]u12 = undefined,
/// Where the next address goes in `trail`.
trail_end: u8 = 0,
/// How many entries of `trail` hold an address, up to `trail_len`.
trail_count: u8 = 0,

/// Runs the rest of the current frame on `machine`, unless paused or
/// stopped: the instructions left of `speed`, then one tick of the timers.
/// A failing instruction stops the machine before the tick.
pub fn runFrame(self: *Runner, machine: *Machine) void {
    if (self.paused or self.stopped != null) return;
    self.previous = .{ .v = machine.v, .i = machine.i };
    while (self.done < self.speed) {
        if (!self.runOne(machine)) return;
    }
    self.endFrame(machine);
}

/// Runs one instruction on `machine`, pausing the frames first if they run,
/// and ticks the timers if it was the last of its frame. One that waits
/// ends the frame and runs again in the next. Does nothing once the machine
/// has stopped.
pub fn step(self: *Runner, machine: *Machine) void {
    if (self.stopped != null) return;
    self.paused = true;
    self.previous = .{ .v = machine.v, .i = machine.i };
    const address = machine.pc;
    if (!self.runOne(machine)) return;
    if (machine.pc == address and waitsInPlace(.decode(machine.wordAt(address)))) {
        // The rest of the frame would run it again to no effect.
        self.endFrame(machine);
        if (!self.runOne(machine)) return;
    }
    if (self.done >= self.speed) self.endFrame(machine);
}

/// Whether `instruction`, when it leaves `pc` on itself, waits: runs again
/// with no effect until a new frame or a key comes. Not so a call to itself
/// or a return to itself, which move the stack each time.
fn waitsInPlace(instruction: chip8.Instruction) bool {
    return switch (instruction.group) {
        0x1, 0xB, 0xD => true,
        0xF => instruction.nn() == 0x0A,
        else => false,
    };
}

/// Pauses the frames, or resumes them. A stopped machine has nothing to
/// resume, and stays as it is.
pub fn togglePause(self: *Runner) void {
    if (self.stopped == null) self.paused = !self.paused;
}

/// The address of an instruction run lately: the last one for `back` 0, the
/// one before it for 1, and so on; null past what the trail holds.
pub fn recent(self: *const Runner, back: usize) ?u12 {
    if (back >= self.trail_count) return null;
    return self.trail[(self.trail_end + trail_len - 1 - back) % trail_len];
}

/// Runs one instruction and counts it. Returns false, with the machine
/// stopped, if it failed.
fn runOne(self: *Runner, machine: *Machine) bool {
    // PERF: this runs for every instruction, up to 60,000 a second at the top speed; the trail costs a compare and a store.
    const address = machine.pc;
    machine.step() catch |err| {
        self.stopped = err;
        return false;
    };
    self.done += 1;
    if (self.recent(0) != address) {
        self.trail[self.trail_end] = address;
        self.trail_end = (self.trail_end + 1) % trail_len;
        if (self.trail_count < trail_len) self.trail_count += 1;
    }
    return true;
}

/// Ends the frame: one tick of the timers, and the count starts again.
fn endFrame(self: *Runner, machine: *Machine) void {
    machine.tickTimers();
    self.done = 0;
    self.frames += 1;
}

const std = @import("std");
const testing = std.testing;

/// A machine running `7001 1200`, a loop that adds 1 to V0 and jumps back,
/// with 10 in the delay timer to show the ticks.
fn loopMachine() Machine {
    var machine: Machine = .init(0, .octo);
    machine.loadRom(&.{ 0x70, 0x01, 0x12, 0x00 }) catch unreachable;
    machine.delay_timer = 10;
    return machine;
}

test "a frame runs speed instructions, then ticks the timers" {
    var machine = loopMachine();
    var runner: Runner = .{ .speed = 4 };
    runner.runFrame(&machine);
    try testing.expectEqual(@as(u8, 2), machine.v[0]);
    try testing.expectEqual(@as(u8, 9), machine.delay_timer);
}

test "single steps tick the timers once speed of them have run" {
    var machine = loopMachine();
    var runner: Runner = .{ .speed = 4, .paused = true };
    for (0..3) |_| runner.step(&machine);
    try testing.expectEqual(@as(u8, 10), machine.delay_timer);
    runner.step(&machine);
    try testing.expectEqual(@as(u8, 9), machine.delay_timer);
    try testing.expectEqual(@as(u16, 0), runner.done);
}

test "a frame after single steps finishes the frame they began" {
    var machine = loopMachine();
    var runner: Runner = .{ .speed = 4, .paused = true };
    // ADD, JP, ADD: then the frame lacks only the JP.
    for (0..3) |_| runner.step(&machine);
    runner.togglePause();
    runner.runFrame(&machine);
    try testing.expectEqual(@as(u8, 2), machine.v[0]);
    try testing.expectEqual(@as(u12, 0x200), machine.pc);
    try testing.expectEqual(@as(u8, 9), machine.delay_timer);
}

test "a lower speed ends a frame that has already run past it" {
    var machine = loopMachine();
    var runner: Runner = .{ .speed = 4, .paused = true };
    for (0..3) |_| runner.step(&machine);
    runner.speed = 2;
    runner.step(&machine);
    try testing.expectEqual(@as(u8, 9), machine.delay_timer);
}

test "a step on a draw that waits for the frame ends it and draws" {
    // The COSMAC VIP's display wait: one sprite per frame in lores.
    var machine: Machine = .init(0, .cosmac_vip);
    // 200: DRW V0, V1, 1; 202: DRW V0, V1, 1; 204: JP 0x204.
    try machine.loadRom(&.{ 0xD0, 0x11, 0xD0, 0x11, 0x12, 0x04 });
    machine.delay_timer = 10;
    var runner: Runner = .{ .speed = 15, .paused = true };
    runner.step(&machine);
    try testing.expectEqual(@as(u12, 0x202), machine.pc);
    runner.step(&machine);
    try testing.expectEqual(@as(u12, 0x204), machine.pc);
    try testing.expectEqual(@as(u8, 9), machine.delay_timer);
    try testing.expectEqual(@as(u16, 1), runner.done);
}

test "a step on FX0A with no key lets one frame pass" {
    var machine: Machine = .init(0, .octo);
    try machine.loadRom(&.{ 0xF0, 0x0A });
    machine.delay_timer = 10;
    var runner: Runner = .{ .speed = 15, .paused = true };
    runner.step(&machine);
    runner.step(&machine);
    try testing.expectEqual(@as(u12, 0x200), machine.pc);
    try testing.expectEqual(@as(u8, 8), machine.delay_timer);
}

test "a call to itself is no wait, and fills the stack a step at a time" {
    var machine: Machine = .init(0, .octo);
    try machine.loadRom(&.{ 0x22, 0x00 });
    machine.delay_timer = 10;
    var runner: Runner = .{ .speed = 15, .paused = true };
    runner.step(&machine);
    try testing.expectEqual(@as(u8, 1), machine.sp);
    try testing.expectEqual(@as(u8, 10), machine.delay_timer);
}

test "frames wait while paused" {
    var machine = loopMachine();
    var runner: Runner = .{ .speed = 4, .paused = true };
    runner.runFrame(&machine);
    try testing.expectEqual(@as(u12, 0x200), machine.pc);
    try testing.expectEqual(@as(u8, 10), machine.delay_timer);
    try testing.expectEqual(@as(u64, 0), runner.frames);
}

test "frames counts the frames run, by frames and by steps" {
    var machine = loopMachine();
    var runner: Runner = .{ .speed = 2 };
    runner.runFrame(&machine);
    try testing.expectEqual(@as(u64, 1), runner.frames);
    runner.step(&machine);
    try testing.expectEqual(@as(u64, 1), runner.frames);
    runner.step(&machine);
    try testing.expectEqual(@as(u64, 2), runner.frames);
}

test "a step while the frames run pauses them, then runs one instruction" {
    var machine = loopMachine();
    var runner: Runner = .{ .speed = 4 };
    runner.step(&machine);
    try testing.expect(runner.paused);
    try testing.expectEqual(@as(u12, 0x202), machine.pc);
    runner.runFrame(&machine);
    try testing.expectEqual(@as(u12, 0x202), machine.pc);
}

test "the trail holds the instructions run, newest first, each repeat once" {
    var machine: Machine = .init(0, .octo);
    // 200: ADD V0, 1; 202: JP 0x204; 204: JP 0x204, a loop on itself.
    try machine.loadRom(&.{ 0x70, 0x01, 0x12, 0x04, 0x12, 0x04 });
    var runner: Runner = .{ .speed = 10 };
    runner.runFrame(&machine);
    try testing.expectEqual(@as(?u12, 0x204), runner.recent(0));
    try testing.expectEqual(@as(?u12, 0x202), runner.recent(1));
    try testing.expectEqual(@as(?u12, 0x200), runner.recent(2));
    try testing.expectEqual(@as(?u12, null), runner.recent(3));
}

test "the trail keeps the newest addresses once full" {
    var machine = loopMachine();
    var runner: Runner = .{ .speed = 1, .paused = true };
    for (0..trail_len + 1) |_| runner.step(&machine);
    // The loop alternates 200 and 202, ending on the ADD at 200.
    try testing.expectEqual(@as(?u12, 0x200), runner.recent(0));
    try testing.expectEqual(@as(?u12, 0x202), runner.recent(trail_len - 1));
    try testing.expectEqual(@as(?u12, null), runner.recent(trail_len));
}

test "previous holds the registers from before the last step" {
    var machine = loopMachine();
    var runner: Runner = .{ .speed = 4, .paused = true };
    runner.step(&machine);
    try testing.expectEqual(@as(u8, 0), runner.previous.v[0]);
    try testing.expectEqual(@as(u8, 1), machine.v[0]);
}

test "a failing instruction stops the machine, which then stays stopped" {
    var machine: Machine = .init(0, .octo);
    try machine.loadRom(&.{ 0x51, 0x21 });
    machine.delay_timer = 10;
    var runner: Runner = .{ .speed = 4 };
    runner.runFrame(&machine);
    try testing.expectEqual(@as(?Machine.StepError, error.InvalidOpcode), runner.stopped);
    // The frame did not end, so the timers did not tick.
    try testing.expectEqual(@as(u8, 10), machine.delay_timer);
    runner.togglePause();
    runner.step(&machine);
    try testing.expect(!runner.paused);
}
