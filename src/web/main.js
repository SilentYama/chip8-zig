// Browser frontend of chip8-zig, the page side: loads chip8.wasm, runs the
// machine at 60 frames per second, showing the attract screen until a program
// is picked, draws its screen on the canvas, shows the program's platform and
// colours on the bezel, passes in keys from the keyboard and the on-screen
// keypad, sounds the buzzer unless the grill turns it off, and switches
// between the light and dark themes.

/** One 60 Hz frame, the rate of the CHIP-8 timers. */
const FRAME_MS = 1000 / 60;
/** How far the frame loop may fall behind (a busy tab, a breakpoint) before it gives up catching up. */
const MAX_LAG_MS = 250;
/** Instructions per frame at the start, the same as the terminal UI. */
const DEFAULT_SPEED = 11;
const MIN_SPEED = 1;
const MAX_SPEED = 1000;
/** How long the Save light stays on after the program saves its flags. */
const SAVE_LIGHT_MS = 1000;

/**
 * The keypad, row by row in the COSMAC VIP's layout, with the keyboard key at
 * the same position on the left block of the keyboard. Keys are matched by
 * `KeyboardEvent.code`, the physical key, so the grid stays in place on any
 * keyboard layout.
 */
const KEYPAD = [
    { key: 0x1, code: "Digit1", label: "1" },
    { key: 0x2, code: "Digit2", label: "2" },
    { key: 0x3, code: "Digit3", label: "3" },
    { key: 0xc, code: "Digit4", label: "4" },
    { key: 0x4, code: "KeyQ", label: "Q" },
    { key: 0x5, code: "KeyW", label: "W" },
    { key: 0x6, code: "KeyE", label: "E" },
    { key: 0xd, code: "KeyR", label: "R" },
    { key: 0x7, code: "KeyA", label: "A" },
    { key: 0x8, code: "KeyS", label: "S" },
    { key: 0x9, code: "KeyD", label: "D" },
    { key: 0xe, code: "KeyF", label: "F" },
    { key: 0xa, code: "KeyZ", label: "Z" },
    { key: 0x0, code: "KeyX", label: "X" },
    { key: 0xb, code: "KeyC", label: "C" },
    { key: 0xf, code: "KeyV", label: "V" },
];

/**
 * The quirk settings as the core packs them into one number, a bit each
 * (see `Quirks` in src/core/quirks.zig, whose field order sets the bits).
 */
const QUIRK_BITS = {
    vfReset: 1 << 0,
    memoryIncrementsI: 1 << 1,
    displayWait: 1 << 2,
    wrapSprites: 1 << 3,
    shiftReadsVy: 1 << 4,
    jumpWithVx: 1 << 5,
    halfPixelScroll: 1 << 6,
    modeSwitchClears: 1 << 7,
    hiresVfCountsRows: 1 << 8,
    loresDxy0_8x16: 1 << 9,
};

/** What each quirk setting does, as the Machine panel lists them, in the order of QUIRK_BITS. */
const QUIRK_LABELS = {
    vfReset: "OR, AND and XOR reset VF",
    memoryIncrementsI: "FX55 and FX65 move I",
    displayWait: "Drawing waits a frame in lores",
    wrapSprites: "Sprites wrap at the edges",
    shiftReadsVy: "Shifts read VY",
    jumpWithVx: "BNNN jumps with VX",
    halfPixelScroll: "Scrolls by half a pixel in lores",
    modeSwitchClears: "Mode switches clear the screen",
    hiresVfCountsRows: "VF counts rows in hires",
    loresDxy0_8x16: "DXY0 is 8×16 in lores",
};

/**
 * The core's quirk profiles, as the Machine panel offers them, in the order
 * `chip8.profileQuirks` numbers them (see src/web/main.zig), which gives each
 * one's settings. `about` says what each is for, under the list.
 */
const PROFILES = [
    { name: "Octo", about: "Octo's defaults, which most of the CHIP-8 Archive's games expect." },
    { name: "COSMAC VIP", about: "The original interpreter, for classic CHIP-8 programs." },
    { name: "SUPER-CHIP", about: "SUPER-CHIP as modern interpreters run it." },
    { name: "SUPER-CHIP 1.1 (HP 48)", about: "SUPER-CHIP as it ran on HP 48 calculators." },
];

/** What the Custom choice of the Machine panel's behaviour list stands for. */
const CUSTOM_ABOUT = "Settings of your own, ticked below.";

/**
 * The quirk bits for a program from the options of its CHIP-8 Archive entry,
 * which name Octo's settings. An option the entry leaves out is false, Octo's
 * default. Some of Octo's flags mean the opposite of the core's settings:
 * `clipQuirks: true` cuts sprites off at the edges, `loadStoreQuirks: true`
 * leaves I alone, and `shiftQuirks: true` shifts VX in place.
 */
function archiveQuirks(options = {}) {
    // Octo has no settings for the ways SUPER-CHIP on the HP 48 differs, and
    // runs every program like a modern SUPER-CHIP, which clears the screen on
    // a mode switch.
    let bits = QUIRK_BITS.modeSwitchClears;
    if (options.logicQuirks) bits |= QUIRK_BITS.vfReset;
    if (!options.loadStoreQuirks) bits |= QUIRK_BITS.memoryIncrementsI;
    if (options.vBlankQuirks) bits |= QUIRK_BITS.displayWait;
    if (!options.clipQuirks) bits |= QUIRK_BITS.wrapSprites;
    if (!options.shiftQuirks) bits |= QUIRK_BITS.shiftReadsVy;
    if (options.jumpQuirks) bits |= QUIRK_BITS.jumpWithVx;
    return bits;
}

/**
 * Octo's defaults, for files loaded from disk: most programs of the CHIP-8
 * Archive, where the page sends people for more games, expect them.
 */
const OCTO_QUIRKS = archiveQuirks();

/**
 * The platforms, oldest first, numbered as `chip8.platform()` returns them
 * (see src/web/main.zig): each adds instructions to the one before. A
 * cartridge names its own by `key`; the bezel shows the newer of that and the
 * newest whose instructions the program has run, so a file from disk shows
 * its platform as soon as it uses it.
 */
const PLATFORMS = [
    { key: "chip8", name: "CHIP-8" },
    { key: "superchip", name: "SUPER-CHIP" },
    { key: "xochip", name: "XO-CHIP" },
];
/** The index in PLATFORMS of XO-CHIP, the platform with four colours. */
const XO_CHIP = 2;

/**
 * The cartridges on the page: CC0 games from the CHIP-8 Archive, copied into
 * cartridges/ (see the README there), each on the shelf of its platform.
 * `platform` is the archive's, a key of PLATFORMS, and CHIP-8 when left out.
 * `speed` is the instructions per frame the archive recommends for each;
 * `keys` names the keyboard keys the game reads, as found in the ROM itself
 * or in its Octo source in the archive, with W A S D for keypad 5 7 8 9 and
 * E for 6, the layout these Octo games are made for. `archive` holds the
 * quirk options of the game's archive entry that differ from Octo's
 * defaults. An XO-CHIP cartridge's `colors` are its archive entry's, as
 * #rrggbb: the background, the first plane, the second plane and both.
 */
