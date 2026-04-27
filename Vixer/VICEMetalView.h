/**
 * VICEMetalView.h
 *
 * MTKView subclass that acts as the C64 screen.
 * Mirrors the role of BOXER's BXMetalRenderingView.
 *
 * Each time a new frame arrives from the VICE thread via
 * -updateWithRGBABytes:width:height:, the bytes are uploaded to a
 * MTLTexture and the view is flagged for re-draw.  The draw call then
 * renders the texture into the full view bounds via a simple textured quad,
 * preserving the C64's 4:3 aspect ratio with letterboxing.
 *
 * Rendering is intentionally minimal: a single render pass with a
 * bilinear-filtered nearest-or-linear upscale.  CRT / shader effects
 * can be layered on later.
 */

#import <MetalKit/MetalKit.h>

NS_ASSUME_NONNULL_BEGIN

/** Rendering style — mirrors BOXER's BXRenderingStyle. */
typedef NS_ENUM(NSUInteger, VICERenderingStyle) {
    VICERenderingStyleNormal  = 0,  ///< Nearest-neighbour (crisp pixels)
    VICERenderingStyleSmooth,       ///< Bilinear (soft, anti-aliased)
    VICERenderingStyleCRT,          ///< CRT scanline simulation (future)
};

@interface VICEMetalView : MTKView

/** Current rendering style.  KVO-observable.  Default: VICERenderingStyleSmooth. */
@property (nonatomic) VICERenderingStyle renderingStyle;

/**
 * Deliver a new RGBA frame.
 * Safe to call from any thread.
 */
- (void)updateWithRGBABytes:(const uint8_t *)bytes
                      width:(NSUInteger)width
                     height:(NSUInteger)height;

/** The viewport rect within the view's bounds that the frame occupies (letterboxed). */
@property (nonatomic, readonly) CGRect viewportRect;

/**
 * Synchronously captures the current C64 frame as PNG data.
 * Returns nil if no frame has been rendered yet.
 * Thread-safe.
 */
- (nullable NSData *)captureScreenshotPNGData;

@end

NS_ASSUME_NONNULL_END
