//! CHIP-8 emulation core, imported by the frontends as `@import("chip8")`.
//!
//! The core has no dependency on a window, audio or the operating system, so
//! the same code backs the desktop runner, a browser build and the tests.

const std = @import("std");

pub const Machine = @import("Machine.zig");
pub const Display = @import("Display.zig");
pub const Quirks = @import("quirks.zig").Quirks;
pub const Instruction = @import("instruction.zig").Instruction;
pub const Platform = @import("instruction.zig").Platform;
pub const font = @import("font.zig");

test {
    // Zig only compiles, and so only runs, the tests of files that something
    // references. Referencing every declaration of this root file pulls the
    // tests of each file of the module into `zig build test`.
    std.testing.refAllDecls(@This());
}