const CARTRIDGES = [
    {
        file: "br8kout.ch8",
        title: "Br8kout",
        authors: "SharpenedSpoon",
        speed: 7,
        keys: "A and D move the paddle.",
        archive: {},
    },
    {
        file: "superpong.ch8",
        title: "Super Pong",
        authors: "offstatic",
        speed: 30,
        keys: "W A S D move, E is the action key.",
        archive: {},
    },
    {
        file: "flightrunner.ch8",
        title: "Flight Runner",
        authors: "TodPunk",
        speed: 15,
        keys: "W A S D steer.",
        archive: {},
    },
    {
        file: "dinorun.ch8",
        title: "Dino Run",
        authors: "Andrezinrc",
        speed: 15,
        keys: "W jumps.",
        archive: { logicQuirks: true, clipQuirks: true, vBlankQuirks: true },
    },
    {
        file: "spacejam.ch8",
        title: "Spacejam!",
        authors: "WilliamDonnelly",
        speed: 100,
        keys: "Any key starts, then W A S D fly the ship.",
        archive: {},
    },
    {
        file: "fuse.ch8",
        title: "Fuse",
        authors: "JohnEarnest",
        speed: 15,
        keys: "Any key starts, then W A S D move and E lays the next piece of the fuse.",
        archive: {},
    },
    {
        file: "outlaw.ch8",
        title: "Outlaw",
        authors: "JohnEarnest",
        speed: 15,
        keys: "W A S D move, E fires.",
        archive: {},
    },
    // The archive recommends 1000, at which the bullets are hard to follow.
    {
        file: "danm8ku.ch8",
        title: "Danm8ku",
        authors: "buffi",
        speed: 500,
        keys: "Any key starts, then W A S D dodge the bullets.",
        archive: {},
    },

    {
        file: "snake.ch8",
        title: "Snake",
        authors: "TimoTriisa",
        platform: "superchip",
        speed: 15,
        keys: "W A S D start and steer. There are no walls: the snake comes back on the other side.",
        archive: {},
    },
    {
        file: "eaty.ch8",
        title: "Eaty The Alien",
        authors: "JohnEarnest",
        platform: "superchip",
        speed: 200,
        keys: "W A S D move, E stretches Eaty's neck.",
        archive: {},
    },
    {
        file: "blackrainbow.ch8",
        title: "Black Rainbow",
        authors: "JohnEarnest",
        platform: "superchip",
        speed: 20,
        keys: "W A S D move, X pauses.",
        archive: {},
    },
    {
        file: "rockto.ch8",
        title: "Rockto",
        authors: "SupSuper",
        platform: "superchip",
        speed: 15,
        keys: "W A S D dig, 1 restarts the level.",
        archive: {},
    },
    {
        file: "octopeg.ch8",
        title: "Octopeg",
        authors: "Chromatophore",
        platform: "superchip",
        speed: 200,
        keys: "W A S D aim, E fires, Q frees a ball that is stuck.",
        archive: {},
    },

    {
        file: "civiliz8n.ch8",
        title: "Civiliz8n",
        authors: "tann",
        platform: "xochip",
        speed: 100,
        keys: "1 to 4 pick a game, then 1 2 3 choose a tile and Q W E A S D place it; R plays again.",
        colors: ["#141421", "#754d27", "#738c3a", "#e2cb8a"],
        archive: {},
    },
    {
        file: "garlicscape.ch8",
        title: "Into The GarlicScape",
        authors: "JohnEarnest",
        platform: "xochip",
        speed: 1000,
        keys: "W A S D move, E carries on.",
        colors: ["#001000", "#e0ffff", "#7fffd4", "#7fffd4"],
        archive: {},
    },
    {
        file: "superneatboy.ch8",
        title: "Super NeatBoy",
        authors: "JohnEarnest",
        platform: "xochip",
        speed: 1000,
        keys: "A and D run, E jumps.",
        colors: ["#100010", "#e6e6fa", "#ff1493", "#ff1493"],
        archive: { clipQuirks: true },
    },
    {
        file: "skyward.ch8",
        title: "Skyward",
        authors: "tann and JackieKircher",
        platform: "xochip",
        speed: 1000,
        keys: "1 starts, then A and D move, W jumps and jumps again in the air, S throws a spear.",
        colors: ["#121212", "#4b636f", "#af2d3d", "#af2d3d"],
        archive: { loadStoreQuirks: true },
    },
    {
        file: "flutterby.ch8",
        title: "Flutter By",
        authors: "TomRintjema",
        platform: "xochip",
        speed: 7,
        keys: "W and S fly up and down.",
        colors: ["#0f380f", "#9bbc0f", "#8bac0f", "#306230"],
        archive: {},
    },
];

/** Shell colours for the cartridges, taken in turn: the mockup's palette. */
const CARTRIDGE_COLORS = ["#3f88c5", "#f2c14e", "#4c9f70", "#9b5de5", "#e4572e"];

/** Why the machine stopped, by the status `runFrame` returns (see src/web/main.zig). */
const STOP_REASONS = {
    1: "is not a CHIP-8 instruction",
    2: "calls COSMAC VIP machine code, which an emulator cannot run",
    3: "calls a subroutine, but the stack is full",
    4: "returns from a subroutine, but none was called",
    5: "ends the program",
};

/** Keys the browser scrolls the page with. While a program plays and has the keyboard, they do nothing. */
const SCROLL_KEYS = new Set([
    " ",
    "ArrowUp",
    "ArrowDown",
    "ArrowLeft",
    "ArrowRight",
    "PageUp",
    "PageDown",
    "Home",
    "End",
]);

const root = document.documentElement;
const canvas = document.getElementById("screen");
/** The focusable box around the canvas: the element that holds the keyboard while a program plays. */
const screenArea = document.getElementById("screen-area");
const keypadElement = document.getElementById("keypad");
const fileInput = document.getElementById("rom-file");
const runButton = document.getElementById("run");
const resetButton = document.getElementById("reset");
const speedOutput = document.getElementById("speed");
const slotElement = document.getElementById("slot");
const powerElement = document.getElementById("power");
const saveElement = document.getElementById("save");
const screenLabelElement = document.getElementById("screen-label");
const paletteElement = document.getElementById("palette");
const soundButton = document.getElementById("sound");
const soundStateElement = document.getElementById("sound-state");
const grillElement = document.getElementById("grill");
const statusElement = document.getElementById("status");
const themeButton = document.getElementById("theme-toggle");
const machineButton = document.getElementById("machine-button");
const machineTip = document.getElementById("machine-tip");
const machineDialog = document.getElementById("machine-dialog");
const machineForElement = document.getElementById("machine-for");
const machinePlatformElement = document.getElementById("machine-platform");
const behaviourSelect = document.getElementById("behaviour");
const behaviourAboutElement = document.getElementById("behaviour-about");
const quirkList = document.getElementById("quirk-list");
const behaviourNote = document.getElementById("behaviour-note");
const colourInputs = [...machineDialog.querySelectorAll("input[type=color]")];
const menuButton = document.getElementById("menu-button");
const menuDialog = document.getElementById("menu-dialog");
const menuShelves = document.getElementById("menu-shelves");
const menuFileInput = document.getElementById("menu-rom-file");
const menuMachine = document.getElementById("menu-machine");
const menuMachineNote = document.getElementById("menu-machine-note");
const menuThemeName = document.getElementById("menu-theme-name");
const menuSpeedOutput = document.getElementById("menu-speed");
const menuSoundButton = document.getElementById("menu-sound");
const menuSoundState = document.getElementById("menu-sound-state");
const consoleElement = document.querySelector(".console");

