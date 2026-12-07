# Roadmap

`chip8-zig` - a CHIP-8 emulator in Zig, with a terminal frontend and a browser demo.

This is a **to-do list**, not a phase log.
Open work sits on top, ordered by what to do next; shipped work is compressed into the Done archive at the bottom (newest first).
Each item appears in exactly one place, and items are referenced by name, not number.

Status: `[ ]` to do · `[~]` in progress · `[x]` done (then swept to the archive).

## To do  (top = next)

- [~] TERMINAL - **Cartridges in the terminal** - `chip8` with no ROM shows the attract screen, then the eighteen cartridges on a page per platform, each started with its speed and archive quirks, so the terminal needs no ROM or option to play.
  - [x] One cartridge list, in `src/cartridges/`, for the page and the terminal.
  - [x] Cartridge picker in the terminal UI, back to it with Esc.
  - [ ] Monochrome drawing under `NO_COLOR`: lit pixels as block characters and tiles with an outline, since without colours the screen shows nothing.
  - [ ] Hires in a terminal smaller than 130x36, scaled down to lores, so the hires games play in a default-sized window.
  - [ ] Attract screen in the terminal before the picker.
  - [ ] Files from disk run with Octo's quirks, as in the page.
- [ ] REPO - **Wording past CHIP-8** - once XO-CHIP runs, check the texts that still speak of CHIP-8 alone; the name chip8-zig stays, and the README says the project began as a CHIP-8 emulator.
- [ ] REPO - **Publication** - the repository goes public once the browser demo works locally.
  - [ ] Public GitHub repository, after a check of the history for anything not meant to be public.
  - [ ] CI: GitHub Actions running `zig build test` with the test ROMs on every push.
  - [ ] Browser demo deployed to GitHub Pages.
- [ ] TOOLS - **Debugger panels** - registers, stack, memory and disassembly next to the screen in the terminal UI, with pause and single step.
- [ ] REPO - **README and repo page** - GIF at the top, link to the live demo, GitHub topics.

## Done  (archive - one line per shipped milestone, newest first; detail in `CHANGELOG.md` + git)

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
