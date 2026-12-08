//! Instructions as text, for a debugger to list the code a program runs.
//!
//! CHIP-8 and SUPER-CHIP instructions use the mnemonics of Cowgod's Chip-8
//! Technical Reference, such as `DRW V0, V1, 5` or `LD [I], V3`. XO-CHIP has
//! no such reference, so its instructions are written here in the same style:
//! `SCU n` for 00DN, `LD [I], VX-VY` and `LD VX-VY, [I]` for the register
//! ranges, `LD I, 0xNNNN` for the long load, `PLANE n`, `LD AUDIO, [I]` and
//! `LD PITCH, VX`. A word that is no instruction is written as data, as in
//! `DW 0x5231`.
//!
//! Addresses and bytes are hexadecimal with `0x`; the counts in DXYN, 00CN,
//! 00DN and FN01 (rows, pixels and planes) are decimal.

const std = @import("std");
const Instruction = @import("instruction.zig").Instruction;
const Quirks = @import("quirks.zig").Quirks;

/// The length of the longest text `write` produces, `DRW VF, VF, 15`: a
/// buffer this long holds any instruction.
pub const max_len = 14;

/// Writes `instruction` as text. `next` is the word after it, which only
/// F000 NNNN reads, as its address. `quirks` picks the reading of the
/// instructions whose operands depend on them: BNNN jumps from VX with
/// `jump_with_vx`, and the shifts 8XY6 and 8XYE read VY only with
/// `shift_reads_vy`.
pub fn write(writer: *std.Io.Writer, instruction: Instruction, next: u16, quirks: Quirks) std.Io.Writer.Error!void {
    const x = instruction.x;
    const y = instruction.y;
    const n = instruction.n;
    const nn = instruction.nn();
    const nnn = instruction.nnn();
    switch (instruction.group) {
        // The 0 group is told apart by the whole word, as the machine does.
        0x0 => switch (instruction.raw()) {
            0x00C0...0x00CF => try writer.print("SCD {d}", .{n}),
            0x00D0...0x00DF => try writer.print("SCU {d}", .{n}),
            0x00E0 => try writer.writeAll("CLS"),
            0x00EE => try writer.writeAll("RET"),
            0x00FB => try writer.writeAll("SCR"),
            0x00FC => try writer.writeAll("SCL"),
            0x00FD => try writer.writeAll("EXIT"),
            0x00FE => try writer.writeAll("LOW"),
            0x00FF => try writer.writeAll("HIGH"),
            // A call into COSMAC VIP machine code, which the machine refuses
            // to run but which is an instruction all the same.
            else => try writer.print("SYS 0x{X:0>3}", .{nnn}),
        },
        0x1 => try writer.print("JP 0x{X:0>3}", .{nnn}),
        0x2 => try writer.print("CALL 0x{X:0>3}", .{nnn}),
        0x3 => try writer.print("SE V{X}, 0x{X:0>2}", .{ x, nn }),
        0x4 => try writer.print("SNE V{X}, 0x{X:0>2}", .{ x, nn }),
        0x5 => switch (n) {
            0x0 => try writer.print("SE V{X}, V{X}", .{ x, y }),
            0x2 => try writer.print("LD [I], V{X}-V{X}", .{ x, y }),
            0x3 => try writer.print("LD V{X}-V{X}, [I]", .{ x, y }),
            else => try writeData(writer, instruction),
        },
        0x6 => try writer.print("LD V{X}, 0x{X:0>2}", .{ x, nn }),
        0x7 => try writer.print("ADD V{X}, 0x{X:0>2}", .{ x, nn }),
        0x8 => switch (n) {
            0x0 => try writer.print("LD V{X}, V{X}", .{ x, y }),
            0x1 => try writer.print("OR V{X}, V{X}", .{ x, y }),
            0x2 => try writer.print("AND V{X}, V{X}", .{ x, y }),
            0x3 => try writer.print("XOR V{X}, V{X}", .{ x, y }),
            0x4 => try writer.print("ADD V{X}, V{X}", .{ x, y }),
            0x5 => try writer.print("SUB V{X}, V{X}", .{ x, y }),
            0x7 => try writer.print("SUBN V{X}, V{X}", .{ x, y }),
            // Cowgod writes `SHR Vx {, Vy}`: VY is an operand only where
            // the shift reads it.
            0x6, 0xE => {
                const name = if (n == 0x6) "SHR" else "SHL";
                if (quirks.shift_reads_vy) {
                    try writer.print("{s} V{X}, V{X}", .{ name, x, y });
                } else {
                    try writer.print("{s} V{X}", .{ name, x });
                }
            },
            else => try writeData(writer, instruction),
        },
        0x9 => if (n == 0) try writer.print("SNE V{X}, V{X}", .{ x, y }) else try writeData(writer, instruction),
        0xA => try writer.print("LD I, 0x{X:0>3}", .{nnn}),
        // With `jump_with_vx` this is BXNN, whose X is the first digit of
        // NNN; the address written is NNN either way.
        0xB => try writer.print("JP V{X}, 0x{X:0>3}", .{ if (quirks.jump_with_vx) x else 0, nnn }),
        0xC => try writer.print("RND V{X}, 0x{X:0>2}", .{ x, nn }),
        0xD => try writer.print("DRW V{X}, V{X}, {d}", .{ x, y, n }),
        0xE => switch (nn) {
            0x9E => try writer.print("SKP V{X}", .{x}),
            0xA1 => try writer.print("SKNP V{X}", .{x}),
            else => try writeData(writer, instruction),
        },
        0xF => switch (nn) {
            0x00 => if (x == 0) try writer.print("LD I, 0x{X:0>4}", .{next}) else try writeData(writer, instruction),
            0x01 => try writer.print("PLANE {d}", .{x}),
            0x02 => if (x == 0) try writer.writeAll("LD AUDIO, [I]") else try writeData(writer, instruction),
            0x07 => try writer.print("LD V{X}, DT", .{x}),
            0x0A => try writer.print("LD V{X}, K", .{x}),
            0x15 => try writer.print("LD DT, V{X}", .{x}),
            0x18 => try writer.print("LD ST, V{X}", .{x}),
            0x1E => try writer.print("ADD I, V{X}", .{x}),
            0x29 => try writer.print("LD F, V{X}", .{x}),
            0x30 => try writer.print("LD HF, V{X}", .{x}),
            0x33 => try writer.print("LD B, V{X}", .{x}),
            0x3A => try writer.print("LD PITCH, V{X}", .{x}),
            0x55 => try writer.print("LD [I], V{X}", .{x}),
            0x65 => try writer.print("LD V{X}, [I]", .{x}),
            0x75 => try writer.print("LD R, V{X}", .{x}),
            0x85 => try writer.print("LD V{X}, R", .{x}),
            else => try writeData(writer, instruction),
        },
    }
}

