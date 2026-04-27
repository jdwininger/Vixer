/**
 * VICEEmulator.h
 *
 * Objective-C++ singleton that owns the VICE emulation thread and
 * exposes a safe Cocoa API over the VICE C core.
 *
 * Architecture (mirrors BOXER's BXEmulator):
 *
 *   VICESession (main thread)
 *       │  calls start/stop/attach
 *       ▼
 *   VICEEmulator (ObjC++ singleton — safe to call from any thread)
 *       │  bridges to C
 *       ▼
 *   VICE C core (runs on its own pthread via USE_VICE_THREAD)
 *       │  calls back
 *       ▼
 *   Vixer arch layer (video.c, vsyncarch.c, ui.c)
 *       │  delivers frames / events
 *       ▼
 *   VICEEmulatorDelegate (VICESession)
 *
 * All calls into the VICE API from outside the VICE thread are
 * bracketed by mainlock_obtain() / mainlock_release() internally.
 */

#import <Foundation/Foundation.h>
#import "VICEEmulatorDelegate.h"

@class VICEDisk;

NS_ASSUME_NONNULL_BEGIN


// -------------------------------------------------------------------------
// Joystick port constants
// -------------------------------------------------------------------------

typedef NS_ENUM(NSUInteger, VICEJoystickPort) {
    VICEJoystickPort1 = 0,
    VICEJoystickPort2 = 1,
};

/** Joystick direction bitmask — mirrors VICE JOYSTICK_DIRECTION_* */
typedef NS_OPTIONS(uint16_t, VICEJoystickState) {
    VICEJoystickNone   = 0,
    VICEJoystickUp     = 1 << 0,
    VICEJoystickDown   = 1 << 1,
    VICEJoystickLeft   = 1 << 2,
    VICEJoystickRight  = 1 << 3,
    VICEJoystickFire1  = 1 << 4,
    VICEJoystickFire2  = 1 << 5,
    VICEJoystickFire3  = 1 << 6,
};


// -------------------------------------------------------------------------
// VICEEmulator
// -------------------------------------------------------------------------

@interface VICEEmulator : NSObject

/** The one running emulator, or nil if none has been started. */
@property (class, readonly, nullable) VICEEmulator *currentEmulator;

// -------------------------------------------------------------------------
// Configuration — must be set before calling -start

/** Path to an alternate vicerc-format configuration file. */
@property (nonatomic, copy, nullable) NSURL *configurationURL;

/** Path to the directory containing VICE ROMs (kernal, basic, chargen). */
@property (nonatomic, copy)           NSURL *dataDirectoryURL;

/** PAL (default) or NTSC. */
@property (nonatomic) BOOL useNTSC;

/** SID chip model: 0 = MOS 6581 (default), 1 = MOS 8580. */
@property (nonatomic) NSUInteger sidModel;

/**
 * CPU speed as a percentage of real C64 speed.
 * 100 = normal; values above 100 overclock; 0 = unlimited (warp).
 * Can be changed while running.
 */
@property (nonatomic) NSInteger emulationSpeed;

/**
 * Number of extra SID chips (0 = mono, 1 = stereo, 2 = triple).
 * Maps to the VICE "SidStereo" resource.
 * Can be changed while running (triggers a soft reset internally).
 */
@property (nonatomic) NSUInteger extraSIDCount;

/**
 * Model for the second SID chip (0 = MOS 6581, 1 = MOS 8580).
 * Only meaningful when extraSIDCount >= 1.
 */
@property (nonatomic) NSUInteger sid2Model;

/**
 * Model for the third SID chip (0 = MOS 6581, 1 = MOS 8580).
 * Only meaningful when extraSIDCount >= 2.
 */
@property (nonatomic) NSUInteger sid3Model;

/**
 * I/O base address for the second SID in 0xDE00–0xDFFF range.
 * Common values: 0xD420, 0xD500, 0xDE00 (default), 0xDF00.
 */
