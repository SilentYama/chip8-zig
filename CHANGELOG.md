# Changelog

All notable changes to chip8-zig will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.0] - 2026-12-08

The first stable release: CHIP-8, SUPER-CHIP and XO-CHIP in the terminal and in the browser, with a debugger in the terminal.

### Added

- **Quick taps** - an option holds a quick key tap until the program checks the key, for games like Dino Run that look at the keys every few frames: `--hold-taps` or T in the terminal, the Machine panel in the browser; it is off by default, as in Octo.

## [0.13.0] - 2026-12-08

The terminal gains a debugger, to follow what a program does one instruction at a time.

### Added

- **Debugger** - Tab during a game shows the registers, the code at pc, the memory at I, the stack and the keypad around the screen, and marks the registers the last frame or step changed.
- **Pause and single step** - in the terminal P pauses a game and resumes it, N runs one instruction, pausing first, and a key pressed while paused counts when the game goes on.

### Changed

- **Speed in the status line** - the terminal names the speed as the page does, "Speed 15", leaving room for the pause key.

## [0.12.15] - 2026-12-08

### Fixed

- **Lines over the screen** - the faint lines over the page's screen come out even at display scales such as 125% and 150%, where some were drawn thicker, most of all while the screen had the keyboard focus.

## [0.12.14] - 2026-12-08

### Added

- **Live demo** - the browser page is online at https://silentyama.github.io/chip8-zig/, linked from the top of the README.

## [0.12.13] - 2026-12-07

### Changed

- **Saved settings in the browser** - the page keeps its theme, sound choice, high scores and Machine settings under keys of its own name, apart from other sites on the same address; what an earlier version saved is not found again.

## [0.12.12] - 2026-12-07

Internal maintenance only; no user-facing changes.

## [0.12.11] - 2026-12-07

### Changed

- **Documents** - the text of the README and of the other documents has been revised.

## [0.12.10] - 2026-12-07

### Changed

- **README** - shows the terminal UI too, in two screenshots from Windows Terminal: the attract screen and the cartridges.

## [0.12.9] - 2026-12-07

### Changed

- **Attract screen in a small terminal** - a terminal smaller than 130x36 shows the attract screen too, in a lores version drawn for it that asks to "PRESS A KEY", instead of going straight to the cartridges; resizing the window switches between the two.

### Fixed

- **Attract screen in Windows Terminal** - the attract screen no longer gives way to the cartridges as soon as it opens: the terminal's late answer to a question asked at startup read as a press of F3, and function keys no longer count as the key that goes on.

## [0.12.8] - 2026-12-07

### Changed

- **README** - opens with a picture of the browser page, in the light or the dark theme as GitHub shows it, says how to install Zig 0.17.1 on each system and where the program lands, and points to references for SUPER-CHIP and XO-CHIP.

## [0.12.7] - 2026-12-07

Internal maintenance only; no user-facing changes.

## [0.12.6] - 2026-12-07

### Changed

- **Platform names** - the README, the page's footer and the caption under its screen name CHIP-8, SUPER-CHIP and XO-CHIP where they meant all three, and the README tells how the project grew from a CHIP-8 emulator.
- **Invalid instructions** - a program that stops on a word that is no instruction now reads "is not a valid instruction", in the page and the terminal, instead of "is not a CHIP-8 instruction", which misled on the other platforms.

## [0.12.5] - 2026-12-07

### Changed

- **Default quirks in the terminal** - a ROM from disk now runs with Octo's quirks, as in the browser page, which most programs of the last decade expect; classic programs need `--quirks vip`, the default until now.

## [0.12.4] - 2026-12-07

### Added

- **Attract screen in the terminal** - `chip8` with no ROM opens on the browser page's attract screen, and any key goes on to the cartridges; a terminal too small to show it whole goes straight to them.

## [0.12.3] - 2026-12-07

### Changed

- **Hires in a small terminal** - a SUPER-CHIP or XO-CHIP game in hires plays in a terminal smaller than 130x36 too, at half size with a note on the frame, instead of asking for a larger terminal.

