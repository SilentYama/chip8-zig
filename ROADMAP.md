# Roadmap

`chip8-zig` - a CHIP-8 emulator in Zig, with a terminal frontend and a browser demo.

This is a **to-do list**, not a phase log.
Open work sits on top, ordered by what to do next; shipped work is compressed into the Done archive at the bottom (newest first).
Each item appears in exactly one place, and items are referenced by name, not number.

Status: `[ ]` to do · `[~]` in progress · `[x]` done (then swept to the archive).

## To do  (top = next)

- [~] CORE - **XO-CHIP** - 64 KB of memory, two planes in four colours and pattern audio.
  - [x] 64 KB of memory, long load (F000 NNNN) and the skips over it, register ranges (5XY2, 5XY3), 16 flags.
  - [x] Plane select (FN01) and four-colour drawing, scrolling per plane.
  - [ ] Pattern audio (F002, FX3A): sampled tone in the page, the bell in the terminal.
  - [ ] Quirks and scrolling test ROMs on XO-CHIP in `zig build test`.
- [ ] WEB - **SUPER-CHIP and XO-CHIP in the page** - the console, cartridges and settings of the mockups.
  - [ ] Platform label, SAVE light, sound toggle on the grill, palette under the screen.
  - [ ] Cartridge shelves by platform, with SUPER-CHIP and XO-CHIP programs from the archive.
  - [ ] MACHINE dialog over the page, with platform detection for programs from disk.
- [ ] REPO - **Wording past CHIP-8** - once XO-CHIP runs, check the texts that still speak of CHIP-8 alone; the name chip8-zig stays, and the README says the project began as a CHIP-8 emulator.
- [ ] REPO - **Publication** - the repository goes public once the browser demo works locally.
  - [ ] Public GitHub repository, after a check of the history for anything not meant to be public.
  - [ ] CI: GitHub Actions running `zig build test` with the test ROMs on every push.
  - [ ] Browser demo deployed to GitHub Pages.
- [ ] TOOLS - **Debugger panels** - registers, stack, memory and disassembly next to the screen in the terminal UI, with pause and single step.
- [ ] REPO - **README and repo page** - GIF at the top, link to the live demo, GitHub topics.

## Done  (archive - one line per shipped milestone, newest first; detail in `CHANGELOG.md` + git)

- [x] **Attract screen** - a hires CHIP-8 program built in Zig runs in the page until a cartridge is picked: the name over rays and a blinking "PICK A CARTRIDGE". *(v0.8.0)*
- [x] **SUPER-CHIP** - 128x64 screen with lores as 2x2 blocks, the SUPER-CHIP instructions in modern and legacy flavours, flags kept by both frontends, checked by the quirks and scrolling test ROMs. *(v0.7.3)*
- [x] **Browser build** - wasm32 core in a pixel-console page with light and dark themes and nine CC0 cartridges with their archive quirks, tried locally. *(v0.6.1)*
- [x] **Quirks** - six quirk settings with COSMAC VIP, Octo and SUPER-CHIP profiles; `--quirks` in the terminal, archive quirks for the cartridges. *(v0.6.0)*
- [x] **Test ROM suite** - Timendus' ROMs 1-5 run headlessly in `zig build test`, each final screen compared with a text reference. *(v0.4.0)*
- [x] **Terminal UI** - libvaxis frontend: half-block screen, 60 Hz loop with adjustable speed, keypad with key releases, terminal bell. *(v0.3.2)*
- [x] **Instruction set** - the 35 original opcodes, following the COSMAC VIP where interpreters differ. *(v0.2.4)*
- [x] **Project scaffold** - build, core module with machine state and decoding, headless runner, tests. *(v0.1.0)*