/** The cartridges' buttons, in the order of CARTRIDGES. */
const cartridgeButtons = [];

/** The keypad's buttons, by keypad key. */
const keyButtons = new Map();
/** Keypad keys by keyboard code. */
const keysByCode = new Map(KEYPAD.map((entry) => [entry.code, entry.key]));

let chip8 = null;
let speed = DEFAULT_SPEED;
/** The loaded program, kept for Reset. */
let program = null;
/** Whether frames run: false before a program is loaded, while paused, and after the machine stops. */
let running = false;
/** Whether the machine stopped at a failing instruction, which Run cannot resume. */
let stopped = false;
/** Whether the attract screen runs: from the start until a program is loaded. */
let attracting = false;
/** The buzzer's audio graph, made on the first key press or click (see `startAudio`). */
let audio = null;
/** Whether the audio graph could not be made: the browser has no Web Audio, and programs run silent. */
let audioUnavailable = false;
/** Whether the buzzer may be heard, as the grill switches it; kept in the browser like the theme. */
let soundOn = true;

const context = canvas.getContext("2d");
const image = context.createImageData(canvas.width, canvas.height);
/**
 * The screen's four colours as [r, g, b], by a pixel's colour number (its
 * first plane's bit plus twice its second's), read from the console's CSS
 * (see `readPalette`).
 */
let palette = [
    [0, 0, 0],
    [0, 0, 0],
    [0, 0, 0],
    [0, 0, 0],
];

buildKeypad();
wireTheme();
wireSound();
wireMachineTip();
showSpeed();
start();

async function start() {
    try {
        // Instantiated from bytes rather than streamed, so it works whatever
        // content type the local server gives .wasm files.
        const response = await fetch("chip8.wasm");
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        const { instance } = await WebAssembly.instantiate(await response.arrayBuffer());
        chip8 = instance.exports;
    } catch (error) {
        setStatus(
            `The emulator could not start: chip8.wasm did not load (${error.message}). ` +
                "Open this page through a web server, not as a file.",
        );
        fileInput.disabled = true;
        return;
    }
    wireControls();
    buildCartridges();
    wireMenu();
    wireMachine();
    // The console shows its attract screen, its own CHIP-8 program, until a
    // cartridge is picked; it is running, so the power light is on.
    chip8.loadAttract();
    attracting = true;
    powerElement.toggleAttribute("data-on", true);
    requestAnimationFrame(frameLoop);
}

/**
 * Puts a cartridge for each entry of CARTRIDGES on the shelf of its platform,
 * after the load slot on the CHIP-8 shelf. The shell colours start over on
 * each shelf, so every shelf opens with the same ones.
 */
function buildCartridges() {
    const onShelf = new Map();
    for (const cartridge of CARTRIDGES) {
        const platform = PLATFORMS[declaredPlatform(cartridge)].key;
        const index = onShelf.get(platform) ?? 0;
        onShelf.set(platform, index + 1);

        const button = document.createElement("button");
        button.type = "button";
        button.className = "cartridge";
        button.style.setProperty("--cartridge", CARTRIDGE_COLORS[index % CARTRIDGE_COLORS.length]);
        button.setAttribute("aria-pressed", "false");
        button.setAttribute("aria-label", `${cartridge.title}, by ${cartridge.authors}`);

        const lip = document.createElement("span");
        lip.className = "cartridge-lip";
        const body = document.createElement("span");
        body.className = "cartridge-body";
        const label = document.createElement("span");
        label.className = "cartridge-label";
        label.textContent = cartridge.title;
        const foot = document.createElement("span");
        foot.className = "cartridge-foot";
        foot.setAttribute("aria-hidden", "true");
        const dots = document.createElement("span");
        dots.className = "cartridge-dots";
        dots.append(...Array.from({ length: 3 }, () => document.createElement("span")));
        foot.append(dots);
        if (cartridge.colors) {
            const swatches = document.createElement("span");
            swatches.className = "cartridge-palette";
            for (const color of cartridge.colors) {
                const swatch = document.createElement("span");
                swatch.style.background = color;
                swatches.append(swatch);
            }
            foot.append(swatches);
        }
        body.append(label, foot);
        button.append(lip, body);

        button.addEventListener("click", () => insertCartridge(cartridge));
        cartridgeButtons.push(button);
        document.querySelector(`.cartridge-grid[data-platform="${platform}"]`).append(button);
    }
}

async function insertCartridge(cartridge) {
    startAudio();
    let bytes;
    try {
        const response = await fetch(`cartridges/${cartridge.file}`);
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        bytes = new Uint8Array(await response.arrayBuffer());
    } catch (error) {
        setStatus(`${cartridge.title} did not load (${error.message}).`);
        return;
    }
    if (!loadProgram(cartridge.title, bytes, cartridge)) return;
    speed = cartridge.speed;
    showSpeed();
    // On a narrow screen the console may be scrolled away above the cartridges.
    const smooth = !matchMedia("(prefers-reduced-motion: reduce)").matches;
    consoleElement.scrollIntoView({ block: "nearest", behavior: smooth ? "smooth" : "auto" });
}

function buildKeypad() {
    for (const { key, label } of KEYPAD) {
        const hex = key.toString(16).toUpperCase();
        const button = document.createElement("button");
        button.type = "button";
        button.className = key >= 0xa ? "key key-letter" : "key";
        // The keyboard does the same job, so the keypad stays out of the tab order.
        button.tabIndex = -1;
        button.setAttribute("aria-label", `Key ${hex}, keyboard ${label}`);
        button.append(hex);
        const hint = document.createElement("kbd");
        hint.textContent = label;
        button.append(hint);

        button.addEventListener("pointerdown", (event) => {
            // Keep receiving this pointer's events even if it slides off the key.
            button.setPointerCapture(event.pointerId);
            setKey(key, true);
            startAudio();
        });
        for (const type of ["pointerup", "pointercancel", "lostpointercapture"]) {
            button.addEventListener(type, () => setKey(key, false));
        }
        keyButtons.set(key, button);
        keypadElement.append(button);
    }
}

