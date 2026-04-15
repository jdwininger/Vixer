/**
 * VICEAppController.h
 *
 * NSDocumentController + NSApplicationDelegate for the Vixer app.
 * Mirrors BOXER's BXAppController.
 *
 * Responsibilities:
 *  - Open .vixer gameboxes, disk/tape/cartridge images, and snapshots.
 *  - Provide app-level actions (preferences, about panel, Help).
 *  - Track the currently active session via -currentSession.
 */

#import <Cocoa/Cocoa.h>

@class VICESession;
@class VICELibraryController;

NS_ASSUME_NONNULL_BEGIN

@interface VICEAppController : NSDocumentController <NSApplicationDelegate>

/** The frontmost running session, or nil. */
@property (nonatomic, readonly, nullable) VICESession *currentSession;

/** The game library shelf window. */
@property (nonatomic, readonly) VICELibraryController *libraryController;

/** Show the game library / welcome window. */
- (IBAction)showGameLibrary:(nullable id)sender;

/** Open a bare C64 BASIC session (no disk). */
- (IBAction)openBasic:(nullable id)sender;

// -------------------------------------------------------------------------
// IBActions available in the Responder Chain

/** Open the Preferences window. */
- (IBAction)openPreferences:(id)sender;

/** Show the About panel. */
- (IBAction)openAboutPanel:(nullable id)sender;

// Emulator control (forward to the running session)
- (IBAction)hardReset:(id)sender;
- (IBAction)softReset:(id)sender;
- (IBAction)togglePause:(id)sender;
- (IBAction)toggleWarp:(id)sender;
- (IBAction)insertDisk:(id)sender;
- (IBAction)ejectDisk:(id)sender;
- (IBAction)saveSnapshot:(id)sender;
- (IBAction)loadSnapshot:(id)sender;

// View / rendering style
- (IBAction)setRenderingStyleNormal:(id)sender;
- (IBAction)setRenderingStyleSmooth:(id)sender;
- (IBAction)setRenderingStyleCRT:(id)sender;

@end

NS_ASSUME_NONNULL_END
