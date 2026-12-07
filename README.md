# chip8-zig

A CHIP-8 emulator written in Zig.

> Work in progress: the emulator runs the whole original instruction set, except 0NNN, which called the COSMAC VIP's own machine code, and games can be played in the terminal.

CHIP-8 is a small virtual machine from the 1970s, made so that games could be written once and run on the hobby computers of the time, starting with the COSMAC VIP.
It has 4 KiB of memory, 16 registers, a 64x32 monochrome screen and a 16-key hexadecimal keypad, which makes it the usual first step into emulation.

## Building

Requires [Zig](https://ziglang.org/download/) 0.17.1.
Zig still changes between releases, so other versions may not build this code.

```sh
zig build                          # builds zig-out/bin/chip8
zig build run -- path/to/rom.ch8   # builds and runs a ROM
zig build test                     # runs the unit tests and the test ROM suite
```

## Running

`chip8 path/to/rom.ch8` runs the ROM inside the terminal, with no window of its own: the screen needs 66x20 cells, and a terminal with true colour.
`-` and `+` change the speed in instructions per frame, and `Esc` quits.

The 16 keys of the CHIP-8 keypad sit on the left block of the keyboard, in the same grid:

```
keypad      keyboard
1 2 3 C     1 2 3 4
4 5 6 D     Q W E R
7 8 9 E     A S D F
A 0 B F     Z X C V
```

Many games check whether a key is held, so the terminal should report key releases: Windows Terminal does, and so does a terminal with the kitty keyboard protocol, such as kitty, foot or Ghostty.
In other terminals, the VS Code terminal panel among them, a key counts as released shortly after its last press, and holding it down relies on the key repeat.

The CHIP-8 buzzer rings the terminal bell once at the start of each sound, since a bell cannot last; the terminal's settings decide whether the bell plays a sound or flashes the window.

`chip8 --headless path/to/rom.ch8` runs the ROM for a fixed number of instructions without the terminal UI, then prints the final screen as text.

### Quirks

CHIP-8 interpreters differ in a few details, the quirks, and a program runs as intended only with the ones it was written for: whether OR, AND and XOR reset VF, whether sprites wrap around the screen edges, and so on.
`--quirks` picks a profile:

- `vip` (the default) - the original COSMAC VIP interpreter, for classic programs; it draws at most one sprite per frame, as the VIP did.
- `octo` - the defaults of Octo, which most programs of the last decade expect, the CHIP-8 Archive's games among them.
- `schip` - SUPER-CHIP, for programs written for it.

### In the browser

`zig build web` builds the browser version into `zig-out/web/`: the emulator compiled to WebAssembly and the page around it.
Browsers do not run WebAssembly in a page opened as a file, so serve that folder, for example with `py -m http.server -d zig-out/web` (or `python3 -m http.server -d zig-out/web`), and open <http://localhost:8000>.

The page offers nine games as cartridges, CC0 programs from the [CHIP-8 Archive](https://johnearnest.github.io/chip8Archive/) listed in `src/web/cartridges/README.md`, and loads any other program from disk.
The archive has many more games: the ones made for plain CHIP-8 run here, those for SUPER-CHIP and XO-CHIP do not yet.
Each cartridge runs with the quirks its archive entry declares, and a program loaded from disk with Octo's.
Programs play with the same keys as the terminal, or with the keypad on the page.
The buzzer is a real tone there, lasting as long as the program asks.
It has a light and a dark theme, following the system setting until the theme button picks one.

The page uses the [Press Start 2P](https://fonts.google.com/specimen/Press+Start+2P) and [VT323](https://fonts.google.com/specimen/VT323) fonts, shipped in `src/web/fonts/` under the SIL Open Font License, whose texts sit next to them.

## Testing

`zig build test` also runs the ROMs of [Timendus' CHIP-8 test suite](https://github.com/Timendus/chip8-test-suite) and compares the screen each one ends on with a reference in `tests/screens/`.
The ROMs are not part of this repository: copy the `.ch8` files from the suite's `bin/` folder into `roms/test-suite/`, or the ROM tests are skipped.

The suite runs ROMs 1 to 5: the CHIP-8 and IBM logos, Corax+, the flags test and the quirks test on the CHIP-8 platform with the COSMAC VIP profile, where it passes every check.
The keypad and beep tests need a person at the keyboard, and the scrolling test and the quirks test's other platforms need SUPER-CHIP.

After a change that should alter a final screen, `zig build test -Dupdate-screens` rewrites the references from the current screens; check them with `git diff` before committing.

## Layout

- `src/core/` - the emulation core, with no dependency on a window, audio or the operating system, so the same code can back every frontend.
- `src/desktop/` - the desktop frontend.
- `src/web/` - the browser frontend: the WebAssembly side in Zig, and the page that drives it.
- `tests/` - the test ROM suite and its reference screens.

## References

- [Cowgod's Chip-8 Technical Reference](http://devernay.free.fr/hacks/chip8/C8TECH10.HTM) - the classic description of the instruction set.
- [Tobias V. Langhoff, Guide to making a CHIP-8 emulator](https://tobiasvl.github.io/blog/write-a-chip-8-emulator/) - the behaviour that differs between interpreters, explained.
- [Timendus' CHIP-8 test suite](https://github.com/Timendus/chip8-test-suite) - the test ROMs this emulator is checked against.