## [0.12.2] - 2026-12-07

### Fixed

- **Terminal with NO_COLOR** - the screen no longer stays blank when `NO_COLOR` is set: the terminal UI draws lit pixels as blocks in the terminal's own colours, and the cartridges as outlines.

## [0.12.1] - 2026-12-07

### Added

- **Cartridges in the terminal** - `chip8` with no ROM offers the browser page's eighteen games as cartridges on a page per platform, and plays the one picked at its speed, with its quirks and, on XO-CHIP, in its colours; Esc comes back to the cartridges.

## [0.12.0] - 2026-12-07

Internal maintenance only; no user-facing changes.

## [0.11.5] - 2026-12-07

### Fixed

- **Keys after switching window** - in a terminal on Linux or macOS, a key held down while another window takes the keyboard no longer stays held after coming back.
- **Programs too large** - a file from disk too large for the machine no longer changes the speed of the program that keeps running.

## [0.11.4] - 2026-12-07

### Added

- **Phone held sideways** - the screen fills the height beside the keypad, with Pause and Reset under it, and the menu gains the speed and the sound, which the console has no room for.

## [0.11.3] - 2026-12-07

Internal maintenance only; no user-facing changes.

## [0.11.2] - 2026-12-07

Internal maintenance only; no user-facing changes.

## [0.11.1] - 2026-12-07

### Added

- **Phone layout** - on a phone the console fills the screen, with taller keys and controls sized for fingers, and the button beside the name opens a full-screen menu with the load slot, the cartridges by platform, Machine and the theme.

## [0.11.0] - 2026-12-07

### Changed

- **Console on a tablet** - held upright, a tablet shows the keypad beside the screen instead of under it, so the whole console fits in the top half of the page.

## [0.10.2] - 2026-12-07

### Added

- **Machine settings** - the Machine button opens a panel over the page where the program in the slot gets a quirk profile or settings of its own and its own colours, kept for it in the browser; the program waits while the panel is open, and until there is a program the button says it waits for one.

### Fixed

- **Header links** - switching the theme no longer shifts the Cartridges and Machine links beside its button.

## [0.10.1] - 2026-12-07

### Added

- **SUPER-CHIP and XO-CHIP cartridges** - ten more games from the CHIP-8 Archive: Eaty The Alien, Black Rainbow, Rockto and Octopeg for SUPER-CHIP, and Civiliz8n, Into The GarlicScape, Super NeatBoy, Skyward and Flutter By for XO-CHIP, each XO-CHIP one in its own colours.

### Changed

- **Cartridge shelves** - the cartridges sit on a shelf for each platform, Snake among the SUPER-CHIP ones, and an XO-CHIP cartridge shows its four colours.
- **Loading from disk** - the load slot takes .sc8 and .xo8 files as well as .ch8.

## [0.10.0] - 2026-12-07

### Added

- **Platform on the bezel** - the page names the program's platform, CHIP-8, SUPER-CHIP or XO-CHIP, beside its resolution, as soon as the program runs its instructions.
- **Palette** - an XO-CHIP program shows its four colours under the screen.
- **Save light** - lights up for a moment when a program saves its high score.
- **Sound switch** - the speaker grill turns the sound off and on, lights up while the buzzer sounds, and the page remembers the choice.

## [0.9.5] - 2026-12-07

### Fixed

- **Sound in Safari** - the page resumes its sound when Safari has suspended it, after a switch of tab for one, instead of staying silent until a reload.
- **Browsers without sound** - the page runs programs silently in a browser without Web Audio, where cartridges and keys did not work at all.

## [0.9.4] - 2026-12-07

Internal maintenance only; no user-facing changes.

## [0.9.3] - 2026-12-07

Internal maintenance only; no user-facing changes.

## [0.9.2] - 2026-12-07

### Added

- **XO-CHIP sound** - programs load sound patterns and set their pitch (F002, FX3A), which the page plays; the terminal rings its bell for them, and programs with no pattern keep the plain tone.

## [0.9.1] - 2026-12-07

### Added

