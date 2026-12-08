# chip8-zig

An emulator for CHIP-8, SUPER-CHIP and XO-CHIP, written in Zig, that runs in your terminal and in the browser.

You can [play it in the browser](https://silentyama.github.io/chip8-zig/) without installing anything.

It started as a plain CHIP-8 emulator, hence the name, and later took on the two extensions.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/page-dark.png">
  <img src="docs/page-light.png" alt="The browser page: an orange console with a hex keypad, playing Civiliz8n, an XO-CHIP game, in its four colours, above the shelf of CHIP-8 cartridges.">
</picture>

## Features

- Terminal UI built on [libvaxis](https://github.com/rockorager/libvaxis), with eighteen free games built in and a headless mode for scripts.
- A debugger in the terminal: registers, code, memory, stack and keypad beside the screen, with pause and single step.
- Browser version: the same core compiled to WebAssembly, in a pixel-art page with a light and a dark theme.
- CHIP-8: every original instruction except 0NNN, with quirk profiles for the COSMAC VIP, Octo and SUPER-CHIP.
- SUPER-CHIP: hires mode, scrolling, 16x16 sprites, the big font, and high scores saved between runs.
- XO-CHIP: 64 KB of memory, four colours and sound patterns.
- Tested against [Timendus' CHIP-8 test suite](https://github.com/Timendus/chip8-test-suite).

## About CHIP-8

CHIP-8 is a small virtual machine from the 1970s, made so that games could be written once and run on the hobby computers of the time, starting with the COSMAC VIP.
It has 4 KiB of memory, 16 registers, a 64x32 monochrome screen and a 16-key keypad, which makes it a common first step into emulation.
SUPER-CHIP (1991, on HP 48 calculators) added a 128x64 mode, scrolling and larger sprites.
XO-CHIP (2014, made for Octo) added 64 KB of memory, four colours and sound.

## Building

Requires [Zig](https://ziglang.org/download/) 0.17.1 exactly, since Zig still changes between releases.

- Windows: `winget install zig.zig --version 0.17.1`, or the zip from the download page with its folder added to `PATH`.
- macOS and Linux: the archive from the download page, with its folder added to `PATH`. A package manager may install a different version: check with `zig version`.

Then, from the repository's folder:

```sh
zig build                          # builds the terminal program
zig build run                      # builds it and opens the built-in games
zig build run -- path/to/rom.ch8   # builds it and plays a ROM
zig build test                     # runs the tests
zig build web                      # builds the browser page into zig-out/web
```

The program ends up in `zig-out/bin/` (`chip8.exe` on Windows).

## Playing in the terminal

<p>
  <img src="docs/terminal-attract.png" width="49%" alt="The terminal UI in Windows Terminal on its attract screen: CHIP-8.ZIG on a plate over rays, and PICK A CARTRIDGE under it.">
  <img src="docs/terminal-cartridges.png" width="49%" alt="The terminal UI's cartridges: the eight CHIP-8 games as coloured tiles, Br8kout framed in amber, with its authors and keys below.">
</p>

Run `chip8` with no arguments to open the built-in games: an attract screen first, then the cartridges, one page per platform.
Each game runs at its own speed and with its own quirks, and XO-CHIP games in their own colours.
Run `chip8 path/to/rom.ch8` to play a ROM of your own.

| Key | Action |
|---|---|
| Arrows | Choose a cartridge |
| Tab, Shift+Tab | Next or previous platform |
| Enter | Play the chosen game |
| Esc | Back to the cartridges, or quit |
| `-` and `+` | Slower or faster |
| P | Pause or resume |
| N | Run one instruction, pausing first |
| Tab, in a game | Show or hide the debugger |
| T | Hold quick taps, or stop holding them |

The 16 keys of the keypad sit on the left side of the keyboard, in the same grid:

```
keypad      keyboard
1 2 3 C     1 2 3 4
4 5 6 D     Q W E R
7 8 9 E     A S D F
A 0 B F     Z X C V
```

### Debugger

<img src="docs/terminal-debugger.png" alt="The debugger in Windows Terminal: Br8kout paused on a CALL in reverse, VA and VF in amber after the ADD that changed them, with the memory at I, the stack and the keypad around the screen.">

Tab during a game shows the debugger's panels around the screen:

- Registers: V0 to VF, pc, I and the timers; the ones the last frame or step changed are in amber.
- Code: the instruction at pc in reverse, the ones after it below, and dimmed above it the ones run just before.
- Memory at I, the stack of return addresses, and the keypad as the program sees it.

P pauses the game and N runs one instruction.
An instruction that waits for the next frame or for a key lets that frame pass, as it would at full speed.
The code uses the mnemonics of Cowgod's reference, and XO-CHIP's instructions follow the same style.

### What the terminal needs

- At least 66x20 cells and true colour. At 130x36 every screen is drawn at double size; a smaller terminal shows SUPER-CHIP's hires mode at half size.
- The debugger needs 101x26 cells, or 165x42 to draw the screen at double size.
- A terminal that reports key releases, such as Windows Terminal, kitty, foot or Ghostty. In others, like the VS Code terminal panel, holding a key down relies on the key repeat.
- With `NO_COLOR` set, the UI draws with characters only.

### Sound and saves

The buzzer rings the terminal bell, once per sound.
SUPER-CHIP games that save a high score find it again the next time.
The scores are kept in `%APPDATA%\chip8-zig` on Windows, `~/Library/Application Support/chip8-zig` on macOS and `~/.local/share/chip8-zig` (or `$XDG_DATA_HOME/chip8-zig`) elsewhere.

### Quirks

Interpreters differ in a few details, called quirks, and a program behaves as intended only with the ones it was written for.
For a ROM of your own, `--quirks` picks a profile:

- `octo` (default): Octo's behaviour, which most programs of the last decade expect.
- `vip`: the original COSMAC VIP, for classic programs.
- `schip`: SUPER-CHIP as modern interpreters run it.
- `schip-legacy`: SUPER-CHIP 1.1 as it ran on the HP 48.

### Quick taps

As in Octo, a key counts only while it is down, so a game that looks at the keys every few frames, like Dino Run, can miss a quick tap.
`--hold-taps`, or T during a game, holds a tap until the program checks that key, for half a second at most.
The debugger's status line shows which way it is; in the browser, the Machine panel has the same option.

### Headless mode

`chip8 --headless path/to/rom.ch8` runs a ROM without the UI for a fixed number of instructions, then prints the final screen as text.

## Playing in the browser

The page is online at <https://silentyama.github.io/chip8-zig/>.
To run your own build, `zig build web` puts the page in `zig-out/web/`.
A page opened straight from disk cannot load its WebAssembly, so serve the folder, for example with `python3 -m http.server -d zig-out/web` (`py` instead of `python3` on Windows), and open <http://localhost:8000>.

The page has:

- the same eighteen cartridges, on a shelf per platform, and a slot to load any ROM from disk;
- the keyboard as in the terminal, or the keypad on the page;
- real sound, XO-CHIP's sound patterns included, with an on/off switch;
- the program's platform and resolution above the screen, and a light that comes on when a game saves its high score;
- a Machine panel to change a program's quirks and colours, and to hold quick taps (see [Quick taps](#quick-taps)), remembered per program;
- light and dark themes, and layouts for phones and tablets.

The cartridges are CC0 games from the [CHIP-8 Archive](https://johnearnest.github.io/chip8Archive/), listed in `src/cartridges/README.md`.
The archive has many more for all three platforms.

## Testing

`zig build test` runs the unit tests, plays every cartridge for ten seconds and checks the attract screen.
It also runs [Timendus' CHIP-8 test suite](https://github.com/Timendus/chip8-test-suite) and compares each final screen with a reference in `tests/screens/`.
The test ROMs are not in this repository: copy the `.ch8` files from the suite's `bin/` folder into `roms/test-suite/`, or those tests are skipped.

The suite covers ROMs 1 to 5 and 8: the logos, Corax+, flags, quirks on all three platforms and scrolling on SUPER-CHIP and XO-CHIP.
Every check passes.
The keypad and beep tests need a person at the keyboard.

After a change that should alter a final screen, `zig build test -Dupdate-screens` rewrites the references; review them with `git diff` before committing.

The page's JavaScript and CSS are checked with [Biome](https://biomejs.dev): run `npm install` once, then `npm run lint`, or `npm run format` to fix what it finds.

## Layout

- `src/core/` - the emulation core, with no dependency on a window, audio or the operating system.
- `src/desktop/` - the terminal frontend.
- `src/web/` - the browser frontend: the WebAssembly side in Zig, and the page.
- `src/cartridges/` - the built-in games, their list and the attract screen.
- `tests/` - the test ROM suite and its reference screens.
- `docs/` - the pictures in this README.

## References

- [Cowgod's Chip-8 Technical Reference](http://devernay.free.fr/hacks/chip8/C8TECH10.HTM) - the classic description of the instruction set, whose mnemonics the debugger uses.
- [Tobias V. Langhoff, Guide to making a CHIP-8 emulator](https://tobiasvl.github.io/blog/write-a-chip-8-emulator/) - the differences between interpreters, explained.
- [John Earnest, Mastering SuperChip](https://johnearnest.github.io/Octo/docs/SuperChip.html) - SUPER-CHIP's instructions in detail.
- [XO-CHIP specification](https://johnearnest.github.io/Octo/docs/XO-ChipSpecification.html) - the extension as Octo defines it.
- [Gulrak's CHIP-8 Variant Opcode Table](https://chip8.gulrak.net/) - the instructions of CHIP-8, SUPER-CHIP, XO-CHIP and their kin side by side.
- [Timendus' CHIP-8 test suite](https://github.com/Timendus/chip8-test-suite) - the test ROMs this emulator is checked against.

## License

chip8-zig is released under the MIT license: see `LICENSE`.
The work of others it includes, from libvaxis to the page's fonts and games, is listed with its licenses in `THIRD-PARTY-NOTICES.md`.
The reference screens in `tests/screens/` reproduce what Timendus' test ROMs draw, so they keep those ROMs' licenses (mostly GPL-3.0), as `tests/screens/README.md` explains.