@property (nonatomic) NSUInteger sid2Address;

/**
 * I/O base address for the third SID in 0xDE00–0xDFFF range.
 * Common values: 0xD440, 0xDF00 (default).
 */
@property (nonatomic) NSUInteger sid3Address;

/** Enable true drive emulation (cycle-accurate; required for some copy-protected disks). */
@property (nonatomic) BOOL trueDriveEmulation;

/** Whether the SID chip's internal filter is enabled (YES by default). */
@property (nonatomic) BOOL sidFilterEnabled;

/**
 * reSID sampling method:
 *   0 = fast (no interpolation)
 *   1 = interpolating
 *   2 = resampling (best quality, higher CPU cost)
 * Maps to the VICE "SidResidSampling" resource.
 */
@property (nonatomic) NSUInteger sidSamplingMethod;

/**
 * Enable the RAM Expansion Unit (REU).
 * Maps to the VICE "REUCartridgeEnabled" resource.
 * Takes effect after a hard reset.
 */
@property (nonatomic) BOOL reuEnabled;

/**
 * REU size in kilobytes (128, 256, 512, 1024, 2048, 4096, 8192, or 16384).
 * Maps to the VICE "REUsize" resource.
 * Takes effect after a hard reset.
 */
@property (nonatomic) NSUInteger reuSize;

/**
 * VICII border display mode:
 *   0 = normal  (small border, default)
 *   1 = full    (show full border area)
 *   2 = debug   (extra-wide border)
 *   3 = no border
 * Maps to the VICE "VICIIBorderMode" resource.
 */
@property (nonatomic) NSUInteger borderMode;

/** Warp mode: run as fast as possible, skipping frame pacing. */
@property (nonatomic, getter=isWarpEnabled) BOOL warpEnabled;

/**
 * Enable warp and record that it should end on the first user input.
 * Call this when starting a game so the boot/load sequence runs at full
 * speed; the user ends it whenever they're ready by pressing any key or
 * moving a gamepad.  Calling -disableWarpUntilInput cancels the mode.
 */
- (void)enableWarpUntilInput;

/**
 * Cancel warp-until-input and return to normal speed.
 * No-op if warp-until-input mode is not active.
 * Safe to call from any thread.
 */
- (void)disableWarpUntilInput;

/** YES while warp was enabled by -enableWarpUntilInput and hasn't ended yet. */
@property (nonatomic, readonly, getter=isWarpUntilInputEnabled) BOOL warpUntilInputEnabled;

/**
 * Disk image to attach to drive 8 on startup WITHOUT running LOAD+RUN.
 * Passed as \c -8 to VICE — the drive is ready but nothing is loaded.
 * Ignored if autostartURL is also set.  Must be set before -start.
 */
@property (nonatomic, copy, nullable) NSURL *attachDiskURL;

/**
 * Optional disk image or program to autostart when VICE initializes.
 * Passed as the \c -autostart command-line argument so VICE handles
 * mounting after \c machine_init() — safe from drive-not-ready crashes.
 * Must be set before calling \c -start.
 */
@property (nonatomic, copy, nullable) NSURL *autostartURL;

// -------------------------------------------------------------------------
// Lifecycle

/** The delegate receives frame callbacks and lifecycle notifications. */
@property (nonatomic, weak, nullable) id<VICEEmulatorDelegate> delegate;

/**
 * Start the VICE emulation on a background thread.
 * Calls delegate -emulatorDidStart: when the machine is ready.
 * Must be called from the main thread.
 */
- (void)start;

/**
 * Request a clean shutdown of the emulation.
 * The VICE thread will exit and delegate -emulatorDidExit: will be called.
 * Safe to call from any thread.
 */
- (void)stop;

// -------------------------------------------------------------------------
// Machine control (safe to call from any thread)

/** Hard reset (power cycle). */
- (void)hardReset;

