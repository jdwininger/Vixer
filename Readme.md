# Vixer

**Vixer** is a native macOS app for playing Commodore 64 games. It wraps the accurate VICE emulator core in a polished, Mac-native interface — no command lines, no config files, no fuss.

Think of it as the Mac experience for C64 that [Boxer](https://github.com/alectronic/Boxer) brought to DOS games.

---

## Features

### Game Library
Vixer keeps all your C64 games organised in a browsable library. Each game can have its own cover art, so your collection looks as good as it plays. Launch any game with a double-click.

### Gameboxes — one folder per game
Every game lives in a **gamebox** (a `.vixer` file). A gamebox keeps all of a game's files together: disk images, tapes, cartridges, save states, and even scanned manuals. You can still open bare disk or tape images directly if you prefer.

### Drag-and-drop everything
Drop a `.d64`, `.t64`, `.tap`, `.crt`, or `.vixer` file onto the app to launch it instantly. Vixer figures out the file type and does the right thing automatically.

### Save states
Snapshot the exact state of your game at any moment and come back to it later — right in the middle of a level, cut-scene, or loading sequence.

### Gamepad & joystick support
Plug in any MFi-compatible gamepad and it works right away. Vixer maps the face buttons, d-pad, and shoulder buttons to C64 joystick directions and common keyboard shortcuts:

| Button | Action |
|---|---|
| D-pad | Joystick directions |
| A | Fire |
| B | Jump (↑) |
| Y | Space |
| Menu (▶) | Run/Stop |
| Options (≡) | Return |

You can assign the gamepad to joystick port 1 or port 2 per game, and toggle auto-fire with a configurable rate.

### Mouse as joystick
Prefer mouse control? Enable mouse-as-joystick mode and steer with your trackpad or mouse — handy for games that use paddle-style input.

### Per-game settings
Every gamebox remembers its own hardware configuration independently. Change the TV standard, audio chip, or display style for one game without affecting any other.

### Video & display options
- **PAL or NTSC** — match the TV standard the game was designed for
- **Rendering styles** — choose between a crisp pixel-perfect look or a softer CRT-style appearance
- **Border mode** — show the full C64 border, a slim border, or none at all

### Audio
- Choose between the classic **6581** or the later **8580** SID chip — each has a distinct sound character
- Up to **three SID chips** for games that support stereo or triple-SID music
- Adjustable audio filter and sampling quality

### Emulation controls
- **CPU speed slider** — run at full speed, slow things down to catch fast sequences, or crank it up for quick tape loads
- **Warp on startup** — automatically fast-forward through the loading screen until the game is ready, then snap back to normal speed
- **True drive emulation** — enable cycle-accurate floppy drive behaviour for the most authentic experience (or turn it off for faster loads)

### Expansion RAM (REU)
Enable a RAM Expansion Unit (REU) for games and demos that support it, with sizes from 128 KB up to 16 MB.

### Input inspector
A live inspector panel lets you see exactly which joystick directions and buttons are being pressed in real time, with a visual layout that mirrors the physical gamepad.

---

## Requirements

- **macOS 14.0 or later** (Apple Silicon)
- C64 ROM files (see below)

## Getting the ROMs

Vixer needs three Commodore 64 ROM files to run. These are not included due to copyright — you'll need to source them from your own hardware or a legal dump. Once you have them, drop them into Vixer's preferences and you're good to go.

The files needed are: `basic`, `kernal`, and `chargen`.

---

## License

See [LICENSE](LICENSE).