- **XO-CHIP colours** - programs draw on two planes in four colours (FN01), clear and scroll each plane on its own, and scroll up with 00DN; the terminal and the page show all four colours.

## [0.9.0] - 2026-12-07

### Added

- **XO-CHIP memory and loads** - programs have 64 KB of memory, reach all of it with F000 NNNN, and save or load a range of registers with 5XY2 and 5XY3.

### Changed

- **Program size** - the terminal and the page take ROMs of up to 65,024 bytes, the room XO-CHIP programs have.

## [0.8.0] - 2026-12-07

### Added

- **Attract screen** - until a cartridge is picked, the page's console runs a CHIP-8 program of its own: the emulator's name over rays, and "PICK A CARTRIDGE" blinking under it.

### Changed

- **Screen label** - the bezel reads 128×64 while a program uses SUPER-CHIP's hires mode, and 64×32 otherwise.

### Fixed

- **Screen lines in hires** - the faint lines over the page's screen fall between hires pixels instead of striping them unevenly.

## [0.7.3] - 2026-12-07

Internal maintenance only; no user-facing changes.

## [0.7.2] - 2026-12-07

### Added

- **Saved high scores** - SUPER-CHIP games keep their flag registers (FX75, FX85) between runs: the terminal in a file in the user's data folder, the page in the browser's storage.

### Fixed

- **Snake's game over** - Snake no longer stops when the snake dies, and keeps its record for the next game.

## [0.7.1] - 2026-12-07

### Added

- **SUPER-CHIP instructions** - programs can switch to the 128x64 hires mode, scroll the screen, draw 16x16 sprites, use the big font and end themselves with 00FD, in the terminal and in the page.
- **`--quirks schip-legacy`** - runs a ROM as SUPER-CHIP 1.1 did on HP 48 calculators, where `schip` follows modern interpreters.

## [0.7.0] - 2026-12-07

### Changed

- **Terminal screen** - with room for 130x36 cells the terminal draws the screen twice as large, and at the old size in a smaller terminal.

## [0.6.4] - 2026-12-07

### Changed

- **Text selection on the page** - quick clicks on the console, the keypad or the cartridges no longer select the text around them.

### Fixed

- **Keys in play** - while a program runs, Space, the arrows, Page Up and Down, Home and End no longer scroll the page away from the console.
- **Cartridge restarts** - Space or Enter after clicking a cartridge or a console button no longer presses it again, so the game no longer restarts or pauses by itself.

## [0.6.3] - 2026-12-07

### Added

- **License files with the terminal program** - `zig build` installs the license and the third-party notices in `zig-out/share/doc/chip8/`, next to the program.

### Changed

- **Links on the page** - the license links and the CHIP-8 Archive link open in a new tab, so a running program is not lost.

### Fixed

- **Third-party notices in the browser** - the copyright sign of the Unicode license no longer shows as "Â©" when the page is served without a charset, as Python's `http.server` does.
- **Footer links** - the license links in the page's footer match the sentence beside them instead of the header's pixel lettering.
- **README** - 0NNN is listed again as the one instruction not supported, and `--quirks schip` is described as SUPER-CHIP's behaviour for CHIP-8 programs, without SUPER-CHIP's own instructions.
- **Test screen licenses** - the reference screens in `tests/screens/` state that they keep the licenses of the test ROMs they reproduce, GPL-3.0 and MIT for Corax+, instead of falling under the project's MIT license.

## [0.6.2] - 2026-12-07

### Added

- **License** - chip8-zig is released under the MIT license, and `THIRD-PARTY-NOTICES.md` lists the work of others it includes with their licenses; the browser page links both.

### Changed

- **README** - opens with the terminal UI, the project's main way to play, and a short list of what the emulator offers.

## [0.6.1] - 2026-12-07

### Changed

- **Browser cartridges** - Snake, the classic game with food and no walls, replaces Snek, and Fuse, a take on Pipe Dream, replaces Piper, whose aim was hard to make out.

## [0.6.0] - 2026-12-07

Programs now run with the behaviour of the interpreter they were written for.

### Added

