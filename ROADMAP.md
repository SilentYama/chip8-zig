# Roadmap

`chip8-zig` - an emulator in Zig for CHIP-8, SUPER-CHIP and XO-CHIP, with a terminal frontend and a browser demo.

This is a **to-do list**, not a phase log.
Open work sits on top, ordered by what to do next; shipped work is compressed into the Done archive at the bottom (newest first).
Each item appears in exactly one place, and items are referenced by name, not number.

Status: `[ ]` to do · `[~]` in progress · `[x]` done (then swept to the archive).

## To do  (top = next)

- [ ] INPUT - **Taps held until read** - an option, off by default as in Octo, that keeps a short key tap held until the program has checked that key, so games that look at the keys every few frames, like Dino Run, do not miss it.
  - [ ] The core notes which keys the program reads and holds a released key until then, for at most half a second.
  - [ ] The option in the page's Machine window, kept per program.
  - [ ] In the terminal: a command-line flag and a key during a game.

## Done  (archive - one line per shipped milestone, newest first; detail in `CHANGELOG.md` + git)

- [x] **Debugger panels** - registers, code at pc, memory at I, stack and keypad around the terminal's screen, with pause and single step, on a disassembler in the core. *(v0.13.0)*
- [x] **Publication** - public repository, CI on Linux, Windows and macOS, the page on GitHub Pages. *(v0.12.14)*
- [x] **README and repo page** - pictures of the page and the terminal, builds per system, description, topics and the live demo link. *(v0.12.14)*
- [x] **Wording past CHIP-8** - texts that mean all three platforms name them; the name chip8-zig stays. *(v0.12.6)*
- [x] **Cartridges in the terminal** - `chip8` with no ROM opens on the attract screen, then offers the page's eighteen cartridges; files run with Octo's quirks. *(v0.12.5)*
- [x] **Phone and tablet layout** - the keypad beside the screen on an upright tablet; on a phone the console alone with a full-screen menu for the cartridges, Machine and the theme, and held sideways the screen beside the keypad. *(v0.11.4)*
- [x] **SUPER-CHIP and XO-CHIP in the page** - platform on the bezel, Save light, sound switch, palette, shelves by platform with ten more games, and the Machine panel. *(v0.10.2)*
- [x] **XO-CHIP** - 64 KB of memory with long loads and register ranges, two bit planes in four colours, sound patterns played by the page, checked by the quirks and scrolling test ROMs. *(v0.9.4)*
- [x] **Attract screen** - a SUPER-CHIP program built in Zig runs in the page until a cartridge is picked: the name over rays and a blinking "PICK A CARTRIDGE". *(v0.8.0)*
- [x] **SUPER-CHIP** - 128x64 screen with lores as 2x2 blocks, the SUPER-CHIP instructions in modern and legacy flavours, flags kept by both frontends, checked by the quirks and scrolling test ROMs. *(v0.7.3)*
- [x] **Browser build** - wasm32 core in a pixel-console page with light and dark themes and nine CC0 cartridges with their archive quirks, tried locally. *(v0.6.1)*
- [x] **Quirks** - six quirk settings with COSMAC VIP, Octo and SUPER-CHIP profiles; `--quirks` in the terminal, archive quirks for the cartridges. *(v0.6.0)*
- [x] **Test ROM suite** - Timendus' ROMs 1-5 run headlessly in `zig build test`, each final screen compared with a text reference. *(v0.4.0)*
- [x] **Terminal UI** - libvaxis frontend: half-block screen, 60 Hz loop with adjustable speed, keypad with key releases, terminal bell. *(v0.3.2)*
- [x] **Instruction set** - the 35 original opcodes, following the COSMAC VIP where interpreters differ. *(v0.2.4)*
- [x] **Project scaffold** - build, core module with machine state and decoding, headless runner, tests. *(v0.1.0)*
