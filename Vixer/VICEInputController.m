/**
 * VICEInputController.m
 *
 * Bridges AppKit keyboard/mouse events → VICEEmulator input queue.
 * Also hooks GameController.framework for connected gamepads.
 */

#import "VICEInputController.h"
#import "VICESession.h"
#import "VICEEmulator.h"
#import "VICEMetalView.h"

#import <GameController/GameController.h>

// -------------------------------------------------------------------------
// Private interface
// -------------------------------------------------------------------------

@interface VICEInputController ()
@property (nonatomic, weak)   VICEMetalView *view;
@property (nonatomic, strong, nullable) id keyboardMonitor;
@property (nonatomic, strong, nullable) id mouseMonitor;
@end


@implementation VICEInputController

- (instancetype)initWithView:(VICEMetalView *)view
{
    self = [super init];
    if (self) {
        _view                  = view;
        _gamepadJoystickPort   = VICEJoystickPort2;
        _mouseJoystickPort     = VICEJoystickPort2;
        _mouseJoystickEnabled  = NO;

        [self _installEventMonitors];
        [self _setupGameControllerNotifications];
    }
    return self;
}

- (void)dealloc
{
    if (_keyboardMonitor) [NSEvent removeMonitor:_keyboardMonitor];
    if (_mouseMonitor)    [NSEvent removeMonitor:_mouseMonitor];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// -------------------------------------------------------------------------
// Keyboard event monitors
// -------------------------------------------------------------------------

- (void)_installEventMonitors
{
    __weak __typeof__(self) weakSelf = self;

    // Local monitor — events directed at our window
    _keyboardMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:
                        NSEventMaskKeyDown | NSEventMaskKeyUp | NSEventMaskFlagsChanged
                                                             handler:^NSEvent *(NSEvent *event) {
        [weakSelf _handleKeyEvent:event];
        // Consume keyboard events so AppKit doesn't beep on unrecognised keys
        return nil;
    }];

    if (_mouseJoystickEnabled) {
        [self _installMouseMonitor];
    }
}

- (void)_installMouseMonitor
{
    __weak __typeof__(self) weakSelf = self;
    _mouseMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskMouseMoved
                                                          handler:^NSEvent *(NSEvent *event) {
        [weakSelf _handleMouseMoved:event];
        return event;
    }];
}

- (void)setMouseJoystickEnabled:(BOOL)mouseJoystickEnabled
{
    _mouseJoystickEnabled = mouseJoystickEnabled;
    if (mouseJoystickEnabled && !_mouseMonitor) {
        [self _installMouseMonitor];
    } else if (!mouseJoystickEnabled && _mouseMonitor) {
        [NSEvent removeMonitor:_mouseMonitor];
        _mouseMonitor = nil;
    }
}

// -------------------------------------------------------------------------
// Keyboard → emulator
// -------------------------------------------------------------------------

- (void)_handleKeyEvent:(NSEvent *)event
{
    VICESession *session = self.session;
    VICEEmulator *emulator = session.emulator;
    if (!emulator) return;

    unsigned short keyCode   = event.keyCode;
    NSUInteger     modifiers = event.modifierFlags;

    if (event.type == NSEventTypeKeyDown) {
        // Any physical key press ends the warp-until-input mode.
        [emulator disableWarpUntilInput];
        [emulator keyDownWithMacKeyCode:keyCode modifiers:modifiers];
    } else if (event.type == NSEventTypeKeyUp) {
        [emulator keyUpWithMacKeyCode:keyCode modifiers:modifiers];
    } else if (event.type == NSEventTypeFlagsChanged) {
        // Modifier keys generate FlagsChanged, not KeyDown/KeyUp.
        // Determine press vs release from the flag delta.
        NSUInteger mask = [self _modifierMaskForKeyCode:keyCode];
        if (mask) {
            if (modifiers & mask) {
                [emulator keyDownWithMacKeyCode:keyCode modifiers:modifiers];
            } else {
                [emulator keyUpWithMacKeyCode:keyCode modifiers:modifiers];
            }
        }
    }
}


