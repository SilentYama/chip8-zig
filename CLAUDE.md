# CLAUDE.md

chip8-zig is a CHIP-8 emulator in Zig, meant to be a small, finished public repo: a clean core, tests against known test ROMs, a desktop frontend and a browser demo.
The open work is in `ROADMAP.md`.

## Toolchain

- Zig 0.17.1, pinned in `build.zig.zon` (`minimum_zig_version`) and in `README.md`: bump both together.
- Zig breaks its standard library and build APIs between releases, so check an API in the installed std (`zig env` prints `std_dir`) before writing it from memory.
- `zig build`, `zig build run -- <rom>`, `zig build test`; `zig fmt --check src build.zig build.zig.zon` must pass.
- `zig build check` only type-checks, without emitting a binary; ZLS runs it on every save to show compiler errors in the editor, so keep every compiled artifact under it.
- `.vscode/` holds the build tasks, an F5 debug configuration and the test debugger setting; on Windows the Visual Studio debugger (`cppvsdbg`) reads the PDB files Zig emits.

## Architecture

- `src/core/` is the module `chip8`, the machine alone: it never allocates and never touches files, clocks or OS randomness. The frontend passes in the ROM bytes, the PRNG seed, the key states and the 60 Hz timer tick; keeping it that way is what lets one core serve the desktop, wasm32 and deterministic tests.
- `src/desktop/` is the native frontend, today a headless runner that prints the screen as text; SDL3 is the planned window, input and audio layer.
- Behaviour that differs between CHIP-8 interpreters (the quirks) goes behind an explicit setting, never hard-coded to one interpreter.
- Tests live next to the code in `test` blocks; `src/core/root.zig` references every file so `zig build test` reaches them all.

## Style

- Zig naming: `TitleCase` for types and for files that are a struct (`Machine.zig`), `camelCase` for functions, `snake_case` for fields, variables, constants and namespace files (`font.zig`).
- `//!` at the top of every file says what it is for; `///` on every public declaration.
