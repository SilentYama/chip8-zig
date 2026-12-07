# Reference screens

Each `.txt` file here is the screen a ROM of [Timendus' CHIP-8 test suite](https://github.com/Timendus/chip8-test-suite) ends on in this emulator, one character per pixel: `#` for a lit pixel, `.` for a dark one, and for XO-CHIP's other two colours `+`, a pixel lit on the second plane alone, and `@`, one lit on both.
`zig build test` compares the final screens with these files, and `zig build test -Dupdate-screens` rewrites them.

## License

The screens reproduce what the ROMs draw, from the suite's logos to the glyphs of its result pages, so they keep the licenses of those ROMs instead of this project's MIT license:

- `1-chip8-logo.txt`, `4-flags.txt` and the screens of the quirks and scrolling tests (`5-quirks-*.txt`, `8-scrolling-*.txt`) - Timendus' own tests, under the suite's GNU General Public License v3.0, whose text is in `GPL-3.0.txt`.
- `2-ibm-logo.txt` - the classic IBM logo program, whose author is unknown, as the suite re-implements it, under the same GPL-3.0.
- `3-corax+.txt` - Timendus' adaptation of [corax89's chip8-test-rom](https://github.com/corax89/chip8-test-rom), under the MIT license its source states:

```
MIT License

Copyright (c) 2019 corax89, 2023,2024 Timendus

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
