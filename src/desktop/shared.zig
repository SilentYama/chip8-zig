//! What the terminal UI and the headless runner have in common: the speed the
//! machine starts at and the wording for a step that failed.

const chip8 = @import("chip8");

/// Instructions run between two 60 Hz timer ticks. 11 per tick is about 660
/// instructions per second, close to the speed of the original interpreter.
pub const default_speed = 11;

/// Why the machine stopped, as the end of a sentence that starts with the
/// failing opcode, such as "opcode 5001 is not a CHIP-8 instruction".
pub fn stopReason(err: chip8.Machine.StepError) []const u8 {
    return switch (err) {
        error.InvalidOpcode => "is not a CHIP-8 instruction",
        error.MachineCodeCall => "calls COSMAC VIP machine code, which an emulator cannot run",
        error.StackOverflow => "calls a subroutine, but the stack is full",
        error.StackUnderflow => "returns from a subroutine, but none was called",
        error.Exited => "ends the program",
    };
}
