/**
 * VICELibraryPopoverController.h
 *
 * A slide-out drawer panel that lists all game boxes from ~/C64 Games/.
 * The drawer slides in from the left edge of the emulator window.
 * Clicking a game launches it; clicking the toolbar button again dismisses it.
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface VICELibraryPopoverController : NSObject

/**
 * Toggle the drawer open/closed, anchored to parentWindow.
 * If already open, closes it. If closed, rebuilds the list and slides it in.
 */
- (void)toggleForWindow:(NSWindow *)parentWindow;

/** Close the drawer if it is currently open. */
- (void)close;

@end

NS_ASSUME_NONNULL_END