/** Soft reset (RESTORE key equivalent). */
- (void)softReset;

/** Toggle pause.  Returns the new paused state. */
- (BOOL)togglePause;

/** Whether the emulation is currently paused. */
@property (nonatomic, readonly, getter=isPaused) BOOL paused;

/**
 * Silence audio immediately (SoundVolume → 0).  Call when a session closes
 * so the outgoing game's music stops before the next session takes over.
 * Safe to call from any thread while VICE is running.
 */
- (void)muteAudio;

// -------------------------------------------------------------------------
// Disk / tape / cartridge attachment (safe to call from any thread)

/**
 * Attach a disk image to the given drive unit (8–11).
 * \returns YES on success; fills \p outError on failure.
 */
- (BOOL)attachDisk:(VICEDisk *)disk
           toUnit:(NSUInteger)unit
            error:(NSError *_Nullable *_Nullable)outError;

/**
 * Detach the disk image from the given unit.
 */
- (void)detachDiskFromUnit:(NSUInteger)unit;

/**
 * Attach a tape image (.tap / .t64).
 * \returns YES on success.
 */
- (BOOL)attachTapeAtURL:(NSURL *)url
                  error:(NSError *_Nullable *_Nullable)outError;

/** Detach the datasette tape. */
- (void)detachTape;

/**
 * Attach a cartridge image (.crt).
 * \returns YES on success.
 */
- (BOOL)attachCartridgeAtURL:(NSURL *)url
                       error:(NSError *_Nullable *_Nullable)outError;

/** Detach the active cartridge. */
- (void)detachCartridge;

/**
 * Autodetect file type and start loading/running it (the normal workflow).
 * Equivalent to dragging a .d64/.prg/.tap/.crt onto the window.
 * \returns YES if the autostart was accepted.
 */
- (BOOL)autostartURL:(NSURL *)url
               error:(NSError *_Nullable *_Nullable)outError;

/**
 * Feed LOAD"*",<unit>,1 + RETURN + RUN + RETURN into the C64 keyboard buffer.
 * Call after attaching a disk to have the C64 automatically load and run it.
 */
- (void)feedLoadAndRunForUnit:(NSUInteger)unit;

// -------------------------------------------------------------------------
// Input (safe to call from any thread — queued for VICE thread delivery)

/** Inject a key-press (macOS NSEvent.keyCode is translated internally). */
- (void)keyDownWithMacKeyCode:(unsigned short)keyCode modifiers:(NSUInteger)modifierFlags;

/** Inject a key-release. */
- (void)keyUpWithMacKeyCode:(unsigned short)keyCode modifiers:(NSUInteger)modifierFlags;

/** Set absolute joystick state for the given port. */
- (void)setJoystickState:(VICEJoystickState)state forPort:(VICEJoystickPort)port;

// -------------------------------------------------------------------------
// Resources / settings (safe to call from any thread)

/** Set an integer VICE resource.  e.g. @"SidModel" → 1 for 8580. */
- (void)setIntResource:(NSString *)name value:(int)value;

/** Set a string VICE resource.  e.g. @"SoundDeviceName" → @"coreaudio". */
- (void)setStringResource:(NSString *)name value:(NSString *)value;

/** Get an integer VICE resource. */
- (int)intResource:(NSString *)name;

/** Get a string VICE resource. */
- (nullable NSString *)stringResource:(NSString *)name;

// -------------------------------------------------------------------------
// Save / restore state

/**
 * Save a snapshot to the given URL.
 * \returns YES on success.
 */
- (BOOL)saveSnapshotToURL:(NSURL *)url
                    error:(NSError *_Nullable *_Nullable)outError;

/**
 * Load a snapshot from the given URL.
 * \returns YES on success.
 */
- (BOOL)loadSnapshotFromURL:(NSURL *)url
                      error:(NSError *_Nullable *_Nullable)outError;

@end

NS_ASSUME_NONNULL_END
