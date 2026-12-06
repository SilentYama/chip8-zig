# Roadmap

`chip8-zig` - a CHIP-8 emulator in Zig, with a desktop frontend and a browser demo.

This is a **to-do list**, not a phase log.
Open work sits on top, ordered by what to do next; shipped work is compressed into the Done archive at the bottom (newest first).
Each item appears in exactly one place, and items are referenced by name, not number.

Status: `[ ]` to do · `[~]` in progress · `[x]` done (then swept to the archive).

## To do  (top = next)

- [ ] CORE - **Instruction set** - the 35 original opcodes, a few groups at a time.
  - [ ] The six opcodes of the IBM logo ROM (00E0, 1NNN, 6XNN, 7XNN, ANNN, DXYN): the first ROM that draws something.
  - [ ] Flow control and subroutines (2NNN, 00EE, 3XNN, 4XNN, 5XY0, 9XY0, BNNN).
  - [ ] Arithmetic and logic (8XY0-8XYE) with the VF flag rules.
  - [ ] Timers, keypad, random, BCD and memory (CXNN, EX9E, EXA1, FX07-FX65).
- [ ] TESTS - **Test ROM suite** - run Timendus' chip8-test-suite headlessly and compare each final screen with a reference image.
- [ ] TESTS - **CI** - GitHub Actions running `zig build test` and the test ROMs on every push.
- [ ] DESKTOP - **SDL3 window** - scaled screen, keyboard mapped to the keypad, 60 Hz timers, buzzer sound.
- [ ] CORE - **Quirks** - per-interpreter behaviour behind a setting, with profiles for the COSMAC VIP, SUPER-CHIP and modern CHIP-8.
- [ ] WEB - **Browser build** - wasm32 target with a canvas frontend, published on GitHub Pages as a live demo.
- [ ] TOOLS - **Debugger** - registers, stack, memory view, disassembly, pause and single step.
- [ ] REPO - **README showcase** - GIF at the top, link to the live demo, GitHub topics.
- [ ] CORE - **SUPER-CHIP and XO-CHIP** - the 128x64 mode, scrolling and the XO-CHIP extensions.

## Done  (archive - one line per shipped milestone, newest first; detail in `CHANGELOG.md` + git)

- [x] **Project scaffold** - build, core module with machine state and decoding, headless runner, tests. *(v0.1.0)*
