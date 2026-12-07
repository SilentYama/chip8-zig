# chip8-zig

An emulator written in Zig for CHIP-8 and its two best-known extensions, SUPER-CHIP and XO-CHIP, which you play inside your terminal.

It began as a CHIP-8 emulator, which gave it its name, and took on the extensions once CHIP-8 ran in full.
There is no window: the screen is drawn in the terminal itself with half-block characters, two pixels to a character cell, the keypad is read with its key releases, as many games need, and the buzzer rings the terminal bell.
The same core also builds to WebAssembly, for a browser page:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/page-dark.png">
  <img src="docs/page-light.png" alt="The browser page: an orange console with a hex keypad, playing Civiliz8n, an XO-CHIP game, in its four colours, above the shelf of CHIP-8 cartridges.">
</picture>

- Terminal UI - a full-screen terminal program built on [libvaxis](https://github.com/rockorager/libvaxis), with eighteen free games built in, adjustable speed and a headless mode for scripts.
- Classic CHIP-8 - every original instruction except 0NNN, which called the COSMAC VIP's own machine code, with quirk profiles for the COSMAC VIP, Octo and SUPER-CHIP, so a CHIP-8 program behaves as it did on the interpreter it was written for.
- SUPER-CHIP - the 128x64 hires mode, scrolling, 16x16 sprites and the big font, as modern interpreters run them or as SUPER-CHIP 1.1 did on the HP 48, and the flag registers where games keep their high scores, saved between runs.
- XO-CHIP - 64 KB of memory, two bit planes that make four colours, and sound patterns, which the browser page plays.
- Tested - [Timendus' CHIP-8 test suite](https://github.com/Timendus/chip8-test-suite) runs in `zig build test`, every final screen compared with a reference.
- Browser demo - the core in WebAssembly, in a pixel-art page with a light and a dark theme and eighteen free games for the three platforms.

`ROADMAP.md` has what comes next.

CHIP-8 is a small virtual machine from the 1970s, made so that games could be written once and run on the hobby computers of the time, starting with the COSMAC VIP.
It has 4 KiB of memory, 16 registers, a 64x32 monochrome screen and a 16-key hexadecimal keypad, which makes it the usual first step into emulation.
SUPER-CHIP extended it in 1991 on HP 48 calculators with a 128x64 mode, scrolling and larger sprites, and XO-CHIP, made in 2014 for the Octo tools, adds 64 KB of memory, four colours and sound.

## Building

Requires [Zig](https://ziglang.org/download/) 0.17.1, that version exactly: Zig still changes between releases, so others may not build this code.

- Windows: `winget install zig.zig --version 0.17.1`, or the zip from the download page, unpacked and its folder added to `PATH`.
- macOS and Linux: the archive for your system from the download page, unpacked and its folder added to `PATH`; a package manager may install another version, which `zig version` shows.

Then, from the repository's folder:

```sh
zig build                          # builds zig-out/bin/chip8
zig build run                      # builds and offers the built-in games in the terminal
zig build run -- path/to/rom.ch8   # builds and plays a ROM in the terminal
zig build test                     # runs the unit tests and the test ROM suite
zig build web                      # builds the browser page into zig-out/web
```

The program lands in `zig-out/bin/`, as `zig-out\bin\chip8.exe` on Windows and `zig-out/bin/chip8` elsewhere; `zig build run` builds it and starts it in one go.

The browser page's JavaScript and CSS are checked with [Biome](https://biomejs.dev): `npm install` once, then `npm run lint`, or `npm run format` to fix what it finds.

## Playing in the terminal

<p>
  <img src="docs/terminal-attract.png" width="49%" alt="The terminal UI in Windows Terminal on its attract screen: CHIP-8.ZIG on a plate over rays, and PICK A CARTRIDGE under it.">
  <img src="docs/terminal-cartridges.png" width="49%" alt="The terminal UI's cartridges: the eight CHIP-8 games as coloured tiles, Br8kout framed in amber, with its authors and keys below.">
</p>

`chip8` on its own shows the attract screen of the browser page, in a lores version of its own in a terminal smaller than 130x36, then on any key offers the page's eighteen games, as cartridges on a page per platform. The arrows choose one, moving on to the next page past the edge of one, Tab turns to the next platform, and Enter plays the game with the speed and quirks of its CHIP-8 Archive entry and, on XO-CHIP, in its colours.
`Esc` comes back to the cartridges, and `Esc` there quits.
`chip8 path/to/rom.ch8` plays a ROM of your own instead, with Octo's quirks unless `--quirks` names others (see Quirks below), until `Esc` quits.
Either way it runs in the terminal you start it from, which needs 66x20 cells and true colour; with 130x36 cells it draws every screen twice as large and every pixel of SUPER-CHIP's hires mode, which a smaller terminal shows at half size, each 2x2 block of pixels as one, with a note on the frame.
With `NO_COLOR` set it draws in the terminal's own colours instead: lit pixels as blocks, whatever their colour, and the cartridges as outlines.
`-` and `+` change the speed in instructions per frame.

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

The CHIP-8 buzzer rings the terminal bell once at the start of each sound, since a bell cannot last; the terminal's settings decide whether the bell plays a sound or flashes the window. XO-CHIP's sound patterns ring the same bell.

A SUPER-CHIP game that keeps its high score in the flag registers (FX75, FX85) finds it again the next time: the terminal saves them in a file per ROM under `%APPDATA%\chip8-zig` on Windows, `~/Library/Application Support/chip8-zig` on macOS and `~/.local/share/chip8-zig` (or `$XDG_DATA_HOME/chip8-zig`) elsewhere.

`chip8 --headless path/to/rom.ch8` runs the ROM for a fixed number of instructions without the terminal UI, then prints the final screen as text; it neither reads nor saves the flags.

### Quirks

CHIP-8 interpreters differ in a few details, the quirks, and a program runs as intended only with the ones it was written for: whether OR, AND and XOR reset VF, whether sprites wrap around the screen edges, and so on.
`--quirks` picks a profile:

- `octo` (the default) - the defaults of Octo, which most programs of the last decade expect, the CHIP-8 Archive's games among them, as the browser page runs a file from disk.
- `vip` - the original COSMAC VIP interpreter, for classic programs; it draws at most one sprite per frame, as the VIP did.
- `schip` - SUPER-CHIP as modern interpreters run it, which almost every SUPER-CHIP program expects.
- `schip-legacy` - SUPER-CHIP 1.1 as it ran on HP 48 calculators: in lores it waits for the display like the VIP and scrolls by half a pixel, among a few smaller differences.

## Playing in the browser

`zig build web` builds the browser version into `zig-out/web/`: the emulator compiled to WebAssembly and the page around it.
Browsers do not run WebAssembly in a page opened as a file, so serve that folder, for example with `py -m http.server -d zig-out/web` (or `python3 -m http.server -d zig-out/web`), and open <http://localhost:8000>.

The page offers eighteen games as cartridges, on a shelf for each platform, CC0 programs from the [CHIP-8 Archive](https://johnearnest.github.io/chip8Archive/) listed in `src/cartridges/README.md`, and loads any other program from disk.
Until one is picked, the console runs its attract screen, a SUPER-CHIP program of its own that `src/cartridges/attract.zig` builds from readable instructions and pixel-art glyphs.
The archive has many more games, which load from disk too, for all three platforms.
Each cartridge runs with the quirks its archive entry declares and, on XO-CHIP, in the colours it gives; a program loaded from disk runs with Octo's quirks, in four colours of the page's own.
The Machine button opens the settings of the program in the slot, over the page: one of the quirk profiles or settings of your own, and its four colours, kept for that program in the browser.
Programs play with the same keys as the terminal, or with the keypad on the page.
The buzzer is a real tone there, lasting as long as the program asks, and an XO-CHIP program plays its own sound patterns at their pitch; the speaker grill switches the sound off and on.
Above the screen the console names the program's platform, CHIP-8, SUPER-CHIP or XO-CHIP, as soon as the program runs its instructions, with its resolution; an XO-CHIP program shows its four colours under the screen, and the Save light comes on when a program saves its high score.
High scores kept in the flag registers stay in the browser's storage, one entry per program.
The page has a light and a dark theme, following the system setting until the theme button picks one.
On a phone the console fills the screen, with keys sized for thumbs, and the button beside the name opens a full-screen menu with the cartridges, Machine and the theme; held sideways, the phone shows the screen as large as it fits beside the keypad.

## Testing

`zig build test` runs the unit tests, plays every cartridge for ten seconds on the core with its quirks, and checks the attract screen's picture.
It also runs the ROMs of [Timendus' CHIP-8 test suite](https://github.com/Timendus/chip8-test-suite) and compares the screen each one ends on with a reference in `tests/screens/`.
The ROMs are not part of this repository: copy the `.ch8` files from the suite's `bin/` folder into `roms/test-suite/`, or the ROM tests are skipped.

The suite runs ROMs 1 to 5 and 8: the CHIP-8 and IBM logos, Corax+, the flags test, the quirks test on CHIP-8 with the COSMAC VIP profile, on SUPER-CHIP with the modern and legacy profiles and on XO-CHIP with Octo's, and the scrolling test in the lores and hires of SUPER-CHIP and XO-CHIP; the emulator passes every check.
The keypad and beep tests need a person at the keyboard.

After a change that should alter a final screen, `zig build test -Dupdate-screens` rewrites the references from the current screens; check them with `git diff` before committing.

## Layout

- `src/core/` - the emulation core, with no dependency on a window, audio or the operating system, so the same code can back every frontend.
- `src/desktop/` - the terminal frontend.
- `src/web/` - the browser frontend: the WebAssembly side in Zig, and the page that drives it.
- `src/cartridges/` - the games the frontends offer, with their list, and the attract screen.
- `tests/` - the test ROM suite and its reference screens.
- `docs/` - the pictures in this README.

## References

- [Cowgod's Chip-8 Technical Reference](http://devernay.free.fr/hacks/chip8/C8TECH10.HTM) - the classic description of the instruction set.
- [Tobias V. Langhoff, Guide to making a CHIP-8 emulator](https://tobiasvl.github.io/blog/write-a-chip-8-emulator/) - the behaviour that differs between interpreters, explained.
- [John Earnest, Mastering SuperChip](https://johnearnest.github.io/Octo/docs/SuperChip.html) - SUPER-CHIP's instructions in detail, with programming techniques in Octo.
- [XO-CHIP specification](https://johnearnest.github.io/Octo/docs/XO-ChipSpecification.html) - the extension as Octo defines it.
- [Gulrak's CHIP-8 Variant Opcode Table](https://chip8.gulrak.net/) - the instructions of CHIP-8, SUPER-CHIP, XO-CHIP and their kin side by side, with the quirks of each.
- [Timendus' CHIP-8 test suite](https://github.com/Timendus/chip8-test-suite) - the test ROMs this emulator is checked against.

## License

chip8-zig is released under the MIT license: see `LICENSE`.
The work of others it includes, from the Zig standard library and libvaxis to the browser page's fonts and games, is listed with its licenses in `THIRD-PARTY-NOTICES.md`.
The reference screens in `tests/screens/` are not under MIT: they reproduce what Timendus' test ROMs draw, so they keep those ROMs' licenses, the GPL-3.0 for most of them, as `tests/screens/README.md` explains.
