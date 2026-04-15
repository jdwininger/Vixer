/**
 * VICESession.h
 *
 * NSDocument subclass — the central orchestrator for one open C64 session.
 * Mirrors BOXER's BXSession.
 *
 * VICESession:
 *  - Creates and owns a VICEEmulator instance.
 *  - Mounts disks / tapes / cartridges derived from the gamebox or a
 *    directly-dropped file.
 *  - Implements VICEEmulatorDelegate, routing frame data to the window
 *    controller and lifecycle events to the UI.
 *  - Persists per-gamebox settings in NSUserDefaults.
 */

#import <Cocoa/Cocoa.h>
#import "VICEEmulatorDelegate.h"

@class VICEEmulator;
@class VICEGamebox;
@class VICEDisk;
@class VICEWindowController;

NS_ASSUME_NONNULL_BEGIN


@interface VICESession : NSDocument <VICEEmulatorDelegate>

// -------------------------------------------------------------------------
// Core objects

/** The emulator instance this session manages. */
@property (nonatomic, readonly) VICEEmulator *emulator;

/**
 * The gamebox this session was opened from, if any.
 * Nil when the session was opened from a bare disk/tape/cartridge file.
 */
@property (nonatomic, readonly, nullable) VICEGamebox *gamebox;

/**
 * The file the user actually dropped / opened (may be inside gamebox,
 * or a standalone disk/tape/cartridge image).  Nil for bare gamebox.
 */
@property (nonatomic, copy, nullable) NSURL *targetURL;

// -------------------------------------------------------------------------
// State

/** YES once the VICE thread is running. */
@property (nonatomic, readonly, getter=isRunning) BOOL running;

// -------------------------------------------------------------------------
// Drive management

/**
 * Currently attached disks, keyed by drive unit number (8–11).
 * KVO-observable.
 */
@property (nonatomic, readonly) NSDictionary<NSNumber *, VICEDisk *> *mountedDisks;

/**
 * Attach a disk to a drive unit.  Unit is chosen automatically if
 * disk.preferredUnit is already occupied.  Always auto-types
 * LOAD"*",<unit>,1 + RUN if the emulator is already running.
 */
- (BOOL)mountDisk:(VICEDisk *)disk error:(NSError *_Nullable *_Nullable)outError;

/**
 * Like -mountDisk:error: but lets the caller suppress the auto-LOAD
 * (pass NO to just attach the disk without typing anything into the C64).
 */
- (BOOL)mountDisk:(VICEDisk *)disk
          autoRun:(BOOL)autoRun
            error:(NSError *_Nullable *_Nullable)outError;

/** Detach the disk from the given unit. */
- (void)unmountDiskFromUnit:(NSUInteger)unit;

// -------------------------------------------------------------------------
// Gamebox settings (persisted to NSUserDefaults per gamebox identifier)

/** Per-game integer setting. */
- (void)setGameSetting:(id)value forKey:(NSString *)key;
- (nullable id)gameSettingForKey:(NSString *)key;

@end

NS_ASSUME_NONNULL_END