/**
 * The theme lives in the `data-theme` attribute of the root element, which
 * the script in index.html sets before the first paint. Changing it restyles
 * the page in place: nothing reloads, and a running program carries on.
 */
function wireTheme() {
    const systemDark = matchMedia("(prefers-color-scheme: dark)");
    themeButton.addEventListener("click", switchTheme);
    // Without a choice of their own, visitors follow the system setting as it changes.
    systemDark.addEventListener("change", () => {
        let saved = null;
        try {
            saved = localStorage.getItem("theme");
        } catch {}
        if (saved) return;
        root.dataset.theme = systemDark.matches ? "dark" : "light";
        showTheme();
    });
    showTheme();
}

/** Switches to the other theme and keeps the choice, from the header's button or the menu's. */
function switchTheme() {
    const theme = root.dataset.theme === "dark" ? "light" : "dark";
    root.dataset.theme = theme;
    try {
        localStorage.setItem("theme", theme);
    } catch {
        // Storage can be off; the choice then lasts until the page closes.
    }
    showTheme();
}

function showTheme() {
    const label = root.dataset.theme === "dark" ? "Light theme" : "Dark theme";
    themeButton.textContent = label;
    menuThemeName.textContent = label;
    readPalette();
}

/**
 * Puts the screen in a cartridge's four `colors`, or back in the console's
 * own when there are none: as the console's --palette-N variables, which the
 * screen's background and the swatches under it read, and the canvas through
 * `readPalette`.
 */
function applyPalette(colors) {
    for (let i = 0; i < 4; i++) {
        if (colors) {
            consoleElement.style.setProperty(`--palette-${i}`, colors[i]);
        } else {
            consoleElement.style.removeProperty(`--palette-${i}`);
        }
    }
    readPalette();
}

/** Reads the screen's four colours for the canvas from the console's CSS. */
function readPalette() {
    const style = getComputedStyle(consoleElement);
    palette = [0, 1, 2, 3].map((i) => hexToRgb(style.getPropertyValue(`--palette-${i}`)));
}

/**
 * The speaker grill switches the sound on and off. Off silences the buzzer
 * and leaves the program running; the choice is kept in the browser, like
 * the theme.
 */
function wireSound() {
    try {
        soundOn = localStorage.getItem("sound") !== "off";
    } catch {}
    soundButton.addEventListener("click", switchSound);
    showSound();
}

/** Switches the sound off or on and keeps the choice, from the grill or the menu. */
function switchSound() {
    soundOn = !soundOn;
    try {
        localStorage.setItem("sound", soundOn ? "on" : "off");
    } catch {
        // Storage can be off; the choice then lasts until the page closes.
    }
    showSound();
    // A click is an interaction, the moment browsers let a page start or resume its audio.
    startAudio();
}

function showSound() {
    soundButton.setAttribute("aria-pressed", String(soundOn));
    soundStateElement.textContent = soundOn ? "Sound on" : "Sound off";
    menuSoundButton.setAttribute("aria-pressed", String(soundOn));
    menuSoundState.textContent = soundOn ? "On" : "Off";
}

/** "#rrggbb" to [r, g, b]. */
function hexToRgb(hex) {
    const value = Number.parseInt(hex.trim().slice(1), 16);
    return [(value >> 16) & 0xff, (value >> 8) & 0xff, value & 0xff];
}

/** [r, g, b] to "#rrggbb". */
function rgbToHex(rgb) {
    return `#${rgb.map((value) => value.toString(16).padStart(2, "0")).join("")}`;
}

/** Starts the file chosen in `input`, the page's load slot or the menu's. */
async function loadChosenFile(input) {
    const file = input.files[0];
    if (!file) return;
    startAudio();
    // A cartridge's recommended speed belongs to that game, so a file from
    // disk starts again from the default. A file refused as too large leaves
    // the running program at its own speed. The program has not run yet: its
    // first frame comes with the next animation frame.
    if (loadProgram(file.name, new Uint8Array(await file.arrayBuffer()))) {
        speed = DEFAULT_SPEED;
        showSpeed();
    }
    // Let the same file be chosen again later.
    input.value = "";
}

function wireControls() {
    fileInput.addEventListener("change", () => loadChosenFile(fileInput));

    runButton.addEventListener("click", () => setRunning(!running));
    resetButton.addEventListener("click", () => {
        if (program) loadProgram(program.name, program.bytes, program.cartridge);
    });
    document.getElementById("slower").addEventListener("click", () => changeSpeed(-1));
    document.getElementById("faster").addEventListener("click", () => changeSpeed(1));

    window.addEventListener("keydown", (event) => {
        // With the Machine panel or the menu open, keys belong to their controls.
        if (event.ctrlKey || event.altKey || event.metaKey || machineDialog.open || menuDialog.open) return;
        const key = keysByCode.get(event.code);
        if (key !== undefined) {
            event.preventDefault();
            // A held key repeats keydown; it is already down.
            if (!event.repeat) setKey(key, true);
            startAudio();
        } else if (event.key === "-") {
            changeSpeed(-1);
        } else if (event.key === "+" || event.key === "=") {
            changeSpeed(1);
        } else if (running && SCROLL_KEYS.has(event.key) && programHasKeyboard()) {
            // A stray Space or arrow in play must not scroll the console away.
            event.preventDefault();
        }
    });
    // A button clicked with the pointer keeps the focus, so Space or Enter
    // would press it again: restart the cartridge, pause the program. The
    // focus goes back to the screen instead. A button pressed from the
    // keyboard (detail 0) keeps it, so keyboard users stay where they are.
    // The Machine panel and the menu keep the focus on their own buttons until they close.
    document.addEventListener("click", (event) => {
        if (program && event.detail > 0 && event.target.closest("button") && !machineDialog.open && !menuDialog.open)
            focusScreen();
    });
    window.addEventListener("keyup", (event) => {
        const key = keysByCode.get(event.code);
        if (key !== undefined) setKey(key, false);
    });
    // Keys released while another window has focus never send keyup here.
    window.addEventListener("blur", () => {
        for (const { key } of KEYPAD) setKey(key, false);
    });
}

/**
 * Starts `bytes` as the program in the slot. `cartridge` is the entry of
 * CARTRIDGES it came from, or null for a file loaded from disk. The program
 * runs with the machine settings saved for it in the Machine panel, and
 * otherwise with its archive entry's, or Octo's for a file from disk.
 * Returns false, with the program in the slot left running, for one too
 * large for the machine's memory.
 */