/// `write` into `buffer`, for a frontend that draws the text rather than
/// streaming it. Returns the part of `buffer` the text fills.
pub fn text(buffer: *[max_len]u8, instruction: Instruction, next: u16, quirks: Quirks) []const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    // SAFETY: `max_len` fits the longest text, as a test checks over every word, so the fixed writer never runs out of room.
    write(&writer, instruction, next, quirks) catch unreachable;
    return writer.buffered();
}

/// A word that is no instruction, written as the data it may well be.
fn writeData(writer: *std.Io.Writer, instruction: Instruction) std.Io.Writer.Error!void {
    try writer.print("DW 0x{X:0>4}", .{instruction.raw()});
}

const Machine = @import("Machine.zig");

/// The text of `word` under `quirks`, for the tests.
fn textOf(buffer: *[max_len]u8, word: u16, next: u16, quirks: Quirks) []const u8 {
    return text(buffer, .decode(word), next, quirks);
}

test "every instruction of the three platforms" {
    const cases = [_]struct { u16, []const u8 }{
        // CHIP-8.
        .{ 0x00E0, "CLS" },
        .{ 0x00EE, "RET" },
        .{ 0x0123, "SYS 0x123" },
        .{ 0x1246, "JP 0x246" },
        .{ 0x2ABC, "CALL 0xABC" },
        .{ 0x3A05, "SE VA, 0x05" },
        .{ 0x4BFF, "SNE VB, 0xFF" },
        .{ 0x5120, "SE V1, V2" },
        .{ 0x6A02, "LD VA, 0x02" },
        .{ 0x7004, "ADD V0, 0x04" },
        .{ 0x8120, "LD V1, V2" },
        .{ 0x8121, "OR V1, V2" },
        .{ 0x8122, "AND V1, V2" },
        .{ 0x8123, "XOR V1, V2" },
        .{ 0x8124, "ADD V1, V2" },
        .{ 0x8125, "SUB V1, V2" },
        .{ 0x8126, "SHR V1, V2" },
        .{ 0x8127, "SUBN V1, V2" },
        .{ 0x812E, "SHL V1, V2" },
        .{ 0x9120, "SNE V1, V2" },
        .{ 0xA3B0, "LD I, 0x3B0" },
        .{ 0xB2F0, "JP V0, 0x2F0" },
        .{ 0xC30F, "RND V3, 0x0F" },
        .{ 0xD015, "DRW V0, V1, 5" },
        .{ 0xE59E, "SKP V5" },
        .{ 0xE5A1, "SKNP V5" },
        .{ 0xF207, "LD V2, DT" },
        .{ 0xF20A, "LD V2, K" },
        .{ 0xF215, "LD DT, V2" },
        .{ 0xF218, "LD ST, V2" },
        .{ 0xF21E, "ADD I, V2" },
        .{ 0xF229, "LD F, V2" },
        .{ 0xF233, "LD B, V2" },
        .{ 0xF255, "LD [I], V2" },
        .{ 0xF265, "LD V2, [I]" },
        // SUPER-CHIP.
        .{ 0x00C4, "SCD 4" },
        .{ 0x00FB, "SCR" },
        .{ 0x00FC, "SCL" },
        .{ 0x00FD, "EXIT" },
        .{ 0x00FE, "LOW" },
        .{ 0x00FF, "HIGH" },
        .{ 0xD120, "DRW V1, V2, 0" },
        .{ 0xF330, "LD HF, V3" },
        .{ 0xF775, "LD R, V7" },
        .{ 0xF785, "LD V7, R" },
        // XO-CHIP.
        .{ 0x00D2, "SCU 2" },
        .{ 0x5132, "LD [I], V1-V3" },
        .{ 0x5F03, "LD VF-V0, [I]" },
        .{ 0xF000, "LD I, 0x1234" },
        .{ 0xF301, "PLANE 3" },
        .{ 0xF002, "LD AUDIO, [I]" },
        .{ 0xF43A, "LD PITCH, V4" },
        // Words that are no instruction.
        .{ 0x5121, "DW 0x5121" },
        .{ 0x8128, "DW 0x8128" },
        .{ 0x9121, "DW 0x9121" },
        .{ 0xE500, "DW 0xE500" },
        .{ 0xF100, "DW 0xF100" },
        .{ 0xF102, "DW 0xF102" },
        .{ 0xF0FF, "DW 0xF0FF" },
    };
    var buffer: [max_len]u8 = undefined;
    for (cases) |case| {
        try std.testing.expectEqualStrings(case[1], textOf(&buffer, case[0], 0x1234, .cosmac_vip));
    }
}

