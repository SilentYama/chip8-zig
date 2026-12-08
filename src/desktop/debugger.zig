//! The debugger's panels in the terminal UI, drawn around the screen while a
//! program plays: the registers, the code at `pc`, the memory at I, the
//! stack and the keypad. The UI draws the screen and the status lines; this
//! file draws the rest, from the machine and the `Runner` that runs it.
//!
//!     screen               Registers
//!                          Code
//!     Stack         Keys   Memory at I
//!
//! Each panel is a box with its name on the top edge; the side column is as
//! tall as the screen and the panels under it together.
//!
//! The panels mark what the last frame or single step did: the registers it
//! changed in amber, and above the instruction at `pc`, dim, the ones it ran
//! last. On a terminal without colours the changed registers are underlined
//! instead; the rest is told apart by dim and reverse, which need no colour.

const std = @import("std");
const chip8 = @import("chip8");
const vaxis = @import("vaxis");
const FrameText = @import("FrameText.zig");
const Runner = @import("Runner.zig");

const Instruction = chip8.Instruction;
const Machine = chip8.Machine;
const disassembler = chip8.disassembler;

/// Columns of the panels right of the screen, borders included: room for
/// the widest line, a disassembled instruction with its address and word.
pub const side_width = 34;

/// Rows of the panels under the screen, borders included: the keypad's four
/// rows inside a border.
pub const bottom_height = 6;

/// Rows of the side panels with a fixed height, borders included; the code
/// panel takes the rows left between them.
const registers_height = 7;
const memory_height = 6;

/// Columns of the keypad panel, borders included: four keys a space apart.
const keys_width = 9;

/// Bytes on each line of the memory panel.
const bytes_per_line = 8;

/// Return addresses on each line of the stack panel.
const addresses_per_line = 8;

/// The keypad's keys as they sit on the COSMAC VIP, the grid the keyboard
/// keys follow (see `Keypad.zig`).
const keypad_grid = [4][4]u4{
    .{ 0x1, 0x2, 0x3, 0xC },
    .{ 0x4, 0x5, 0x6, 0xD },
    .{ 0x7, 0x8, 0x9, 0xE },
    .{ 0xA, 0x0, 0xB, 0xF },
};

/// One-character texts for the hexadecimal digits, which outlive any frame.
const hex_digits = "0123456789ABCDEF";

/// The colour of a register the last frame or step changed: the amber of the
/// console's tabs and of XO-CHIP's both planes.
const changed_color: vaxis.Color = .{ .rgb = .{ 0xFF, 0xBF, 0x47 } };

/// Draws the panels into `area`, the part of the layout above the status
/// lines, around the screen's box of `screen_width` by `screen_height` cells
/// at its top left. `text` holds the formatted text until the frame is
/// rendered; `monochrome` says the terminal shows no colours.
pub fn draw(area: vaxis.Window, screen_width: u16, screen_height: u16, machine: *const Machine, runner: *const Runner, text: *FrameText, monochrome: bool) void {
    const side_x = screen_width + 1;
    const code_height = area.height -| (registers_height + memory_height);

    drawRegisters(panel(area, side_x, 0, side_width, registers_height, " Registers "), machine, runner.previous, text, monochrome);
    drawCode(panel(area, side_x, registers_height, side_width, code_height, " Code "), machine, runner, text);
    drawMemory(panel(area, side_x, registers_height + code_height, side_width, memory_height, " Memory at I "), machine, text);

    const stack_width = screen_width -| (keys_width + 1);
    drawStack(panel(area, 0, screen_height, stack_width, bottom_height, " Stack "), machine, text);
    drawKeys(panel(area, stack_width + 1, screen_height, keys_width, bottom_height, " Keys "), machine);
}

/// Draws a box at `x`, `y` in `area` with `title` on its top edge, and
/// returns the area inside it.
fn panel(area: vaxis.Window, x: u16, y: u16, width: u16, height: u16, title: []const u8) vaxis.Window {
    const inside = area.child(.{
        .x_off = x,
        .y_off = y,
        .width = width,
        .height = height,
        .border = .{ .where = .all },
    });
    _ = area.printSegment(.{ .text = title }, .{ .row_offset = y, .col_offset = x + 2, .wrap = .none });
    return inside;
}

/// V0 to VF in four columns, then pc, I and the two timers; the registers
/// the last frame or step changed are marked (`registerStyle`).
///
///     V0 00  V4 1F  V8 00  VC 00
///     ...
///     PC 24A  I 03B0  DT 00  ST 00
fn drawRegisters(win: vaxis.Window, machine: *const Machine, previous: Runner.Registers, text: *FrameText, monochrome: bool) void {
    for (machine.v, previous.v, 0..) |value, before, register| {
        _ = win.printSegment(.{
            .text = text.print("V{X} {X:0>2}", .{ register, value }),
            .style = registerStyle(value != before, monochrome),
        }, .{ .row_offset = @intCast(register % 4), .col_offset = @intCast(register / 4 * 7), .wrap = .none });
    }
    const row = 4;
    _ = win.printSegment(.{ .text = text.print("PC {X:0>3}", .{machine.pc}) }, .{ .row_offset = row, .wrap = .none });
    _ = win.printSegment(.{
        .text = text.print("I {X:0>4}", .{machine.i}),
        .style = registerStyle(machine.i != previous.i, monochrome),
    }, .{ .row_offset = row, .col_offset = 8, .wrap = .none });
    _ = win.printSegment(.{ .text = text.print("DT {X:0>2}", .{machine.delay_timer}) }, .{ .row_offset = row, .col_offset = 16, .wrap = .none });
    _ = win.printSegment(.{ .text = text.print("ST {X:0>2}", .{machine.sound_timer}) }, .{ .row_offset = row, .col_offset = 23, .wrap = .none });
}

