/**
 * VICEImportController.h
 *
 * Boxer-style two-page game import wizard.
 *
 *  Page 1 — Drop zone
 *    Dashed drop area, accepts .d64/.d81/.tap/.crt etc.
 *    Transitions to page 2 after successful drop.
 *
 *  Page 2 — Completion / editing
 *    "Congratulations!" message with editable name + cover-art drop well.
 *    Buttons: Show in Finder / Close / Launch game.
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface VICEImportController : NSWindowController

/** Show (or bring to front) the import window, always starting on page 1. */
- (void)showImportWindow;

@end

NS_ASSUME_NONNULL_END