test "the quirks pick the operands of BNNN and the shifts" {
    var buffer: [max_len]u8 = undefined;
    try std.testing.expectEqualStrings("JP V2, 0x2F0", textOf(&buffer, 0xB2F0, 0, .superchip));
    try std.testing.expectEqualStrings("SHR V1", textOf(&buffer, 0x8126, 0, .superchip));
    try std.testing.expectEqualStrings("SHL V1", textOf(&buffer, 0x812E, 0, .superchip));
}

test "max_len is the length of the longest text" {
    var longest: usize = 0;
    var buffer: [32]u8 = undefined;
    for ([_]Quirks{ .cosmac_vip, .superchip }) |quirks| {
        for (0..0x10000) |word| {
            var writer: std.Io.Writer = .fixed(&buffer);
            try write(&writer, .decode(@intCast(word)), 0xFFFF, quirks);
            longest = @max(longest, writer.buffered().len);
        }
    }
    try std.testing.expectEqual(@as(usize, max_len), longest);
}

test "a word is data exactly where the machine finds no instruction" {
    // One machine for every word: each step starts again from the same pc
    // with an empty stack, and nothing else a step leaves behind changes
    // whether the next word is an instruction.
    var machine: Machine = .init(0, .octo);
    var buffer: [max_len]u8 = undefined;
    for (0..0x10000) |word| {
        machine.memory[Machine.program_start] = @intCast(word >> 8);
        machine.memory[Machine.program_start + 1] = @truncate(word);
        machine.pc = Machine.program_start;
        machine.sp = 0;
        const refused = if (machine.step()) |_| false else |err| err == error.InvalidOpcode;
        const shown = textOf(&buffer, @intCast(word), 0, .octo);
        if (refused != std.mem.startsWith(u8, shown, "DW ")) {
            std.debug.print("{X:0>4} reads as {s}\n", .{ word, shown });
            return error.TestUnexpectedResult;
        }
    }
}
