# Vixer

A native macOS Commodore 64 emulator frontend built on top of [VICE 3.10](https://vice-emu.sourceforge.io/), inspired by and architecturally mirroring [Boxer](https://github.com/alectronic/Boxer) (the DOSBox frontend for macOS).

## Overview

Vixer wraps the VICE x64sc (cycle-exact C64) core in a polished macOS application. It introduces the concept of a **gamebox** — a `.vixer` package bundle that groups a game's disk images, tapes, cartridges, snapshots, and cover art together in one place.

The app is structured to feel familiar to Boxer contributors:

| Vixer class | Boxer equivalent | Role |
|---|---|---|
| `VICEAppController` | `BXAppController` | App delegate & document controller |
| `VICESession` | `BXSession` | NSDocument — owns one running C64 session |
| `VICEEmulator` | `BXEmulator` | ObjC++ bridge to the VICE C core |
| `VICEGamebox` | `BXGamebox` | NSBundle subclass for `.vixer` packages |
| `VICEWindowController` | `BXDOSWindowController` | Manages the emulator window |

## Requirements

- macOS 14.0 or later (Apple Silicon / arm64)
- Xcode 15+
- Autotools (`autoconf`, `automake`, `pkg-config`) — install via [Homebrew](https://brew.sh)
- C64 ROM files (not included — see [C64 ROMs](#c64-roms))

## Building

### 1. Build the VICE static library

Run this once from the workspace root. It configures and compiles VICE 3.10 into `libvice_x64sc.a`:

```bash
./build_vice_lib.sh
```

Pass `--force-reconfigure` to re-run the VICE `./configure` step:

```bash
./build_vice_lib.sh --force-reconfigure
```

### 2. Open and build the Xcode project

```bash
open Vixer.xcodeproj
```

Build with **⌘B** or via the command line:

```bash
xcodebuild -project Vixer.xcodeproj -scheme Vixer -configuration Debug build
```

## C64 ROMs

VICE requires Commodore ROM files to run. Place the following files in the `C64 ROMs/` folder at the workspace root:

| File | Description |
|---|---|
| `basic` | BASIC interpreter ROM |
| `kernal` | Kernal ROM |
| `chargen` | Character generator ROM |

These files are not redistributable and must be sourced from your own Commodore hardware or a legal ROM dump.

## Gamebox Format

A `.vixer` gamebox is a macOS package (directory) with the following structure:

```
MyGame.vixer/
  Game Info.plist     ← launchers, identifier, metadata
  Disks/              ← disk images (.d64, .g64, etc.)
  Tapes/              ← tape images (.tap, .t64)
  Cartridges/         ← cartridge images (.crt)
  Snapshots/          ← save states (.vsf)
  Documentation/      ← manuals, scans, etc.
  cover.png           ← optional cover art
```

Vixer can also open bare disk/tape/cartridge images directly without a gamebox.

## Architecture

The VICE C core runs on its own pthread (via `USE_VICE_THREAD`). The `Vixer/arch/` directory provides the platform arch layer that VICE calls back into, delivering rendered video frames and input events to the Cocoa layer via `VICEEmulator` and its delegate protocol `VICEEmulatorDelegate`.

```
VICESession (main thread)
    │  start / stop / attach media
    ▼
VICEEmulator (ObjC++ singleton)
    │  VICE C API calls
    ▼
VICE x64sc core (VICE thread)
    │  arch callbacks
    ▼
Vixer arch layer (video.c, vsyncarch.c, ui.c …)
    │  frames / events
    ▼
VICEEmulatorDelegate → VICEWindowController → VICEMetalView
```

## License

See [LICENSE](LICENSE).
