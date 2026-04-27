/**
 * VICEWindowController.h
 *
 * NSWindowController managing the C64 emulator window.
 * Mirrors BOXER's BXDOSWindowController.
 *
 * Contains:
 *  - VICEMetalView (the C64 screen)
 *  - VICEInputController (keyboard + joystick routing)
 *  - A bottom status bar (drive LED + status text)
 *
 * Frame data arrives on the VICE thread; -didRenderFrame:width:height:
 * forwards it to the Metal view, which uploads the texture and requests
 * a redraw on the main thread.
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class VICEMetalView;
@class VICEInputController;
@class VICESession;

@interface VICEWindowController : NSWindowController

/** The Metal rendering view. */
@property (nonatomic, strong, nullable) IBOutlet VICEMetalView *renderingView;

/** The input controller (keyboard / joystick). */
@property (nonatomic, strong, nullable) VICEInputController *inputController;

// -------------------------------------------------------------------------
// Called by VICESession

/**
 * Wire the input controller's session reference.
 * Called from makeWindowControllers because initWithWindow: never triggers
 * windowDidLoad, so self.document is nil at init time.
 */
- (void)wireSession:(VICESession *)session;

/**
 * Close the current session and load a new gamebox URL into this same window.
 * Used by the library drawer so clicking a game reuses the existing window
 * instead of opening a new one.
 */
- (void)loadGameboxURL:(NSURL *)url;

/**
 * Deliver a new RGBA frame to the rendering view.
 * Safe to call from any thread.
 */
- (void)didRenderFrame:(const uint8_t *)bytes
                 width:(NSUInteger)width
                height:(NSUInteger)height;

/** Show a status-bar message. Must be called from the main thread. */
- (void)displayStatusText:(NSString *)text;

/**
 * Update drive LED indicators in the status bar.
 * state is the VICEDriveEnableState bitmask (drive 8 = bit 0 … drive 11 = bit 3).
 * ledColors has an NSNumber per LED (0 = off, 1 = active).
 * Must be called from the main thread.
 */
- (void)updateDriveState:(NSUInteger)state ledColors:(nullable NSArray<NSNumber *> *)ledColors;

/** Capture the current C64 frame and present a Save panel to save it as a PNG. */
- (IBAction)takeScreenshot:(id)sender;

@end

NS_ASSUME_NONNULL_END
