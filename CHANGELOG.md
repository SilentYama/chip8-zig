# Changelog

All notable changes to chip8-zig will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.2.0] - 2026-12-06

### Added

- **First instructions** - the emulator runs 00E0, 1NNN, 6XNN, 7XNN, ANNN and DXYN, enough to draw the IBM logo and CHIP-8 logo test ROMs.

## [0.1.1] - 2026-12-06

Internal maintenance only; no user-facing changes.

## [0.1.0] - 2026-12-06

First scaffold: the emulator builds and loads a ROM, but does not execute instructions yet.

### Added

- **ROM runner** - `chip8 <rom>` loads a ROM, runs it up to the first instruction the emulator does not support yet, reports that instruction and prints the screen as text.
