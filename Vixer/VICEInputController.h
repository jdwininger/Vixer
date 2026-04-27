/**
 * VICEInputController.h
 *
 * Captures keyboard, mouse, and joystick input from the C64 window
 * and routes it to VICEEmulator.
 *
 * Keyboard: NSEvent.keyCode → C64 matrix → queued for VICE thread.
 * Joystick: GameController.framework GCController events → queued.
 * Mouse:    Locked-pointer delta → VICEJoystickPort2 (optional mouse-as-joystick).
 */

#import <Cocoa/Cocoa.h>
#import "VICEEmulator.h"

@class VICESession;
@class VICEMetalView;

NS_ASSUME_NONNULL_BEGIN

@interface VICEInputController : NSObject

/** The session whose emulator receives input events. */
@property (nonatomic, weak, nullable) VICESession *session;

/**
 * Designated initialiser.
 * \p view is the rendering view that keyboard / mouse events are captured from.
 */
- (instancetype)initWithView:(VICEMetalView *)view;

// -------------------------------------------------------------------------
// Joystick port assignment

/** Which joystick port a connected GCController controls. Default: port 2. */
@property (nonatomic) VICEJoystickPort gamepadJoystickPort;

// -------------------------------------------------------------------------
// Mouse-as-joystick

/** When YES, relative mouse movement drives the joystick in mouseJoystickPort. */
@property (nonatomic, getter=isMouseJoystickEnabled) BOOL mouseJoystickEnabled;

/** The port that mouse movement drives when mouseJoystickEnabled is YES.  Default: port 2. */
@property (nonatomic) VICEJoystickPort mouseJoystickPort;

// -------------------------------------------------------------------------
// Auto-fire

/**
 * When YES, holding the fire button (A / X) causes fire to pulse automatically
 * at autoFireRate rather than staying continuously on.
 */
@property (nonatomic, getter=isAutoFireEnabled) BOOL autoFireEnabled;

/**
 * Auto-fire pulse rate in activations per second. Default: 8.
 * Effective values: 4 (slow), 8 (normal), 15 (fast).
 */
@property (nonatomic) NSUInteger autoFireRate;

@end

NS_ASSUME_NONNULL_END
