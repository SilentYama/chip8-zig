# Cartridges

The programs the browser page and the terminal program offer as cartridges, unmodified copies from the [CHIP-8 Archive](https://github.com/JohnEarnest/chip8Archive) (`roms/` folder, commit `761e3ff`), which places everything it holds under [Creative Commons 0](https://creativecommons.org/publicdomain/zero/1.0/).

| File | Title | Authors | Platform |
|---|---|---|---|
| `br8kout.ch8` | Br8kout | SharpenedSpoon | CHIP-8 |
| `superpong.ch8` | Super Pong | offstatic | CHIP-8 |
| `flightrunner.ch8` | Flight Runner | TodPunk | CHIP-8 |
| `dinorun.ch8` | Dino Run | Andrezinrc | CHIP-8 |
| `spacejam.ch8` | Spacejam! | WilliamDonnelly | CHIP-8 |
| `fuse.ch8` | Fuse | JohnEarnest | CHIP-8 |
| `outlaw.ch8` | Outlaw | JohnEarnest | CHIP-8 |
| `danm8ku.ch8` | Danm8ku | buffi | CHIP-8 |
| `snake.ch8` | Snake | TimoTriisa | SUPER-CHIP |
| `eaty.ch8` | Eaty The Alien | JohnEarnest | SUPER-CHIP |
| `blackrainbow.ch8` | Black Rainbow | JohnEarnest | SUPER-CHIP |
| `rockto.ch8` | Rockto | SupSuper | SUPER-CHIP |
| `octopeg.ch8` | Octopeg | Chromatophore | SUPER-CHIP |
| `civiliz8n.ch8` | Civiliz8n | tann | XO-CHIP |
| `garlicscape.ch8` | Into The GarlicScape | JohnEarnest | XO-CHIP |
| `superneatboy.ch8` | Super NeatBoy | JohnEarnest | XO-CHIP |
| `skyward.ch8` | Skyward | tann and JackieKircher | XO-CHIP |
| `flutterby.ch8` | Flutter By | TomRintjema | XO-CHIP |

The platform is the one the archive files each program under, and the frontends put it on that shelf.
The list in `root.zig` gives each one its title, authors, platform, the speed the archive recommends, the keys it reads, the quirks its archive entry declares and, for XO-CHIP, the colours it gives.
The terminal program compiles the ROMs in, and `zig build web` copies them beside the page, with that list as `cartridges.json`.

`root.zig` and `attract.zig`, the attract screen both frontends show until a cartridge is picked, are this project's own code, under its MIT license.
