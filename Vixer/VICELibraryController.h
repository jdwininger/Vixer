/**
 * VICELibraryController.h
 *
 * Boxer-style welcome panel shown at startup. Three large buttons:
 *   1. Browse your games  — opens ~/C64 Games/ in Finder
 *   2. Import a new game  — drop zone for disk/tape/cartridge images
 *   3. Open C64 BASIC     — starts VICE with no disk (pure BASIC prompt)
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface VICELibraryController : NSWindowController <NSDraggingDestination>

/** ~/C64 Games/ — created on first access. */
@property (nonatomic, readonly) NSURL *gamesFolderURL;

/** Show the welcome window. */
- (void)showLibrary;

@end

NS_ASSUME_NONNULL_END