/// The style of a register that `changed` or not: amber and bold, or
/// underlined on a `monochrome` terminal, whose text has one colour.
fn registerStyle(changed: bool, monochrome: bool) vaxis.Style {
    if (!changed) return .{};
    if (monochrome) return .{ .ul_style = .single };
    return .{ .fg = changed_color, .bold = true };
}

/// The code at `pc`, in reverse, with the instructions after it below and the
/// ones run last above it, dim. Those come from the trail of what ran, not
/// from the bytes before `pc`: code and data mix in a CHIP-8 program, so
/// reading memory backwards could start in the middle of either.
fn drawCode(win: vaxis.Window, machine: *const Machine, runner: *const Runner, text: *FrameText) void {
    // A third of the rows for the past, the line at `pc` always at the same height.
    const history = win.height / 3;
    // An instruction that waits, as FX0A for a key, or a jump to itself ran
    // last at `pc`, which the line below already shows: the past starts
    // before it.
    const skip: usize = if (runner.recent(0) == machine.pc) 1 else 0;
    for (0..history) |row| {
        const address = runner.recent(skip + history - 1 - row) orelse continue;
        drawInstruction(win, @intCast(row), address, machine, text, .{ .dim = true });
    }
    var address = machine.pc;
    for (history..win.height) |row| {
        const style: vaxis.Style = if (row == history) .{ .reverse = true } else .{};
        drawInstruction(win, @intCast(row), address, machine, text, style);
        address +%= Instruction.decode(machine.wordAt(address)).size();
    }
}

/// One line of the code panel: the instruction at `address` as its address,
/// its word and its text, across the whole width in `style`.
fn drawInstruction(win: vaxis.Window, row: u16, address: u12, machine: *const Machine, text: *FrameText, style: vaxis.Style) void {
    const instruction: Instruction = .decode(machine.wordAt(address));
    var code: [disassembler.max_len]u8 = undefined;
    const line = text.print(" {X:0>3}  {X:0>4}  {s}", .{
        address,
        instruction.raw(),
        disassembler.text(&code, instruction, machine.wordAt(address +% 2), machine.quirks),
    });
    // Filled first, so a reversed line is a bar across the panel.
    win.child(.{ .y_off = row, .height = 1 }).fill(.{ .style = style });
    _ = win.printSegment(.{ .text = line, .style = style }, .{ .row_offset = row, .wrap = .none });
}

/// The bytes from I on, which the next draw, BCD or register dump uses.
fn drawMemory(win: vaxis.Window, machine: *const Machine, text: *FrameText) void {
    for (0..win.height) |row| {
        // I is 16 bits wide, and the bytes after it wrap at the end of memory.
        const start = machine.i +% @as(u16, @intCast(row * bytes_per_line));
        var bytes: [bytes_per_line]u8 = undefined;
        for (&bytes, 0..) |*byte, offset| byte.* = machine.memory[start +% @as(u16, @intCast(offset))];
        const line = text.print("{X:0>4}  {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2}", .{
            start, bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
        });
        _ = win.printSegment(.{ .text = line }, .{ .row_offset = @intCast(row), .wrap = .none });
    }
}

/// The return addresses on the stack, the first call's first.
fn drawStack(win: vaxis.Window, machine: *const Machine, text: *FrameText) void {
    if (machine.sp == 0) {
        _ = win.printSegment(.{ .text = "Empty: no subroutine running", .style = .{ .dim = true } }, .{ .wrap = .none });
        return;
    }
    for (machine.stack[0..machine.sp], 0..) |address, index| {
        _ = win.printSegment(.{ .text = text.print("{X:0>3}", .{address}) }, .{
            .row_offset = @intCast(index / addresses_per_line),
            .col_offset = @intCast(index % addresses_per_line * 4),
            .wrap = .none,
        });
    }
}

/// The keypad, the keys the program sees held in reverse.
fn drawKeys(win: vaxis.Window, machine: *const Machine) void {
    for (keypad_grid, 0..) |keys, row| {
        for (keys, 0..) |key, column| {
            const held = machine.keys[key];
            win.writeCell(@intCast(column * 2), @intCast(row), .{
                .char = .{ .grapheme = hex_digits[key..][0..1], .width = 1 },
                .style = .{ .reverse = held, .bold = held },
            });
        }
    }
}

