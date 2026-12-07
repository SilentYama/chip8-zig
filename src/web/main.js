// Browser frontend of chip8-zig, the page side: loads chip8.wasm, runs the
// machine at 60 frames per second, draws its screen on the canvas, passes in
// keys from the keyboard and the on-screen keypad, and sounds the buzzer.

/** One 60 Hz frame, the rate of the CHIP-8 timers. */
const FRAME_MS = 1000 / 60;
/** How far the frame loop may fall behind (a busy tab, a breakpoint) before it gives up catching up. */
const MAX_LAG_MS = 250;
/** Instructions per frame at the start, the same as the terminal UI. */
const DEFAULT_SPEED = 11;
const MIN_SPEED = 1;
const MAX_SPEED = 1000;

/** Pixel colours, as in style.css: phosphor on screen glass. */
const LIT = [0xe6, 0xf2, 0xec];
const UNLIT = [0x13, 0x20, 0x1b];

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

/** Why the machine stopped, by the status `runFrame` returns (see src/web/main.zig). */
const STOP_REASONS = {
  1: "is not a CHIP-8 instruction",
  2: "calls COSMAC VIP machine code, which an emulator cannot run",
  3: "calls a subroutine, but the stack is full",
  4: "returns from a subroutine, but none was called",
};

const canvas = document.getElementById("screen");
const keypadElement = document.getElementById("keypad");
const fileInput = document.getElementById("rom-file");
const restartButton = document.getElementById("restart");
const speedOutput = document.getElementById("speed");
const statusElement = document.getElementById("status");

/** The keypad's buttons, by keypad key. */
const keyButtons = new Map();
/** Keypad keys by keyboard code. */
const keysByCode = new Map(KEYPAD.map((entry) => [entry.code, entry.key]));

let chip8 = null;
let speed = DEFAULT_SPEED;
/** The loaded program, kept for Restart. */
let program = null;
let running = false;
let beeping = false;
let audio = null;

const context = canvas.getContext("2d");
const image = context.createImageData(canvas.width, canvas.height);

buildKeypad();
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
  requestAnimationFrame(frameLoop);
}

function buildKeypad() {
  for (const { key, label } of KEYPAD) {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "key";
    // The keyboard does the same job, so the keypad stays out of the tab order.
    button.tabIndex = -1;
    button.setAttribute("aria-label", `Key ${key.toString(16).toUpperCase()}, keyboard ${label}`);
    button.append(key.toString(16).toUpperCase());
    const hint = document.createElement("kbd");
    hint.textContent = label;
    button.append(hint);

    button.addEventListener("pointerdown", (event) => {
      // Keep receiving this pointer's events even if it slides off the key.
      button.setPointerCapture(event.pointerId);
      startAudio();
      setKey(key, true);
    });
    for (const type of ["pointerup", "pointercancel", "lostpointercapture"]) {
      button.addEventListener(type, () => setKey(key, false));
    }
    keyButtons.set(key, button);
    keypadElement.append(button);
  }
}

function wireControls() {
  fileInput.addEventListener("change", async () => {
    const file = fileInput.files[0];
    if (!file) return;
    startAudio();
    loadProgram(file.name, new Uint8Array(await file.arrayBuffer()));
    // Let the same file be chosen again later.
    fileInput.value = "";
  });

  restartButton.addEventListener("click", () => {
    if (program) loadProgram(program.name, program.bytes);
  });
  document.getElementById("slower").addEventListener("click", () => changeSpeed(-1));
  document.getElementById("faster").addEventListener("click", () => changeSpeed(1));

  window.addEventListener("keydown", (event) => {
    if (event.ctrlKey || event.altKey || event.metaKey) return;
    const key = keysByCode.get(event.code);
    if (key !== undefined) {
      event.preventDefault();
      startAudio();
      // A held key repeats keydown; it is already down.
      if (!event.repeat) setKey(key, true);
    } else if (event.key === "-") {
      changeSpeed(-1);
    } else if (event.key === "+" || event.key === "=") {
      changeSpeed(1);
    }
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

function loadProgram(name, bytes) {
  const capacity = chip8.romBufferSize();
  if (bytes.length > capacity) {
    setStatus(`${name} is ${bytes.length} bytes, more than the ${capacity} bytes a CHIP-8 program can have.`);
    return;
  }
  new Uint8Array(chip8.memory.buffer, chip8.romBuffer(), capacity).set(bytes);
  const seed = crypto.getRandomValues(new Uint32Array(1))[0];
  chip8.load(bytes.length, seed);
  // Keys held now stay held in the new machine.
  for (const [key, button] of keyButtons) chip8.setKey(key, button.hasAttribute("data-held"));

  program = { name, bytes };
  running = true;
  restartButton.disabled = false;
  setStatus(`Running ${name}.`);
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
    if (running) runFrame();
  }
  draw();
  setBeep(running && chip8.isBeeping());
  requestAnimationFrame(frameLoop);
}

function runFrame() {
  const status = chip8.runFrame(speed);
  if (status === 0) return;
  running = false;
  const pc = chip8.pc().toString(16).toUpperCase().padStart(3, "0");
  const opcode = chip8.opcode().toString(16).toUpperCase().padStart(4, "0");
  setStatus(`${program.name} stopped at 0x${pc}: opcode ${opcode} ${STOP_REASONS[status]}.`);
}

function draw() {
  const width = chip8.screenWidth();
  const height = chip8.screenHeight();
  // A fresh view each frame: a view of the module's memory goes stale if the memory ever grows.
  const pixels = new Uint8Array(chip8.memory.buffer, chip8.screen(), width * height);
  const data = image.data;
  for (let i = 0; i < pixels.length; i++) {
    const color = pixels[i] ? LIT : UNLIT;
    data[i * 4] = color[0];
    data[i * 4 + 1] = color[1];
    data[i * 4 + 2] = color[2];
    data[i * 4 + 3] = 255;
  }
  context.putImageData(image, 0, 0);
}

/** Creates the buzzer on the first key press or click: browsers keep audio off until the user interacts. */
function startAudio() {
  if (audio) return;
  const audioContext = new AudioContext();
  const oscillator = audioContext.createOscillator();
  oscillator.type = "square";
  oscillator.frequency.value = 440;
  const gain = audioContext.createGain();
  gain.gain.value = 0;
  oscillator.connect(gain).connect(audioContext.destination);
  oscillator.start();
  audio = { context: audioContext, gain };
}

/** Turns the buzzer tone on or off; a short ramp avoids a click at each change. */
function setBeep(on) {
  if (!audio || on === beeping) return;
  beeping = on;
  audio.gain.gain.setTargetAtTime(on ? 0.05 : 0, audio.context.currentTime, 0.005);
}
