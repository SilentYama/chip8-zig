# Roadmap

`chip8-zig` - an emulator in Zig for CHIP-8, SUPER-CHIP and XO-CHIP, with a terminal frontend and a browser demo.

This is a **to-do list**, not a phase log.
Open work sits on top, ordered by what to do next; shipped work is compressed into the Done archive at the bottom (newest first).
Each item appears in exactly one place, and items are referenced by name, not number.

Status: `[ ]` to do · `[~]` in progress · `[x]` done (then swept to the archive).

## To do  (top = next)

- [~] REPO - **README and repo page** - what a visitor of the repository sees first: pictures, how to build on each system, the live demo.
  - [x] Picture of the browser page, in the theme GitHub shows; how to install Zig 0.17.1 on each system.
  - [x] Pictures of the terminal UI: the attract screen and the cartridges.
  - [ ] Link to the live demo, once it is on GitHub Pages.
  - [ ] GitHub description and topics.
- [ ] REPO - **Publication** - the repository goes public once the browser demo works locally.
  - [x] Check of the history for anything not meant to be public.
  - [ ] Public GitHub repository.
  - [ ] CI: GitHub Actions running `zig build test` with the test ROMs on every push.
  - [ ] Browser demo deployed to GitHub Pages.
- [ ] TOOLS - **Debugger panels** - registers, stack, memory and disassembly next to the screen in the terminal UI, with pause and single step.

## Done  (archive - one line per shipped milestone, newest first; detail in `CHANGELOG.md` + git)

- [x] **Wording past CHIP-8** - the README, the page and the messages name CHIP-8, SUPER-CHIP and XO-CHIP where they mean all three; the name chip8-zig stays, and the README tells how the project began as a CHIP-8 emulator. *(v0.12.6)*
- [x] **Cartridges in the terminal** - `chip8` with no ROM opens on the attract screen and offers the page's eighteen cartridges, from one list for both frontends, on a page per platform, also with `NO_COLOR` and in a default-sized window; files run with Octo's quirks, as in the page. *(v0.12.5)*
- [x] **Phone and tablet layout** - the keypad beside the screen on an upright tablet; on a phone the console alone with a full-screen menu for the cartridges, Machine and the theme, and held sideways the screen beside the keypad. *(v0.11.4)*
- [x] **SUPER-CHIP and XO-CHIP in the page** - the bezel names the platform the program runs, with Save light, sound switch and palette; cartridge shelves by platform with ten more archive games; the Machine panel for each program's quirks and colours. *(v0.10.2)*
- [x] **XO-CHIP** - 64 KB of memory with long loads and register ranges, two bit planes in four colours, sound patterns played by the page, checked by the quirks and scrolling test ROMs. *(v0.9.4)*
- [x] **Attract screen** - a hires CHIP-8 program built in Zig runs in the page until a cartridge is picked: the name over rays and a blinking "PICK A CARTRIDGE". *(v0.8.0)*
- [x] **SUPER-CHIP** - 128x64 screen with lores as 2x2 blocks, the SUPER-CHIP instructions in modern and legacy flavours, flags kept by both frontends, checked by the quirks and scrolling test ROMs. *(v0.7.3)*
- [x] **Browser build** - wasm32 core in a pixel-console page with light and dark themes and nine CC0 cartridges with their archive quirks, tried locally. *(v0.6.1)*
- [x] **Quirks** - six quirk settings with COSMAC VIP, Octo and SUPER-CHIP profiles; `--quirks` in the terminal, archive quirks for the cartridges. *(v0.6.0)*
- [x] **Test ROM suite** - Timendus' ROMs 1-5 run headlessly in `zig build test`, each final screen compared with a text reference. *(v0.4.0)*
- [x] **Terminal UI** - libvaxis frontend: half-block screen, 60 Hz loop with adjustable speed, keypad with key releases, terminal bell. *(v0.3.2)*
- [x] **Instruction set** - the 35 original opcodes, following the COSMAC VIP where interpreters differ. *(v0.2.4)*
- [x] **Project scaffold** - build, core module with machine state and decoding, headless runner, tests. *(v0.1.0)*
