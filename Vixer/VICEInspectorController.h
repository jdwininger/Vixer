/**
 * VICEInspectorController.h
 *
 * Singleton floating inspector panel — the per-gamebox settings window,
 * modelled on Boxer's BXInspectorController.
 *
 * The panel has four tabs:
 *
 *   Gamebox  — cover art dropzone + launch settings
 *   CPU      — emulation speed, SID chip, TV standard, drive emulation
 *   Joystick — keyboard/gamepad port assignment
 *   Drives   — disk image management (mount, unmount, drag-drop)
 *
 * The panel is always dark (dark appearance) and floats above the
 * emulator window.  It updates automatically when the represented
 * session changes.
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class VICESession;

@interface VICEInspectorController : NSWindowController

// -------------------------------------------------------------------------
// Lifecycle

/** Returns the shared instance, creating the panel if needed. */
+ (instancetype)sharedController;

/** Toggle the inspector panel open/closed. */
+ (void)toggleInspector;

// -------------------------------------------------------------------------
// Session binding

/**
 * The session whose gamebox, drives, and settings the inspector reflects.
 * Set automatically by VICESession when it becomes the active document.
 * Setting to nil clears all displayed data.
 */
@property (nonatomic, weak, nullable) VICESession *representedSession;

@end

NS_ASSUME_NONNULL_END
