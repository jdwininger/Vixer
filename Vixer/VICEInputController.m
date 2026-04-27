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
// Auto-fire state (main-thread only)
@property (nonatomic, strong, nullable) NSTimer *autoFireTimer;
@property (nonatomic) BOOL autoFirePhase;
@property (nonatomic) VICEJoystickState lastDirState;  // directional + fire2 bits, no fire1
@property (nonatomic) BOOL fireButtonHeld;             // physical A/X button state
@property (nonatomic) BOOL menuButtonHeld;             // Start/Menu button state
@property (nonatomic) BOOL optionsButtonHeld;          // Select/Options button state
@property (nonatomic) BOOL yButtonHeld;                // Y button state (→ Space)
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
        _autoFireRate          = 8;
        _autoFireEnabled       = NO;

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

        VICEJoystickPort port = self.gamepadJoystickPort;

        // Directional state — does NOT include fire1 (handled separately for auto-fire).
        VICEJoystickState dirState = VICEJoystickNone;

        // D-pad / left stick
        if (gamepad.dpad.left.isPressed  || gamepad.leftThumbstick.xAxis.value < -0.5)
            dirState |= VICEJoystickLeft;
        if (gamepad.dpad.right.isPressed || gamepad.leftThumbstick.xAxis.value >  0.5)
            dirState |= VICEJoystickRight;
        if (gamepad.dpad.up.isPressed    || gamepad.leftThumbstick.yAxis.value >  0.5)
            dirState |= VICEJoystickUp;
        if (gamepad.dpad.down.isPressed  || gamepad.leftThumbstick.yAxis.value < -0.5)
            dirState |= VICEJoystickDown;

        // B = jump up (immediate, never auto-fired)
        if (gamepad.buttonB.isPressed)
            dirState |= VICEJoystickUp;

        // Y → Space bar (0x31)
        BOOL yHeld = gamepad.buttonY.isPressed;
        if (yHeld != self.yButtonHeld) {
            self.yButtonHeld = yHeld;
            if (yHeld) {
                [emulator keyDownWithMacKeyCode:0x31 modifiers:0];
            } else {
                [emulator keyUpWithMacKeyCode:0x31 modifiers:0];
            }
        }

        // A / X = fire1 — goes through auto-fire if enabled.
        BOOL fireHeld = gamepad.buttonA.isPressed || gamepad.buttonX.isPressed;

        // Store for auto-fire timer to read.
        self.lastDirState = dirState;

        if (self.isAutoFireEnabled) {
            BOOL wasHeld = self.fireButtonHeld;
            self.fireButtonHeld = fireHeld;
            if (fireHeld && !wasHeld) {
                dispatch_async(dispatch_get_main_queue(), ^{ [self _startAutoFire]; });
            } else if (!fireHeld && wasHeld) {
                dispatch_async(dispatch_get_main_queue(), ^{ [self _stopAutoFire]; });
            }
            // Push directional update immediately; fire is handled by the timer.
            [emulator setJoystickState:dirState forPort:port];
        } else {
            VICEJoystickState state = dirState;
            if (fireHeld) state |= VICEJoystickFire1;
            [emulator setJoystickState:state forPort:port];
        }

        // Menu (Start) button → Run/Stop (Mac Escape, 0x35)
        BOOL menuHeld = gamepad.buttonMenu.isPressed;
        if (menuHeld != self.menuButtonHeld) {
            self.menuButtonHeld = menuHeld;
            if (menuHeld) {
                [emulator keyDownWithMacKeyCode:0x35 modifiers:0];
            } else {
                [emulator keyUpWithMacKeyCode:0x35 modifiers:0];
            }
        }

        // Options (Select) button → Return (0x24); not present on all controllers.
        if (gamepad.buttonOptions) {
            BOOL optionsHeld = gamepad.buttonOptions.isPressed;
            if (optionsHeld != self.optionsButtonHeld) {
                self.optionsButtonHeld = optionsHeld;
                if (optionsHeld) {
                    [emulator keyDownWithMacKeyCode:0x24 modifiers:0];
                } else {
                    [emulator keyUpWithMacKeyCode:0x24 modifiers:0];
                }
            }
        }

        // Any non-zero input ends warp-until-input.
        VICEJoystickState totalState = dirState | (fireHeld ? VICEJoystickFire1 : 0);
        if (totalState != VICEJoystickNone) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [emulator disableWarpUntilInput];
            });
        }
    };
}

// -------------------------------------------------------------------------
// Auto-fire  (all methods must run on the main thread)
// -------------------------------------------------------------------------

- (void)_startAutoFire
{
    [_autoFireTimer invalidate];
    _autoFirePhase = NO;
    NSTimeInterval halfPeriod = 0.5 / (NSTimeInterval)MAX(1, _autoFireRate);
    _autoFireTimer = [NSTimer scheduledTimerWithTimeInterval:halfPeriod
                                                      target:self
                                                    selector:@selector(_autoFireTick:)
                                                    userInfo:nil
                                                     repeats:YES];
}

- (void)_stopAutoFire
{
    [_autoFireTimer invalidate];
    _autoFireTimer = nil;
    // Immediately clear fire1 so the button doesn't get stuck on.
    [self.session.emulator setJoystickState:_lastDirState forPort:_gamepadJoystickPort];
}

- (void)_autoFireTick:(NSTimer *)t
{
    if (!_fireButtonHeld) {
        [self _stopAutoFire];
        return;
    }
    _autoFirePhase = !_autoFirePhase;
    VICEJoystickState st = _lastDirState;
    if (_autoFirePhase) st |= VICEJoystickFire1;
    [self.session.emulator setJoystickState:st forPort:_gamepadJoystickPort];
}

- (void)setAutoFireEnabled:(BOOL)autoFireEnabled
{
    _autoFireEnabled = autoFireEnabled;
    if (!autoFireEnabled) {
        [_autoFireTimer invalidate];
        _autoFireTimer = nil;
        _fireButtonHeld = NO;
    }
}

- (void)setAutoFireRate:(NSUInteger)autoFireRate
{
    _autoFireRate = MAX(1, autoFireRate);
    if (_autoFireTimer.isValid) {
        [self _startAutoFire];  // restart at new rate
    }
}

@end
