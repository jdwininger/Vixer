/**
 * VICEEmulatorDelegate.h
 *
 * Protocol through which VICEEmulator communicates lifecycle events,
 * rendered frames, and status changes back to VICESession.
 *
 * All methods are called from background threads unless noted otherwise.
 */

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

@class VICEEmulator;

NS_ASSUME_NONNULL_BEGIN


// -------------------------------------------------------------------------
// Drive LED state (mirrors ui_drive_enable_t)
// -------------------------------------------------------------------------

typedef NS_OPTIONS(NSUInteger, VICEDriveEnableState) {
    VICEDriveEnableNone  = 0,
    VICEDriveEnable0     = 1 << 0,
    VICEDriveEnable1     = 1 << 1,
    VICEDriveEnable2     = 1 << 2,
    VICEDriveEnable3     = 1 << 3,
};


// -------------------------------------------------------------------------
// VICEEmulatorDelegate
// -------------------------------------------------------------------------

@protocol VICEEmulatorDelegate <NSObject>
@required

/**
 * Called once per emulated frame (from the VICE thread) with a freshly
 * converted RGBA buffer.  Implementations should upload to a MTLTexture
 * and signal the render view to present on the main thread.
 *
 * \param emulator  The emitting emulator instance.
 * \param bytes     RGBA pixel data, \c width × \c height × 4 bytes.
 *                  The pointer is only valid for the duration of this call.
 * \param width     Frame width in pixels.
 * \param height    Frame height in pixels.
 */
- (void)emulator:(VICEEmulator *)emulator
   didRenderFrame:(const uint8_t *)bytes
            width:(NSUInteger)width
           height:(NSUInteger)height;

/**
 * The VICE thread has started and the machine is running.
 * Called from the VICE background thread.
 */
- (void)emulatorDidStart:(VICEEmulator *)emulator;

/**
 * The VICE emulation loop has exited.
 * Called from the VICE background thread.
 */
- (void)emulatorDidExit:(VICEEmulator *)emulator;

@optional

/** VICE wants to display a status-bar or HUD message. */
- (void)emulator:(VICEEmulator *)emulator didUpdateStatusText:(NSString *)text;

/** Drive LED / enable state changed. */
- (void)emulator:(VICEEmulator *)emulator
    didChangeDriveState:(VICEDriveEnableState)state
             ledColors:(nullable NSArray<NSNumber *> *)ledColors;

/** CPU JAM — return YES to power-cycle, NO to reset the CPU. */
- (BOOL)emulatorShouldPowerCycleAfterJAM:(VICEEmulator *)emulator
                               jamMessage:(NSString *)message;

@end

NS_ASSUME_NONNULL_END