function loadProgram(name, bytes, cartridge = null) {
    const capacity = chip8.romBufferSize();
    if (bytes.length > capacity) {
        setStatus(`${name} is ${bytes.length} bytes, more than the ${capacity} bytes a program can have.`);
        return false;
    }
    const id = programId(bytes);
    const settings = loadMachineSettings(id);
    const defaultQuirks = cartridge ? archiveQuirks(cartridge.archive) : OCTO_QUIRKS;
    const quirks = settings.quirks ?? defaultQuirks;
    new Uint8Array(chip8.memory.buffer, chip8.romBuffer(), capacity).set(bytes);
    const seed = crypto.getRandomValues(new Uint32Array(1))[0];
    chip8.load(bytes.length, seed, quirks);
    // Keys held now stay held in the new machine.
    for (const [key, button] of keyButtons) chip8.setKey(key, button.hasAttribute("data-held"));

    attracting = false;
    program = { name, bytes, cartridge, id, platform: declaredPlatform(cartridge), quirks, defaultQuirks, settings };
    applyPalette(settings.colors ?? cartridge?.colors);
    restoreFlags();
    // The Machine button now has a program to set up, and its tooltip nothing to say.
    machineButton.removeAttribute("aria-disabled");
    machineButton.removeAttribute("aria-describedby");
    hideMachineTip();
    slotElement.textContent = name;
    CARTRIDGES.forEach((entry, index) => {
        cartridgeButtons[index].setAttribute("aria-pressed", String(entry === cartridge));
    });
    stopped = false;
    resetButton.disabled = false;
    setRunning(true);
    focusScreen();
    return true;
}

/**
 * What identifies a program in localStorage: its length and an FNV-1a hash of
 * its bytes, so a game finds its flags and its machine settings again,
 * whatever its file is called. They are kept under `flags-` and `machine-`
 * followed by it.
 */
function programId(bytes) {
    let hash = 0x811c9dc5;
    for (const byte of bytes) hash = Math.imul(hash ^ byte, 0x01000193) >>> 0;
    return `${bytes.length}-${hash.toString(16).padStart(8, "0")}`;
}

/**
 * The machine settings saved for program `id` in the Machine panel: `quirks`,
 * packed like QUIRK_BITS, and `colors`, four #rrggbb. Either is left out
 * while the program keeps its default; anything else stored there is
 * ignored, so a damaged entry falls back to the defaults.
 */
