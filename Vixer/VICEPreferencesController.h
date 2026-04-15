/**
 * VICEPreferencesController.h
 *
 * Singleton window controller for the Vixer Preferences window.
 * Mirrors BOXER's BXPreferencesController.
 *
 * Tabs:
 *   [ROMs]      — Three VICEROMDropzone widgets for KERNAL/BASIC/CHARGEN.
 *   [Emulator]  — TV standard, SID chip, true drive emulation, warp.
 *   [Audio]     — (stub — future use)
 *
 * Drag-and-drop:
 *   The ROM tab's VICEROMPanelView registers for file drags and forwards
 *   all NSDraggingDestination calls to this controller (dragDelegate).
 *   On drop it calls -[VICEAppController importC64ROMsFromURLs:error:].
 *
 * The window is built programmatically — no XIB required.
 */

#import <Cocoa/Cocoa.h>
#import "VICEROMPanelView.h"

NS_ASSUME_NONNULL_BEGIN

@interface VICEPreferencesController : NSWindowController <VICEROMPanelViewDragDelegate>

/** Returns (creating if necessary) the shared instance. */
+ (instancetype)sharedController;

/** Open the preferences window and bring it to the front. */
+ (void)openPreferences;

/** Open the preferences window directly on the ROMs tab.
 *  Called on first launch when ROMs are not yet installed. */
+ (void)openPreferencesOnROMTab;

/** Register NSUserDefaults fallback values.  Must be called before any
 *  VICESession reads emulator preferences.  Safe to call multiple times. */
+ (void)registerDefaults;

@end

NS_ASSUME_NONNULL_END
