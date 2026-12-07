# Roadmap

`chip8-zig` - a CHIP-8 emulator in Zig, with a terminal frontend and a browser demo.

This is a **to-do list**, not a phase log.
Open work sits on top, ordered by what to do next; shipped work is compressed into the Done archive at the bottom (newest first).
Each item appears in exactly one place, and items are referenced by name, not number.

Status: `[ ]` to do · `[~]` in progress · `[x]` done (then swept to the archive).

## To do  (top = next)

- [~] WEB - **Browser build** - wasm32 core with a canvas page, working locally before anything is published.
  - [x] Core built for wasm32, with exports for loading a ROM, running a frame, the keys and the screen.
  - [x] Canvas page with the keypad on the keyboard and a 60 Hz loop, a ROM loaded from disk, served from a local static server.
  - [x] CC0 games from the CHIP-8 Archive to pick from.
  - [ ] Cartridges reviewed with their quirks; Snek and Piper replaced by clearer games.
- [ ] REPO - **Publication** - the repository goes public once the browser demo works locally.
  - [ ] Public GitHub repository, after a check of the history for anything not meant to be public.
  - [ ] CI: GitHub Actions running `zig build test` with the test ROMs on every push.
  - [ ] Browser demo deployed to GitHub Pages.
- [ ] TOOLS - **Debugger panels** - registers, stack, memory and disassembly next to the screen in the terminal UI, with pause and single step.
- [ ] REPO - **README and repo page** - GIF at the top, link to the live demo, GitHub topics.
- [ ] CORE - **SUPER-CHIP and XO-CHIP** - the 128x64 mode, scrolling and the XO-CHIP extensions, checked by the quirks test ROM on those two platforms.

## Done  (archive - one line per shipped milestone, newest first; detail in `CHANGELOG.md` + git)

- [x] **Quirks** - six quirk settings with COSMAC VIP, Octo and SUPER-CHIP profiles; `--quirks` in the terminal, archive quirks for the cartridges. *(v0.6.0)*
- [x] **Test ROM suite** - Timendus' ROMs 1-5 run headlessly in `zig build test`, each final screen compared with a text reference. *(v0.4.0)*
- [x] **Terminal UI** - libvaxis frontend: half-block screen, 60 Hz loop with adjustable speed, keypad with key releases, terminal bell. *(v0.3.2)*
- [x] **Instruction set** - the 35 original opcodes, following the COSMAC VIP where interpreters differ. *(v0.2.4)*
- [x] **Project scaffold** - build, core module with machine state and decoding, headless runner, tests. *(v0.1.0)*
