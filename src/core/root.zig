//! The emulation core, for CHIP-8 and its extensions SUPER-CHIP and XO-CHIP,
//! imported by the frontends as `@import("chip8")`.
//!
//! The core has no dependency on a window, audio or the operating system, so
//! the same code backs the desktop runner, a browser build and the tests.

const std = @import("std");

/// The machine: memory, registers, timers and keys, running one instruction per `step`.
pub const Machine = @import("Machine.zig");
/// The screen the machine draws on, read by the frontends through `Machine.display`.
pub const Display = @import("Display.zig");
/// The behaviour that differs between interpreters, with a profile for each.
pub const Quirks = @import("quirks.zig").Quirks;
/// An instruction word and its fields, as the machine decodes it.
pub const Instruction = @import("instruction.zig").Instruction;
/// The platforms an instruction belongs to: CHIP-8, SUPER-CHIP and XO-CHIP.
pub const Platform = @import("instruction.zig").Platform;
/// The built-in fonts, small and big, and where the machine keeps them.
pub const font = @import("font.zig");
/// Instructions as text, for a debugger.
pub const disassembler = @import("disassembler.zig");

test {
    // Zig only compiles, and so only runs, the tests of files that something
    // references. Referencing every declaration of this root file pulls the
    // tests of each file of the module into `zig build test`.
    std.testing.refAllDecls(@This());
}