function loadMachineSettings(id) {
    let saved = null;
    try {
        saved = JSON.parse(localStorage.getItem(`machine-${id}`));
    } catch {}
    const settings = {};
    if (Number.isInteger(saved?.quirks)) settings.quirks = saved.quirks & 0x3ff;
    if (
        Array.isArray(saved?.colors) &&
        saved.colors.length === 4 &&
        saved.colors.every((c) => /^#[0-9a-f]{6}$/i.test(c))
    ) {
        settings.colors = saved.colors;
    }
    return settings;
}

/** Saves the program's machine settings, or forgets them once both are back to the defaults. */
function saveMachineSettings() {
    try {
        if (Object.keys(program.settings).length === 0) {
            localStorage.removeItem(`machine-${program.id}`);
        } else {
            localStorage.setItem(`machine-${program.id}`, JSON.stringify(program.settings));
        }
    } catch {
        // Storage can be off; the settings then last until the page closes.
    }
}

/** The profiles' packed settings, read from the core once it has loaded (see `wireMachine`). */
let profileBits = [];
/** Whether the program ran when the Machine panel opened, so that closing it resumes the program. */
let resumeAfterMachine = false;
/** Whether the Machine panel is closing to restart the program with its settings. */
let restartAfterMachine = false;

/**
 * The Machine panel: the behaviour and the colours of the program in the
 * slot, saved for it as they change. New colours show at once; a new
 * behaviour needs a fresh machine, which Restart with these starts, or the
 * program's next start. The program pauses while the panel is open, a modal
 * dialog that Escape closes and that keeps the page behind it out of reach.
 */
function wireMachine() {
    profileBits = PROFILES.map((_, index) => chip8.profileQuirks(index));
    for (const [index, { name }] of PROFILES.entries()) behaviourSelect.add(new Option(name, String(index)));
    behaviourSelect.add(new Option("Custom", "custom"));
    for (const [quirk, text] of Object.entries(QUIRK_LABELS)) {
        const label = document.createElement("label");
        const box = document.createElement("input");
        box.type = "checkbox";
        box.dataset.quirk = quirk;
        label.append(box, text);
        quirkList.append(label);
    }

    machineButton.addEventListener("click", openMachine);
    behaviourSelect.addEventListener("change", () => {
        if (behaviourSelect.value === "custom") {
            quirkList.closest("details").open = true;
        } else {
            showQuirks(profileBits[Number(behaviourSelect.value)]);
        }
        showAbout();
        changeQuirks();
    });
    quirkList.addEventListener("change", () => {
        showProfile(chosenQuirks());
        changeQuirks();
    });
    for (const input of colourInputs) input.addEventListener("input", changeColors);
    document.getElementById("machine-restart").addEventListener("click", () => {
        restartAfterMachine = true;
        machineDialog.close();
    });
    document.getElementById("machine-defaults").addEventListener("click", () => {
        program.settings = {};
        saveMachineSettings();
        showQuirks(program.defaultQuirks);
        showProfile(program.defaultQuirks);
        applyPalette(program.cartridge?.colors);
        showColors();
        showBehaviourNote();
    });
    machineDialog.addEventListener("close", closedMachine);
}

/** The menu's shelves, in the order of PLATFORMS: each one's platform key, the button that opens it and its list. */
const menuShelfParts = [];
/** The "in slot" mark of each cartridge's row in the menu, by entry of CARTRIDGES. */
const menuInSlot = new Map();
/** Whether the program ran when the menu opened, so that closing it resumes the program. */
let resumeAfterMenu = false;
/** What closing the menu goes on to: starting a cartridge or a file, or opening the Machine panel; null for nothing. */
let afterMenu = null;

/**
 * The phone's menu, over the whole screen: the load slot, the cartridges by
 * platform, Machine and the theme, which a phone has no room for beside the
 * console, and with the phone sideways the speed and the sound too. Picking
 * a cartridge or a file closes the menu and starts it; closing it otherwise
 * gives the program back as it was, since it waits while the menu is open.
 */
function wireMenu() {
    buildMenuShelves();
    menuButton.addEventListener("click", openMenu);
    document.getElementById("menu-close").addEventListener("click", () => menuDialog.close());
    menuFileInput.addEventListener("change", () => {
        afterMenu = () => loadChosenFile(menuFileInput);
        menuDialog.close();
    });
    menuMachine.addEventListener("click", () => {
        if (!program) return;
        afterMenu = openMachine;
        menuDialog.close();
    });
    document.getElementById("menu-theme").addEventListener("click", switchTheme);
    // Speed and sound, shown with the phone sideways: they change at once and leave the menu open.
    document.getElementById("menu-slower").addEventListener("click", () => changeSpeed(-1));
    document.getElementById("menu-faster").addEventListener("click", () => changeSpeed(1));
    menuSoundButton.addEventListener("click", switchSound);
    menuDialog.addEventListener("close", closedMenu);
}

/**
 * Builds a shelf in the menu for each platform: a button with its name and
 * number of cartridges that opens and closes it, and a row for each of its
 * cartridges, with the same shell colours as on the page.
 */
function buildMenuShelves() {
    for (const { key, name } of PLATFORMS) {
        const cartridges = CARTRIDGES.filter((cartridge) => PLATFORMS[declaredPlatform(cartridge)].key === key);

        const toggle = document.createElement("button");
        toggle.type = "button";
        toggle.className = "menu-shelf-toggle";
        toggle.setAttribute("aria-controls", `menu-list-${key}`);
        const shelfName = document.createElement("span");
        shelfName.className = "menu-shelf-name";
        shelfName.textContent = name;
        const count = document.createElement("span");
        count.className = "menu-shelf-count";
        count.append(`${cartridges.length} cartridges`, chevron());
        toggle.append(shelfName, count);

        const list = document.createElement("div");
        list.className = "menu-cartridges";
        list.id = `menu-list-${key}`;
        for (const [index, cartridge] of cartridges.entries()) list.append(menuRow(cartridge, index));

        const part = { key, toggle, list };
        toggle.addEventListener("click", () => setShelfOpen(part, toggle.getAttribute("aria-expanded") !== "true"));
        setShelfOpen(part, false);
        menuShelfParts.push(part);
        const shelf = document.createElement("div");
        shelf.append(toggle, list);
        menuShelves.append(shelf);
    }
}

/** A cartridge's row in the menu, `index` being its place on its shelf, which picks its shell colour. */
function menuRow(cartridge, index) {
    const row = document.createElement("button");
    row.type = "button";
    row.className = "menu-cartridge";
    row.setAttribute("aria-label", `${cartridge.title}, by ${cartridge.authors}`);

    const icon = document.createElement("span");
    icon.className = "mini-cartridge";
    icon.setAttribute("aria-hidden", "true");
    icon.style.setProperty("--cartridge", CARTRIDGE_COLORS[index % CARTRIDGE_COLORS.length]);
    const text = document.createElement("span");
    text.className = "menu-cartridge-text";
    const title = document.createElement("span");
    title.className = "menu-cartridge-title";
    title.textContent = cartridge.title;
    const authors = document.createElement("span");
    authors.className = "menu-cartridge-authors";
    authors.textContent = cartridge.authors;
    text.append(title, authors);
    const inSlot = document.createElement("span");
    inSlot.className = "menu-in-slot";
    inSlot.textContent = "In slot";
    inSlot.hidden = true;
    row.append(icon, text, inSlot);
    if (cartridge.colors) {
        const swatches = document.createElement("span");
        swatches.className = "cartridge-palette";
        swatches.setAttribute("aria-hidden", "true");
        for (const color of cartridge.colors) {
            const swatch = document.createElement("span");
            swatch.style.background = color;
            swatches.append(swatch);
        }
        row.append(swatches);
    }

    row.addEventListener("click", () => {
        afterMenu = () => insertCartridge(cartridge);
        menuDialog.close();
    });
    menuInSlot.set(cartridge, inSlot);
    return row;
}

/** The arrow of a shelf's button, pointing right; CSS turns it down while the shelf is open. */
function chevron() {
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    for (const [name, value] of Object.entries({
        width: 12,
        height: 12,
        viewBox: "0 0 12 12",
        "aria-hidden": "true",
        "shape-rendering": "crispEdges",
    })) {
        svg.setAttribute(name, String(value));
    }
    const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
    path.setAttribute("d", "M3 1h2v2h2v2h2v2h-2v2h-2v2h-2z");
    path.setAttribute("fill", "currentColor");
    svg.append(path);
    return svg;
}

function setShelfOpen(part, open) {
    part.toggle.setAttribute("aria-expanded", String(open));
    part.list.hidden = !open;
}

/**
 * Pauses the program and opens the menu, with the shelf of the cartridge in
 * the slot open (the CHIP-8 one when the slot holds none) and the others
 * closed.
 */
function openMenu() {
    resumeAfterMenu = running;
    afterMenu = null;
    if (program) {
        setRunning(false);
        // A stopped program keeps the reason it stopped in the status line.
        if (!stopped) setStatus(`${program.name} is paused while the menu is open.`);
    }
    const current = program?.cartridge ? PLATFORMS[declaredPlatform(program.cartridge)].key : PLATFORMS[0].key;
    for (const part of menuShelfParts) setShelfOpen(part, part.key === current);
    for (const [cartridge, inSlot] of menuInSlot) inSlot.hidden = cartridge !== program?.cartridge;
    menuMachine.setAttribute("aria-disabled", String(!program));
    menuMachineNote.textContent = program ? `For ${program.name}` : "Pick a cartridge first";
    menuDialog.showModal();
}

/**
 * After the menu closes: gives the program back as the menu found it, then
 * goes on to what was picked in it, if anything: a new program starts
 * afresh, and the Machine panel pauses this one again.
 */
function closedMenu() {
    const next = afterMenu;
    afterMenu = null;
    if (resumeAfterMenu) {
        setRunning(true);
    } else if (program && !stopped) {
        setStatus(`${program.name} is paused.`);
    }
    if (next) {
        next();
    } else if (program) {
        focusScreen();
    }
}

/** How long a tap on the Machine button shows its tooltip, where no hover keeps it up. */
const MACHINE_TIP_MS = 2500;
/** The timer that hides the tooltip again after a tap. */
let machineTipTimer = 0;

/**
 * The tooltip under the Machine button, which says, while the slot is empty,
 * that the button waits for a program: shown while the pointer is over the
 * button or the keyboard focus is on it, and for a moment after a click or
 * a tap. Escape hides it.
 */
function wireMachineTip() {
    const show = () => machineTip.toggleAttribute("data-shown", !program);
    machineButton.addEventListener("pointerenter", show);
    machineButton.addEventListener("focus", show);
    machineButton.addEventListener("pointerleave", hideMachineTip);
    machineButton.addEventListener("blur", hideMachineTip);
    // On a touch screen the pointer leaves the button before the click arrives.
    machineButton.addEventListener("click", () => {
        if (program) return;
        show();
        clearTimeout(machineTipTimer);
        machineTipTimer = setTimeout(hideMachineTip, MACHINE_TIP_MS);
    });
    document.addEventListener("keydown", (event) => {
        if (event.key === "Escape") hideMachineTip();
    });
}

function hideMachineTip() {
    machineTip.toggleAttribute("data-shown", false);
}

/** Pauses the program and opens the Machine panel on its settings: those it starts with next. */
function openMachine() {
    if (!program) return;
    resumeAfterMachine = running;
    restartAfterMachine = false;
    setRunning(false);
    // A stopped program keeps the reason it stopped in the status line.
    if (!stopped) setStatus(`${program.name} is paused while the machine settings are open.`);
    machineForElement.textContent = `For ${program.name}, kept for it in this browser.`;
    machinePlatformElement.textContent = platformNote();
    const quirks = program.settings.quirks ?? program.defaultQuirks;
    showQuirks(quirks);
    showProfile(quirks);
    showColors();
    showBehaviourNote();
    machineDialog.showModal();
}

/** After the Machine panel closes: restarts the program if asked to, otherwise resumes it if it ran before. */
function closedMachine() {
    if (restartAfterMachine) {
        loadProgram(program.name, program.bytes, program.cartridge);
        return;
    }
    if (resumeAfterMachine) {
        setRunning(true);
    } else if (!stopped) {
        setStatus(`${program.name} is paused.`);
    }
    focusScreen();
}

/** Where the platform the console shows comes from, in words, for the Machine panel. */
function platformNote() {
    const seen = chip8.platform();
    const name = PLATFORMS[Math.max(program.platform, seen)].name;
    if (seen > program.platform) return `${name}: the program has run ${name} instructions.`;
    if (program.cartridge) return `${name}, as the cartridge's archive entry says.`;
    return `${name}: so far the program has run only CHIP-8 instructions.`;
}

/** The settings the panel's boxes are ticked for, packed like QUIRK_BITS. */
function chosenQuirks() {
    let bits = 0;
    for (const box of quirkList.querySelectorAll("input")) {
        if (box.checked) bits |= QUIRK_BITS[box.dataset.quirk];
    }
    return bits;
}

/** Ticks the panel's boxes for the packed settings `bits`. */
function showQuirks(bits) {
    for (const box of quirkList.querySelectorAll("input")) box.checked = (bits & QUIRK_BITS[box.dataset.quirk]) !== 0;
}

/** Shows in the Behaviour list the profile with the settings `bits`, or Custom when none has them. */
function showProfile(bits) {
    const index = profileBits.indexOf(bits);
    behaviourSelect.value = index === -1 ? "custom" : String(index);
    showAbout();
}

/** Says under the Behaviour list what the chosen profile is for. */
function showAbout() {
    const value = behaviourSelect.value;
    behaviourAboutElement.textContent = value === "custom" ? CUSTOM_ABOUT : PROFILES[Number(value)].about;
}

/** Keeps the ticked settings for the program's next start, and says so while they differ from those it runs with. */
function changeQuirks() {
    const bits = chosenQuirks();
    if (bits === program.defaultQuirks) {
        delete program.settings.quirks;
    } else {
        program.settings.quirks = bits;
    }
    saveMachineSettings();
    showBehaviourNote();
}

function showBehaviourNote() {
    behaviourNote.hidden = (program.settings.quirks ?? program.defaultQuirks) === program.quirks;
}

/** Puts the screen's current colours in the panel's colour inputs. */
function showColors() {
    colourInputs.forEach((input, index) => {
        input.value = rgbToHex(palette[index]);
    });
}

/** Shows the chosen colours on the screen at once, and keeps them for the program unless they are its defaults. */
function changeColors() {
    const colors = colourInputs.map((input) => input.value.toLowerCase());
    if (colors.join() === defaultColors().join()) {
        delete program.settings.colors;
        applyPalette(program.cartridge?.colors);
    } else {
        program.settings.colors = colors;
        applyPalette(colors);
    }
    saveMachineSettings();
}

/** The colours the program has with no settings of its own: its cartridge's, or the console's. */
function defaultColors() {
    if (program.cartridge?.colors) return program.cartridge.colors;
    const style = getComputedStyle(root);
    return [0, 1, 2, 3].map((i) => rgbToHex(hexToRgb(style.getPropertyValue(`--palette-${i}`))));
}

/** The machine's flag registers, FX75 and FX85's, as a fresh view of the module's memory. */
function flagsView() {
    return new Uint8Array(chip8.memory.buffer, chip8.flags(), chip8.flagCount());
}

/**
 * Fills the flags of the program just loaded with what it saved on an
 * earlier visit, kept as hex, two digits a byte. Storage can be off, in a
 * private window for one: the flags then last as long as the page.
 */
function restoreFlags() {
    let saved = null;
    try {
        saved = localStorage.getItem(`flags-${program.id}`);
    } catch {}
    if (!saved) return;
    const view = flagsView();
    for (let i = 0; i < view.length && 2 * i + 2 <= saved.length; i++) {
        view[i] = Number.parseInt(saved.slice(2 * i, 2 * i + 2), 16);
    }
}

/** Saves the flags if the program changed them with FX75 since the last check, and shows it on the Save light. */
function saveFlagsIfChanged() {
    if (!chip8.takeFlagsSaved()) return;
    flashSaveLight();
    const hex = Array.from(flagsView(), (byte) => byte.toString(16).padStart(2, "0")).join("");
    try {
        localStorage.setItem(`flags-${program.id}`, hex);
    } catch {}
}

/** The timer that turns the Save light off again. */
let saveLightTimer = 0;

/** Lights the Save light, which goes off SAVE_LIGHT_MS after the latest save. */
function flashSaveLight() {
    saveElement.toggleAttribute("data-on", true);
    clearTimeout(saveLightTimer);
    saveLightTimer = setTimeout(() => saveElement.toggleAttribute("data-on", false), SAVE_LIGHT_MS);
}

/** Gives the screen the keyboard focus, so keys go to the program and not to the last button used. */
function focusScreen() {
    // Whoever started the program decides what to scroll into view.
    screenArea.focus({ preventScroll: true });
}

/** Whether keys belong to the program: the screen has the focus, or nothing does. */
function programHasKeyboard() {
    const focused = document.activeElement;
    return focused === screenArea || focused === document.body || focused === null;
}

/** Starts or pauses the frames, and shows it on the Run button, the power light and the status line. */
function setRunning(run) {
    running = run && !stopped;
    runButton.disabled = !program || stopped;
    runButton.textContent = running ? "Pause" : "Run";
    powerElement.toggleAttribute("data-on", running);
    if (stopped) return;
    if (!running) {
        setStatus(`${program.name} is paused.`);
    } else if (program.cartridge) {
        // A cartridge's status line says who made it and how to play it.
        const { title, authors, keys } = program.cartridge;
        setStatus(`Running ${title}, by ${authors}. ${keys}`);
    } else {
        setStatus(`Running ${program.name}.`);
    }
}

function setKey(key, pressed) {
    keyButtons.get(key).toggleAttribute("data-held", pressed);
    if (chip8) chip8.setKey(key, pressed);
}

function changeSpeed(direction) {
    // About a tenth of the current value, so the whole range is a few dozen
    // presses away and low speeds still move by one.
    const step = Math.max(1, Math.floor(speed / 10));
    speed = Math.min(MAX_SPEED, Math.max(MIN_SPEED, speed + direction * step));
    showSpeed();
}

function showSpeed() {
    speedOutput.value = speed;
    menuSpeedOutput.value = speed;
}

function setStatus(text) {
    statusElement.textContent = text;
}

let lastTime = performance.now();
let lag = 0;

/** Runs the frames that are due at a fixed 60 Hz, whatever the display's refresh rate, then draws. */
function frameLoop(now) {
    lag = Math.min(lag + (now - lastTime), MAX_LAG_MS);
    lastTime = now;
    while (lag >= FRAME_MS) {
        lag -= FRAME_MS;
        if (running) {
            runFrame();
        } else if (attracting) {
            chip8.runFrame(chip8.attractSpeed());
        }
    }
    draw();
    setSound(running && chip8.isBeeping());
    requestAnimationFrame(frameLoop);
}

function runFrame() {
    const status = chip8.runFrame(speed);
    // Before any stop is handled: a program may save its high score and end.
    saveFlagsIfChanged();
    if (status === 0) return;
    stopped = true;
    setRunning(false);
    const pc = chip8.pc().toString(16).toUpperCase().padStart(3, "0");
    const opcode = chip8.opcode().toString(16).toUpperCase().padStart(4, "0");
    setStatus(`${program.name} stopped at 0x${pc}: opcode ${opcode} ${STOP_REASONS[status]}.`);
}

function draw() {
    const width = chip8.screenWidth();
    const height = chip8.screenHeight();
    // Fresh views each frame: a view of the module's memory goes stale if the memory ever grows.
    const first = new Uint8Array(chip8.memory.buffer, chip8.plane(0), width * height);
    const second = new Uint8Array(chip8.memory.buffer, chip8.plane(1), width * height);
    const data = image.data;
    for (let i = 0; i < first.length; i++) {
        const color = palette[first[i] | (second[i] << 1)];
        data[i * 4] = color[0];
        data[i * 4 + 1] = color[1];
        data[i * 4 + 2] = color[2];
        data[i * 4 + 3] = 255;
    }
    context.putImageData(image, 0, 0);
    showScreenLabel();
}

/** The text the bezel's label shows, so the bezel changes only when the label does. */
let shownLabel = "";

/**
 * Keeps the bezel on the program's platform, resolution and colours: the
 * label above the screen, and the palette under it for XO-CHIP, the platform
 * that draws in four colours. The program can switch the resolution with
 * 00FE and 00FF, and moves to a newer platform the first time it runs one of
 * its instructions.
 */
function showScreenLabel() {
    const platform = Math.max(program?.platform ?? 0, chip8.platform());
    const xo = platform === XO_CHIP;
    const label = `${PLATFORMS[platform].name} · ${chip8.isHires() ? "128×64" : "64×32"} ${xo ? "· 4 colours" : "mono"}`;
    if (label === shownLabel) return;
    shownLabel = label;
    screenLabelElement.textContent = label;
    paletteElement.hidden = !xo;
}

/** The index in PLATFORMS of the platform a cartridge names: CHIP-8 for one that names none, and for a file from disk. */
function declaredPlatform(cartridge) {
    return Math.max(
        0,
        PLATFORMS.findIndex((entry) => entry.key === cartridge?.platform),
    );
}

/**
 * The buzzer's two voices, each behind a gain the frames turn up and down: a
 * 440 Hz square tone for programs with no audio pattern, as CHIP-8 programs
 * expect, and XO-CHIP's pattern, looped at the program's pitch. The square
 * swings from -1 to 1 and the pattern's samples from 0 to 1, so the pattern
 * gets twice the gain to sound as loud.
 */
const TONE_LEVEL = 0.05;
const PATTERN_LEVEL = 0.1;

/**
 * Samples per second of the pattern at the starting pitch of 64. A pattern's
 * buffer holds it at this rate, and the source's playback rate makes up the
 * pitch: 2^((pitch - 64) / 48) times faster.
 */
const PATTERN_BASE_RATE = 4000;

/**
 * Makes the buzzer on the first key press or click, since browsers keep audio
 * off until the user interacts, and wakes it on the later ones: Safari
 * suspends a page's audio, when its tab is hidden or another app takes the
 * sound, and only the page can resume it, during an interaction. Sound is
 * optional: in a browser without Web Audio the program runs silent, so this
 * never throws.
 */
function startAudio() {
    if (audioUnavailable) return;
    if (audio) {
        // "suspended", or Safari's own "interrupted". resume() may refuse, and
        // then the next interaction tries again.
        if (audio.context.state !== "running") audio.context.resume().catch(() => {});
        return;
    }
    try {
        audio = createAudio();
    } catch {
        audioUnavailable = true;
    }
}

/** The buzzer's audio graph, both voices silent until `setSound` turns one up. */
function createAudio() {
    const context = new AudioContext();
    const oscillator = context.createOscillator();
    oscillator.type = "square";
    oscillator.frequency.value = 440;
    const toneGain = context.createGain();
    toneGain.gain.value = 0;
    oscillator.connect(toneGain).connect(context.destination);
    oscillator.start();
    const patternGain = context.createGain();
    patternGain.gain.value = 0;
    patternGain.connect(context.destination);
    return { context, toneGain, patternGain, patternSource: null, patternKey: null };
}

/** Whether the grill is lit, so it changes only when the sound starts or stops. */
let grillLit = false;

/**
 * Sounds the buzzer this frame, or not: as the plain tone, or as the
 * program's audio pattern once it has loaded one. `on` is whether the program
 * sounds it; it is heard only with the sound switched on and audio running,
 * and the grill lights up while it is.
 */
function setSound(on) {
    const audible = on && soundOn && audio !== null;
    if (audible !== grillLit) {
        grillLit = audible;
        grillElement.toggleAttribute("data-sounding", audible);
    }
    if (!audio) return;
    const pattern = audible && chip8.hasPattern();
    if (pattern) playPattern();
    setLevel(audio.toneGain, audible && !pattern ? TONE_LEVEL : 0);
    setLevel(audio.patternGain, pattern ? PATTERN_LEVEL : 0);
}

/** Moves a voice's gain to `level`, with a short ramp that avoids a click; once per change, not every frame. */
function setLevel(gainNode, level) {
    if (gainNode.level === level) return;
    gainNode.level = level;
    gainNode.gain.setTargetAtTime(level, audio.context.currentTime, 0.005);
}

/**
 * Keeps the pattern voice on the machine's pattern and pitch. A new pattern
 * needs a new buffer, and so a new source, since a source takes its buffer
 * once; a new pitch only changes the playback rate.
 */
function playPattern() {
    const bytes = new Uint8Array(chip8.memory.buffer, chip8.pattern(), 16);
    const key = bytes.join(",");
    if (key !== audio.patternKey) {
        audio.patternKey = key;
        const context = audio.context;
        // One loop of the 128 one-bit samples at the base rate, each held for
        // as many of the context's samples as it lasts.
        const length = Math.round((128 * context.sampleRate) / PATTERN_BASE_RATE);
        const buffer = context.createBuffer(1, length, context.sampleRate);
        const data = buffer.getChannelData(0);
        for (let i = 0; i < length; i++) {
            const bit = Math.floor((i * 128) / length);
            data[i] = (bytes[bit >> 3] >> (7 - (bit & 7))) & 1;
        }
        const source = context.createBufferSource();
        source.buffer = buffer;
        source.loop = true;
        source.connect(audio.patternGain);
        source.start();
        audio.patternSource?.stop();
        audio.patternSource = source;
    }
    audio.patternSource.playbackRate.value = 2 ** ((chip8.pitch() - 64) / 48);
}