- (NSUInteger)_modifierMaskForKeyCode:(unsigned short)keyCode
{
    // kVK_Shift = 0x38, kVK_RightShift = 0x3C, kVK_Control = 0x3B,
    // kVK_Option = 0x3A, kVK_Command = 0x37
    switch (keyCode) {
        case 0x38: case 0x3C: return NSEventModifierFlagShift;
        case 0x3B: case 0x3E: return NSEventModifierFlagControl;
        case 0x3A: case 0x3D: return NSEventModifierFlagOption;
        case 0x37: case 0x36: return NSEventModifierFlagCommand;
        default:              return 0;
    }
}

// -------------------------------------------------------------------------
// Mouse → joystick (optional)
// -------------------------------------------------------------------------

- (void)_handleMouseMoved:(NSEvent *)event
{
    VICEEmulator *emulator = self.session.emulator;
    if (!emulator) return;

    CGFloat dx = event.deltaX;
    CGFloat dy = event.deltaY;

    VICEJoystickState state = VICEJoystickNone;
    if (dx < -1.0) state |= VICEJoystickLeft;
    if (dx >  1.0) state |= VICEJoystickRight;
    if (dy < -1.0) state |= VICEJoystickUp;
    if (dy >  1.0) state |= VICEJoystickDown;

    [emulator setJoystickState:state forPort:_mouseJoystickPort];
}

- (void)setGamepadJoystickPort:(VICEJoystickPort)gamepadJoystickPort
{
    _gamepadJoystickPort = gamepadJoystickPort;

    // Clear any stale joystick state on the old port so buttons don't get stuck.
    // Also reconfigure all connected controllers so their handlers re-bind immediately
    // rather than waiting for the next input event.
    for (GCController *controller in [GCController controllers]) {
        [self _configureController:controller];
    }
}

// -------------------------------------------------------------------------
// GameController.framework
// -------------------------------------------------------------------------

- (void)_setupGameControllerNotifications
{
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_controllerConnected:)
                                                 name:GCControllerDidConnectNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_controllerDisconnected:)
                                                 name:GCControllerDidDisconnectNotification
                                               object:nil];

    // Configure any already-connected controllers
    for (GCController *controller in [GCController controllers]) {
        [self _configureController:controller];
    }
}

- (void)_controllerConnected:(NSNotification *)note
{
    GCController *controller = note.object;
    [self _configureController:controller];
}

- (void)_controllerDisconnected:(NSNotification *)note
{
    // Nothing persistent to clean up — block handlers are released with the controller.
}

- (void)_configureController:(GCController *)controller
{
    __weak __typeof__(self) weakSelf = self;

    GCExtendedGamepad *gamepad = controller.extendedGamepad;
    if (!gamepad) return;

    gamepad.valueChangedHandler = ^(GCExtendedGamepad *gamepad, GCControllerElement *element) {
        __strong __typeof__(weakSelf) self = weakSelf;
        if (!self) return;

        VICEEmulator *emulator = self.session.emulator;
        if (!emulator) return;

        // Read the port assignment dynamically so inspector changes take effect
        // immediately even on an already-connected controller.
        VICEJoystickPort port = self.gamepadJoystickPort;

        VICEJoystickState state = VICEJoystickNone;

        // D-pad
        if (gamepad.dpad.left.isPressed  || gamepad.leftThumbstick.xAxis.value < -0.5)
            state |= VICEJoystickLeft;
        if (gamepad.dpad.right.isPressed || gamepad.leftThumbstick.xAxis.value >  0.5)
            state |= VICEJoystickRight;
        if (gamepad.dpad.up.isPressed    || gamepad.leftThumbstick.yAxis.value >  0.5)
            state |= VICEJoystickUp;
        if (gamepad.dpad.down.isPressed  || gamepad.leftThumbstick.yAxis.value < -0.5)
            state |= VICEJoystickDown;

        // Buttons → fire & jump
        if (gamepad.buttonA.isPressed || gamepad.buttonX.isPressed)
            state |= VICEJoystickFire1;
        if (gamepad.buttonB.isPressed)
            state |= VICEJoystickUp;
        if (gamepad.buttonY.isPressed)
            state |= VICEJoystickFire2;

        [emulator setJoystickState:state forPort:port];

        // Any non-zero gamepad input (button or stick) ends warp-until-input.
        if (state != VICEJoystickNone) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [emulator disableWarpUntilInput];
            });
        }
    };
}

@end