/// The text of `width` cells of `screen` from column `x` on row `y`.
fn rowText(buffer: []u8, screen: *const vaxis.Screen, x: u16, y: u16, width: u16) []const u8 {
    var len: usize = 0;
    for (x..x + width) |column| {
        const grapheme = screen.readCell(@intCast(column), y).?.char.grapheme;
        @memcpy(buffer[len..][0..grapheme.len], grapheme);
        len += grapheme.len;
    }
    return buffer[0..len];
}

test "the panels show the machine as it is" {
    const allocator = std.testing.allocator;
    var screen = try vaxis.Screen.init(allocator, .{ .cols = 101, .rows = 24, .x_pixel = 0, .y_pixel = 0 });
    defer screen.deinit(allocator);
    const win: vaxis.Window = .{ .width = 101, .height = 24, .screen = &screen, .x_off = 0, .y_off = 0, .parent_x_off = 0, .parent_y_off = 0 };

    var machine: Machine = .init(0, .octo);
    // 200: LD V3, 0x1F; 202: CALL 0x206; 204: JP 0x204; 206: LD I, 0x3B0; 208: DRW V0, V1, 5.
    try machine.loadRom(&.{ 0x63, 0x1F, 0x22, 0x06, 0x12, 0x04, 0xA3, 0xB0, 0xD0, 0x15 });
    var runner: Runner = .{ .paused = true };
    for (0..3) |_| runner.step(&machine);
    machine.keys[0x5] = true;
    var text: FrameText = .{};
    draw(win, 66, 18, &machine, &runner, &text, false);

    var buffer: [512]u8 = undefined;
    // The side panels start one column right of the screen's box, at 67;
    // their text one further in, at 68.
    try std.testing.expectEqualStrings("╭─ Registers ─", rowText(&buffer, &screen, 67, 0, 14));
    try std.testing.expectEqualStrings("V3 1F", rowText(&buffer, &screen, 68, 4, 5));
    try std.testing.expectEqualStrings("PC 208  I 03B0", rowText(&buffer, &screen, 68, 5, 14));
    // The last step, LD I, changed I; V3 changed a step before.
    try std.testing.expectEqual(changed_color, screen.readCell(68 + 8, 5).?.style.fg);
    try std.testing.expectEqual(vaxis.Color.default, screen.readCell(68, 4).?.style.fg);
    // The code panel's 9 rows inside start at row 8: 3 of trail, then pc.
    try std.testing.expectEqualStrings(" 200  631F  LD V3, 0x1F", rowText(&buffer, &screen, 68, 8, 23));
    try std.testing.expectEqualStrings(" 206  A3B0  LD I, 0x3B0", rowText(&buffer, &screen, 68, 10, 23));
    try std.testing.expectEqualStrings(" 208  D015  DRW V0, V1, 5", rowText(&buffer, &screen, 68, 11, 25));
    try std.testing.expect(screen.readCell(100 - 1, 11).?.style.reverse);
    try std.testing.expect(screen.readCell(68, 10).?.style.dim);
    // The memory panel, inside from row 19: the bytes at I.
    try std.testing.expectEqualStrings("03B0  ", rowText(&buffer, &screen, 68, 19, 6));
    // Under the screen: the return address of the call, and key 5 held, the
    // second key of the keypad's second row, inside the box at column 57.
    try std.testing.expectEqualStrings("204", rowText(&buffer, &screen, 1, 19, 3));
    try std.testing.expectEqualStrings("4 5 6 D", rowText(&buffer, &screen, 58, 20, 7));
    try std.testing.expect(screen.readCell(58 + 2, 20).?.style.reverse);
    try std.testing.expect(!screen.readCell(58, 20).?.style.reverse);
}

test "an instruction that ran last at pc shows once" {
    const allocator = std.testing.allocator;
    var screen = try vaxis.Screen.init(allocator, .{ .cols = 101, .rows = 24, .x_pixel = 0, .y_pixel = 0 });
    defer screen.deinit(allocator);
    const win: vaxis.Window = .{ .width = 101, .height = 24, .screen = &screen, .x_off = 0, .y_off = 0, .parent_x_off = 0, .parent_y_off = 0 };

    var machine: Machine = .init(0, .octo);
    // 200: LD V3, 0x1F; 202: LD V0, K, which waits for a key that never comes.
    try machine.loadRom(&.{ 0x63, 0x1F, 0xF0, 0x0A });
    var runner: Runner = .{ .paused = true };
    for (0..3) |_| runner.step(&machine);
    var text: FrameText = .{};
    draw(win, 66, 18, &machine, &runner, &text, false);

    var buffer: [512]u8 = undefined;
    // The trail holds 200 and 202, and pc is at 202: the row above the line
    // at pc, the last of the past, shows 200.
    try std.testing.expectEqualStrings(" 200  631F", rowText(&buffer, &screen, 68, 10, 10));
    try std.testing.expectEqualStrings(" 202  F00A", rowText(&buffer, &screen, 68, 11, 10));
}
