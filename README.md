# chip8-zig

A CHIP-8 emulator written in Zig.

> Work in progress: the emulator runs the whole original instruction set, except 0NNN, which called the COSMAC VIP's own machine code, but there is no live screen or keyboard input yet, so games cannot be played.

CHIP-8 is a small virtual machine from the 1970s, made so that games could be written once and run on the hobby computers of the time, starting with the COSMAC VIP.
It has 4 KiB of memory, 16 registers, a 64x32 monochrome screen and a 16-key hexadecimal keypad, which makes it the usual first step into emulation.

## Building

Requires [Zig](https://ziglang.org/download/) 0.17.1.
Zig still changes between releases, so other versions may not build this code.

```sh
zig build                          # builds zig-out/bin/chip8
zig build run -- path/to/rom.ch8   # builds and runs a ROM
zig build test                     # runs the unit tests of the core
```

There is no window yet: the runner executes the ROM for a fixed number of instructions, then prints the screen to the terminal as text.

## Layout

- `src/core/` - the emulation core, with no dependency on a window, audio or the operating system, so the same code can back every frontend.
- `src/desktop/` - the desktop frontend.

## References

- [Cowgod's Chip-8 Technical Reference](http://devernay.free.fr/hacks/chip8/C8TECH10.HTM) - the classic description of the instruction set.
- [Tobias V. Langhoff, Guide to making a CHIP-8 emulator](https://tobiasvl.github.io/blog/write-a-chip-8-emulator/) - the behaviour that differs between interpreters, explained.
- [Timendus' CHIP-8 test suite](https://github.com/Timendus/chip8-test-suite) - the test ROMs this emulator is checked against.
