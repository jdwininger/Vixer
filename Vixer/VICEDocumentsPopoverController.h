/**
 * VICEDocumentsPopoverController.h
 *
 * A slide-up drawer that lists all documents from the active gamebox's
 * Documentation/ folder.  Mirrors the Library drawer but shows related
 * files (PDFs, images, text files, etc.) instead of games.
 *
 * Supports drag-and-drop: drop any files onto the drawer to copy them
 * into the gamebox's Documentation/ folder.
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class VICEGamebox;

@interface VICEDocumentsPopoverController : NSObject

/**
 * Toggle the drawer open/closed, anchored to parentWindow.
 * Pass the current gamebox so the drawer can show its documents.
 * If gamebox is nil an empty state is shown.
 */
- (void)toggleForWindow:(NSWindow *)parentWindow
                gamebox:(nullable VICEGamebox *)gamebox;

/** Close the drawer if it is currently open. */
- (void)close;

@end

NS_ASSUME_NONNULL_END
