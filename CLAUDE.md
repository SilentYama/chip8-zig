# CLAUDE.md

chip8-zig is an emulator in Zig for CHIP-8, SUPER-CHIP and XO-CHIP: one core (`src/core/`), a terminal UI (`src/desktop/`) and a browser page (`src/web/`).
The open work is in `docs/roadmap.md`.

## Commands

- `zig build`, `zig build run [-- rom.ch8]`, `zig build test`, `zig build web`.
- Before a commit, `zig fmt --check src tests build.zig build.zig.zon` and `npm run lint` must pass; `npm run format` fixes what Biome finds in the page's JavaScript, CSS and JSON.
- `zig build check` only type-checks. ZLS runs it on every save, so every compiled artifact must stay under it.
- Serve the page with `py -m http.server -d zig-out/web`: opened as a file, it cannot load its WebAssembly.
- `zig build test -Dupdate-screens` rewrites the reference screens in `tests/screens/`; check each new one by eye before committing it.
- CI (`.github/workflows/ci.yml`) runs the tests on Linux, Windows and macOS with Timendus' suite at the commit in `TEST_SUITE_COMMIT`, the version the references match: a new version of the suite means new references.
- `.github/workflows/pages.yml` publishes the page, built in ReleaseSafe, on GitHub Pages at every push to main; the page lives under `/chip8-zig/`, so its paths stay relative.

## Toolchain

- Zig 0.17.1, pinned in `build.zig.zon` (`minimum_zig_version`) and in `README.md`: bump both together.
- Zig's standard library and build APIs change between releases: check an API in the installed std (`zig env` prints `std_dir`) before writing it from memory.
- libvaxis has no release for Zig 0.17 and is pinned to a commit: read its API in `zig-pkg/vaxis-*/src/`, not from memory.

## Rules

- The core never allocates and never touches files, clocks or OS randomness: the frontends pass in the ROM, the seed, the keys, the saved flags and the 60 Hz tick.
- Behaviour that differs between interpreters goes behind a setting of `Quirks` (`src/core/quirks.zig`), never hard-coded to one interpreter.
- A text that means all three platforms names them; "CHIP-8" alone means the original.
- Change these pairs together:
  - the field order of `Quirks` and `QUIRK_BITS` in `src/web/main.js`;
  - the `Status` codes of `runFrame` in `src/web/main.zig` and `STOP_REASONS` in `main.js`;
  - the profiles of `profileQuirks` in `main.zig` and `PROFILES` in `main.js`;
  - `chip8.Platform` and `PLATFORMS` in `main.js`.
- The hires attract screen in `src/cartridges/attract.zig` is the page's: a change to the drawing code must leave its ROM byte for byte as it was, unless the page is meant to change.
- `ray_sectors` in that file stays a comptime_int, so the rays' angle is rounded to f64 once; computed in f64 it moves a column of pixels.

## Gotchas

- The page names a program's platform from the instructions it runs, not from a scan of the ROM, which finds instruction-like words in data and is wrong for half of the CHIP-8 Archive.
- In Windows Terminal the late answer to libvaxis's startup cursor query arrives as F3, so the attract screen ignores F1 to F35.
- libvaxis drops every colour under `NO_COLOR`, which would blank the half-block screen; the terminal UI then draws with characters alone (`monochrome`).
- The test ROM suite runs SUPER-CHIP at 30 instructions per frame: at 11 the quirks test misreads its legacy display wait.
- Safari suspends the page's audio, which the page resumes on the next key or click; without Web Audio the program runs silent.
- The lines over the page's screen are drawn on a canvas at device resolution (`drawScanlines`): as a CSS gradient, the browser rounded them unevenly at display scales like 125% and 150%.
- Every Pages site of the account shares one origin, so the page's localStorage keys start with `chip8-zig:` (`storageKey` in `main.js`); the theme script in `index.html` writes its key out in full.

## Cartridges

- The cartridges are CC0 games from the CHIP-8 Archive in `src/cartridges/`, listed once in `root.zig` for both frontends; `zig build web` writes the list as `cartridges.json` for the page.
- A cartridge's keys come from scanning its ROM for EX9E and EXA1, or from its Octo source in the archive: the archive's descriptions seldom give them.
- A new cartridge joins only if it plays on the core with its quirks, as the module's test checks, and needs no archive option the frontends lack, such as a rotated screen.

## Licenses

- ROMs stay out of git, in `roms/`; Timendus' test suite (GPL-3.0) goes in `roms/test-suite/`, and the ROM tests skip when it is missing.
- The reference screens in `tests/screens/` keep the test ROMs' licenses (GPL-3.0, MIT for Corax+): a new one gets its line in `tests/screens/README.md`.
- Third-party work that is compiled in or shipped, such as a dependency, a font or a cartridge, gets its entry in `THIRD-PARTY-NOTICES.md`.
- The fonts in `src/web/fonts/` ship unmodified: Press Start 2P has a Reserved Font Name.

## Style

- Zig naming: `TitleCase` for types and for files that are a struct (`Machine.zig`), `camelCase` for functions, `snake_case` for fields, variables, constants and namespace files (`font.zig`).
- `//!` at the top of every file says what it is for; `///` on every public declaration.
