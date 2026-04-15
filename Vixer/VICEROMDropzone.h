/**
 * VICEROMDropzone.h
 *
 * NSButton subclass that renders a drop-target widget for one C64 ROM.
 * Mirrors BOXER's BXMT32ROMDropzone.
 *
 * The button is styled entirely via CALayer; the standard NSButton
 * bezel is suppressed.  Visual states:
 *
 *   Missing    — dashed grey border, chip icon (dim), "Drop KERNAL here"
 *   Installed  — solid green border, chip icon, ROM name, green tick badge
 *   Highlighted — dashed bright border + glow (shown during drag-over)
 *
 * The owning view (VICEPreferencesController's ROM tab panel) handles
 * NSDraggingDestination.  When a drag enters, the controller sets
 * -highlighted = YES on the appropriate dropzone.
 */

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import "VICEROMType.h"

NS_ASSUME_NONNULL_BEGIN

@interface VICEROMDropzone : NSButton <CALayerDelegate>

/** Which ROM this widget represents. Setting this updates the displayed label. */
@property (nonatomic) VICEROMType romType;

/**
 * Whether a ROM of this type is currently installed.
 * Setting this toggles the installed/missing visual state.
 */
@property (nonatomic, getter=isInstalled) BOOL installed;

@end

NS_ASSUME_NONNULL_END