- **Quirk profiles** - `--quirks vip|octo|schip` runs a ROM as the COSMAC VIP, Octo or SUPER-CHIP would; `vip` stays the default.

### Changed

- **COSMAC VIP display wait** - the default profile draws at most one sprite per frame, as the VIP did, which slows games that draw a lot; `--quirks octo` lifts the limit.
- **Programs loaded in the browser** - files from disk run with Octo's behaviour, which most games in the CHIP-8 Archive expect.

### Fixed

- **Browser cartridges** - each game runs with the behaviour its CHIP-8 Archive entry declares, which gives Spacejam! its shaped tunnel and Outlaw its top wall.

## [0.5.2] - 2026-12-07

### Added

- **Cartridges** - the browser page offers nine CC0 games from the CHIP-8 Archive, each starting at its recommended speed with its controls in the status line.
- **Where to find games** - the page and the README point to the CHIP-8 Archive for more programs.

## [0.5.1] - 2026-12-07

### Added

- **Light and dark themes** - the browser page follows the system setting, and its theme button switches theme without interrupting the program.
- **Pause and Run** - the browser page can pause a program and resume it.

### Changed

- **Browser page look** - the page is now a pixel-art console, with programs loaded from a cartridge area below it.

## [0.5.0] - 2026-12-07

CHIP-8 programs now run in the browser too.

### Added

- **Browser version** - `zig build web` builds a page that runs a program loaded from disk, with keyboard and on-screen keypad input, speed control and the buzzer as a real tone.

## [0.4.1] - 2026-12-07

Internal maintenance only; no user-facing changes.

## [0.4.0] - 2026-12-07

Internal maintenance only; no user-facing changes.

## [0.3.2] - 2026-12-07

### Added

- **Buzzer** - the terminal bell rings when a program starts a sound.

## [0.3.1] - 2026-12-06

### Added

- **Keypad** - the CHIP-8 keys sit on 1234/QWER/ASDF/ZXCV and stay held until released, so games can be played.

### Changed

- **Status line** - the speed and the controls now sit on separate lines, so neither breaks in the middle.

## [0.3.0] - 2026-12-06

ROMs now run live in the terminal.

### Added

- **Terminal UI** - `chip8 <rom>` shows the screen inside the terminal at 60 frames per second, two pixels per character cell.
- **Speed control** - `-` and `+` change the number of instructions run per frame, shown in the status line.

### Changed

- **Headless runner** - the text dump of the final screen moved behind `--headless`.

## [0.2.4] - 2026-12-06

### Added

- **Complete instruction set** - the emulator runs CXNN, EX9E, EXA1 and FX07-FX65, so every original CHIP-8 instruction except 0NNN now works.
- **COSMAC VIP key wait and register dumps** - FX0A waits for the key to be released, and FX55 and FX65 leave I just past the last register.

## [0.2.3] - 2026-12-06

### Added

- **Arithmetic and logic** - the emulator runs 8XY0-8XY7 and 8XYE the way the COSMAC VIP did: the shifts read VY, and OR, AND and XOR clear VF.

## [0.2.2] - 2026-12-06

Internal maintenance only; no user-facing changes.

## [0.2.1] - 2026-12-06

### Added

- **Jumps and subroutines** - the emulator runs 2NNN, 00EE, 3XNN, 4XNN, 5XY0, 9XY0 and BNNN.

### Changed

- **Stop messages** - the runner says why a program stopped: an unimplemented or invalid instruction, a full or empty stack, or a call into COSMAC VIP machine code.

## [0.2.0] - 2026-12-06

### Added

- **First instructions** - the emulator runs 00E0, 1NNN, 6XNN, 7XNN, ANNN and DXYN, enough to draw the IBM logo and CHIP-8 logo test ROMs.

## [0.1.1] - 2026-12-06

Internal maintenance only; no user-facing changes.

## [0.1.0] - 2026-12-06

First scaffold: the emulator builds and loads a ROM, but does not execute instructions yet.

### Added

- **ROM runner** - `chip8 <rom>` loads a ROM, runs it up to the first instruction the emulator does not support yet, reports that instruction and prints the screen as text.
