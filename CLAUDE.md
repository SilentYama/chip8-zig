# CLAUDE.md

chip8-zig is a CHIP-8 emulator in Zig: a clean core, tests against known test ROMs, a terminal frontend and a browser demo.
The open work is in `ROADMAP.md`.

## Toolchain

- Zig 0.17.1, pinned in `build.zig.zon` (`minimum_zig_version`) and in `README.md`: bump both together.
- Zig breaks its standard library and build APIs between releases, so check an API in the installed std (`zig env` prints `std_dir`) before writing it from memory.
- `zig build`, `zig build run -- <rom>`, `zig build test`; `zig fmt --check src tests build.zig build.zig.zon` must pass.
- `zig build check` only type-checks, without emitting a binary; ZLS runs it on every save to show compiler errors in the editor, so keep every compiled artifact under it.
- `.vscode/` holds the build tasks, an F5 debug configuration and the test debugger setting; on Windows the Visual Studio debugger (`cppvsdbg`) reads the PDB files Zig emits.

## Architecture

- `src/core/` is the module `chip8`, the machine alone: it never allocates and never touches files, clocks or OS randomness. The frontend passes in the ROM bytes, the PRNG seed, the key states, the saved SUPER-CHIP flags and the 60 Hz timer tick, and saves the flags when `flags_saved` says FX75 changed them; keeping it that way is what lets one core serve the desktop, wasm32 and deterministic tests. The screen is SUPER-CHIP's 128x64 in hires pixels, and lores draws each of its 64x32 pixels as a 2x2 block; where a frontend or a text dump wants 64x32, it reads the lores picture when `Machine.fitsLores` says nothing is lost.
- `src/desktop/` is the native frontend: a terminal UI on libvaxis (`tui.zig`), chosen over a graphical window because the terminal is the screen and libvaxis reports key releases (Windows console events, kitty keyboard protocol), which CHIP-8's held-key checks need. `--headless` runs a ROM without the UI and prints the final screen as text, for checks from a script; it leaves the flags alone, which the UI keeps in a file per ROM in the user's data folder (`FlagStore.zig`).
- libvaxis has no release for Zig 0.17, so `build.zig.zon` pins a commit of its main branch; read its API in the copy the build unpacks to `zig-pkg/vaxis-*/src/`, not from memory, since it changes between commits.
- `src/web/` is the browser frontend on the same core: `main.zig` builds to a wasm32 module with no `main` that keeps one machine in static memory and exports the functions the page calls, and `index.html`, `main.js` and `style.css` are the page, plain JavaScript with no build step. `zig build web` installs both into `zig-out/web/`, served locally with `py -m http.server -d zig-out/web`; the status codes `runFrame` returns are mirrored in `main.js`, so change them together. The page keeps each program's flags in `localStorage`, keyed by the ROM's length and FNV-1a hash.
- The page's cartridges are CC0 ROMs from the CHIP-8 Archive in `src/web/cartridges/`, unmodified, with a README naming source and authors; `CARTRIDGES` in `main.js` lists them with the archive's recommended speed, the keys each ROM reads, found by scanning the ROM for EX9E/EXA1 since the archive's own how-to texts are not always right, and the quirk options of the archive entry that differ from Octo's defaults. Only programs that keep to CHIP-8's 64x32 screen belong there, as the console's "64x32 mono" label says: CHIP-8 programs, and SUPER-CHIP ones like Snake that use only its flags.
- The page has a light and a dark theme: CSS variables under `:root` and `:root[data-theme="dark"]`, with `data-theme` set by an inline script in `index.html` before the first paint and changed in place by the theme button, so a running program never reloads. The fonts in `src/web/fonts/` are OFL and are shipped unmodified, since Press Start 2P has a Reserved Font Name that a converted or subset copy could not keep.
- Behaviour that differs between CHIP-8 interpreters (the quirks) goes behind an explicit setting, never hard-coded to one interpreter: `Quirks` in `src/core/quirks.zig`, ten settings with the `cosmac_vip`, `octo`, `superchip` and `superchip_legacy` profiles, given to `Machine.init`; the last four settings are where SUPER-CHIP 1.1 on the HP 48 differs from modern SUPER-CHIP, as Gulrak's opcode table (chip8.gulrak.net) and Timendus' test suite describe it. It is packed into 16 bits so the browser page can pass it as a number; `QUIRK_BITS` in `src/web/main.js` mirrors the field order, so change them together.
- Tests live next to the code in `test` blocks; `zig build test` runs those of the core, whose `src/core/root.zig` references every file, and those of the desktop files that `src/desktop/main.zig` lists in its `test` block.
- `zig build test` also runs the test ROM suite (`tests/rom_suite.zig`): Timendus' ROMs 1-5 on the core, each final screen compared with a text reference in `tests/screens/`, skipped when `roms/test-suite/` is missing. `-Dupdate-screens` rewrites the references; a new reference is only right once its screen has been checked by eye. The references reproduce what the ROMs draw, so they keep the ROMs' licenses (GPL-3.0, MIT for Corax+), not the project's: a new one gets its line in `tests/screens/README.md`.
- The project is MIT (`LICENSE`); any third-party work that gets compiled in or shipped, a new dependency, font or cartridge, gets its entry in `THIRD-PARTY-NOTICES.md`, which `zig build` installs with the terminal program in `zig-out/share/doc/chip8/` and `zig build web` copies next to the page, with a UTF-8 byte order mark so a server that sends no charset still shows it right.
- ROMs are third-party files and stay out of git in `roms/`: Timendus' chip8-test-suite (GPL-3.0) in `roms/test-suite/`, games in `roms/games/`. Programs from the CHIP-8 Archive (`JohnEarnest/chip8Archive`) are CC0, so those may ship with the browser demo.

## Style

- Zig naming: `TitleCase` for types and for files that are a struct (`Machine.zig`), `camelCase` for functions, `snake_case` for fields, variables, constants and namespace files (`font.zig`).
- `//!` at the top of every file says what it is for; `///` on every public declaration.
