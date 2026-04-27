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

// -------------------------------------------------------------------------
// Per-gamebox inspector setting keys
// Stored via -setGameSetting:forKey: so each gamebox remembers its own
// hardware and display configuration independently of global preferences.

extern NSString * const VICEGameSettingCPUSpeed;            ///< NSInteger percent (e.g. 100)
extern NSString * const VICEGameSettingTVStandard;          ///< NSInteger: 0=PAL, 1=NTSC
extern NSString * const VICEGameSettingSID1Model;           ///< NSInteger: 0=6581, 1=8580
extern NSString * const VICEGameSettingExtraSIDCount;       ///< NSInteger: 0–2
extern NSString * const VICEGameSettingSID2Model;           ///< NSInteger: 0=6581, 1=8580
extern NSString * const VICEGameSettingSID2Address;         ///< NSInteger (e.g. 0xDE00)
extern NSString * const VICEGameSettingSID3Model;           ///< NSInteger
extern NSString * const VICEGameSettingSID3Address;         ///< NSInteger
extern NSString * const VICEGameSettingTrueDriveEmulation;  ///< BOOL
extern NSString * const VICEGameSettingWarpOnStartup;       ///< BOOL
extern NSString * const VICEGameSettingSIDFilter;           ///< BOOL
extern NSString * const VICEGameSettingSIDSampling;         ///< NSInteger: 0=Fast, 1=Interp, 2=Resamp
extern NSString * const VICEGameSettingREUEnabled;          ///< BOOL
extern NSString * const VICEGameSettingREUSizeKB;           ///< NSInteger KB (128–16384)
extern NSString * const VICEGameSettingRenderingStyle;      ///< NSInteger (VICERenderingStyle)
extern NSString * const VICEGameSettingBorderMode;          ///< NSInteger (VICE border mode: 0,1,3)
extern NSString * const VICEGameSettingGamepadPort;         ///< NSInteger: 0=port1, 1=port2
extern NSString * const VICEGameSettingMouseJoystick;       ///< BOOL
extern NSString * const VICEGameSettingMousePort;           ///< NSInteger: 0=port1, 1=port2
extern NSString * const VICEGameSettingAutoFire;            ///< BOOL
extern NSString * const VICEGameSettingAutoFireRate;        ///< NSInteger Hz (e.g. 4, 8, 15)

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

/**
 * Begin emulation.  Called automatically by makeWindowControllers when the
 * session is opened normally; also called by VICEWindowController when
 * swapping a session into an existing window without creating a new one.
 */
- (void)startEmulation;

@end

NS_ASSUME_NONNULL_END
