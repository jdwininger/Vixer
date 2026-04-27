/**
 * VICEMetalView.m
 *
 * Metal rendering view for the C64 screen.
 *
 * Pipeline:
 *   1. VICE thread calls -updateWithRGBABytes:width:height:
 *   2. Bytes are uploaded to _frameTexture (BGRA8Unorm)
 *   3. MTKView calls -drawInMTKView: on the main thread
 *   4. A render pass blits _frameTexture → the drawable via a textured quad
 *      that respects a 4:3 aspect ratio within the view bounds.
 *
 * Shaders live in VICEShaders.metal in the same target.
 */

#import "VICEMetalView.h"
#import "VICESession.h"
#import "VICEEmulator.h"
#import "VICEDisk.h"
#import <Metal/Metal.h>
#import <simd/simd.h>
#import <os/lock.h>

// -------------------------------------------------------------------------
// Vertex layout shared with the shader
// -------------------------------------------------------------------------

typedef struct {
    simd_float2 position;   // NDC [-1,1]
    simd_float2 texCoord;   // [0,1]
} VICEVertex;

// CRT uniform — matches CRTParams in VICEShaders.metal
typedef struct {
    simd_float2 frameSize;
    simd_float2 drawableSize;
} VICECRTParams;

// -------------------------------------------------------------------------

@interface VICEMetalView () <MTKViewDelegate>
@end

@implementation VICEMetalView {
    id<MTLDevice>              _device;
    id<MTLCommandQueue>        _commandQueue;
    id<MTLRenderPipelineState> _pipeline;       // Normal / Smooth
    id<MTLRenderPipelineState> _crtPipeline;    // CRT style

    id<MTLTexture>             _frameTexture;    // uploaded from VICE thread
    NSUInteger                 _frameWidth;
    NSUInteger                 _frameHeight;

    id<MTLBuffer>              _vertexBuffer;

    os_unfair_lock             _textureLock;     // guards _frameTexture access
    BOOL                       _newFrameAvailable;
}

// -------------------------------------------------------------------------
// Initialisation
// -------------------------------------------------------------------------

- (instancetype)initWithFrame:(CGRect)frameRect
{
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    self = [super initWithFrame:frameRect device:device];
    if (self) {
        [self _commonInit];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        self.device = MTLCreateSystemDefaultDevice();
        [self _commonInit];
    }
    return self;
}

- (void)_commonInit
{
    _device       = self.device;
    _textureLock  = OS_UNFAIR_LOCK_INIT;
    _renderingStyle = VICERenderingStyleNormal;

    self.delegate          = self;
    self.paused            = YES;   // We drive redraws manually
    self.enableSetNeedsDisplay = NO;
    self.colorPixelFormat  = MTLPixelFormatBGRA8Unorm;
    self.clearColor        = MTLClearColorMake(0, 0, 0, 1);

    _commandQueue = [_device newCommandQueue];
    [self _buildPipeline];
    [self _buildQuadBuffer];

    // Accept file drops (disks, tapes, cartridges) while a game is running.
    [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
}

// -------------------------------------------------------------------------
// Metal setup
// -------------------------------------------------------------------------

- (void)_buildPipeline
{
    NSError *err = nil;
    id<MTLLibrary> lib = [_device newDefaultLibrary];
    if (!lib) {
        NSLog(@"VICEMetalView: no default Metal library — shaders not compiled?");
        return;
    }

    id<MTLFunction> vertFn = [lib newFunctionWithName:@"viceVertexShader"];

    // Normal / Smooth pipeline
    MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
    desc.vertexFunction   = vertFn;
    desc.fragmentFunction = [lib newFunctionWithName:@"viceFragmentShader"];
    desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    _pipeline = [_device newRenderPipelineStateWithDescriptor:desc error:&err];
    if (!_pipeline) {
        NSLog(@"VICEMetalView: pipeline error: %@", err);
    }

    // CRT pipeline (same vertex shader, different fragment shader)
    desc = [[MTLRenderPipelineDescriptor alloc] init];
    desc.vertexFunction   = vertFn;
    desc.fragmentFunction = [lib newFunctionWithName:@"viceCRTFragmentShader"];
    desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    _crtPipeline = [_device newRenderPipelineStateWithDescriptor:desc error:&err];
    if (!_crtPipeline) {
        NSLog(@"VICEMetalView: CRT pipeline error: %@", err);
    }
}

/** Build a full-viewport quad; vertices are updated in -drawInMTKView:. */
- (void)_buildQuadBuffer
{
    // 6 vertices for 2 triangles, positions set at draw time
    _vertexBuffer = [_device newBufferWithLength:sizeof(VICEVertex) * 6
                                         options:MTLResourceStorageModeShared];
}

- (void)_updateQuadForViewport:(CGRect)vp drawableSize:(CGSize)ds
{
    // Convert viewport (points) to NDC
    float l = (float)(2.0 * vp.origin.x / ds.width  - 1.0);
    float r = (float)(2.0 * (vp.origin.x + vp.size.width)  / ds.width  - 1.0);
    float t = (float)(1.0 - 2.0 * vp.origin.y / ds.height);
    float b = (float)(1.0 - 2.0 * (vp.origin.y + vp.size.height) / ds.height);

    VICEVertex verts[6] = {
        {{l, t}, {0, 0}},
        {{r, t}, {1, 0}},
        {{l, b}, {0, 1}},
        {{l, b}, {0, 1}},
        {{r, t}, {1, 0}},
        {{r, b}, {1, 1}},
    };
    memcpy(_vertexBuffer.contents, verts, sizeof(verts));
}

// -------------------------------------------------------------------------
// Frame upload (called from VICE thread)
// -------------------------------------------------------------------------

- (void)updateWithRGBABytes:(const uint8_t *)bytes
                      width:(NSUInteger)width
                     height:(NSUInteger)height
{
    if (width == 0 || height == 0 || !bytes) return;

    os_unfair_lock_lock(&_textureLock);

    // Reallocate texture only if size changed
    if (!_frameTexture ||
        _frameTexture.width  != width ||
        _frameTexture.height != height) {

        MTLTextureDescriptor *td = [MTLTextureDescriptor
                                    texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                 width:width
                                                                height:height
                                                             mipmapped:NO];
        td.usage        = MTLTextureUsageShaderRead;
        td.storageMode  = MTLStorageModeShared;
        _frameTexture   = [_device newTextureWithDescriptor:td];
        _frameWidth     = width;
        _frameHeight    = height;
    }

    MTLRegion region = MTLRegionMake2D(0, 0, width, height);
    [_frameTexture replaceRegion:region
                     mipmapLevel:0
                       withBytes:bytes
                     bytesPerRow:width * 4];

    _newFrameAvailable = YES;
    os_unfair_lock_unlock(&_textureLock);

    // Request a redraw on the main thread
    dispatch_async(dispatch_get_main_queue(), ^{
        [self draw];
    });
}

// -------------------------------------------------------------------------
// Screenshot capture
// -------------------------------------------------------------------------

- (nullable NSData *)captureScreenshotPNGData
{
    os_unfair_lock_lock(&_textureLock);
    id<MTLTexture> tex = _frameTexture;
    NSUInteger w = _frameWidth;
    NSUInteger h = _frameHeight;
    os_unfair_lock_unlock(&_textureLock);

    if (!tex || w == 0 || h == 0) return nil;

    // The texture is MTLPixelFormatRGBA8Unorm with MTLStorageModeShared — getBytes works.
    NSUInteger bytesPerRow = w * 4;
    NSMutableData *raw = [NSMutableData dataWithLength:bytesPerRow * h];
    [tex getBytes:raw.mutableBytes
      bytesPerRow:bytesPerRow
       fromRegion:MTLRegionMake2D(0, 0, w, h)
      mipmapLevel:0];

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(
        raw.mutableBytes, w, h, 8, bytesPerRow, cs,
        kCGBitmapByteOrderDefault | kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;

    CGImageRef cgImg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!cgImg) return nil;

    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:cgImg];
    CGImageRelease(cgImg);
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

// -------------------------------------------------------------------------
// MTKViewDelegate — called when we request a draw
// -------------------------------------------------------------------------

- (void)drawInMTKView:(MTKView *)view
{
    os_unfair_lock_lock(&_textureLock);
    id<MTLTexture> tex = _frameTexture;
    BOOL hasFrame = _newFrameAvailable;
    _newFrameAvailable = NO;
    os_unfair_lock_unlock(&_textureLock);

    if (!tex || !hasFrame || !_pipeline) return;

    MTLRenderPassDescriptor *rpd = self.currentRenderPassDescriptor;
    if (!rpd) { return; }

    id<MTLCommandBuffer> cb = [_commandQueue commandBuffer];
    id<MTLRenderCommandEncoder> encoder = [cb renderCommandEncoderWithDescriptor:rpd];

    CGRect vp = [self _letterboxedViewportForFrameSize:CGSizeMake(_frameWidth, _frameHeight)];
    [self _updateQuadForViewport:vp drawableSize:self.drawableSize];

    BOOL useCRT = (_renderingStyle == VICERenderingStyleCRT) && (_crtPipeline != nil);
    [encoder setRenderPipelineState:useCRT ? _crtPipeline : _pipeline];
    [encoder setVertexBuffer:_vertexBuffer offset:0 atIndex:0];
    [encoder setFragmentTexture:tex atIndex:0];

    // Sampler — nearest for Normal, linear for Smooth/CRT
    MTLSamplerDescriptor *sd = [[MTLSamplerDescriptor alloc] init];
    MTLSamplerMinMagFilter filter =
        (_renderingStyle == VICERenderingStyleNormal) ?
        MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear;
    sd.minFilter = filter;
    sd.magFilter = filter;
    id<MTLSamplerState> sampler = [_device newSamplerStateWithDescriptor:sd];
    [encoder setFragmentSamplerState:sampler atIndex:0];

    if (useCRT) {
        // Pass frame/drawable sizes to the CRT shader
        VICECRTParams crtParams = {
            .frameSize    = simd_make_float2((float)_frameWidth, (float)_frameHeight),
            .drawableSize = simd_make_float2((float)self.drawableSize.width,
                                             (float)self.drawableSize.height),
        };
        [encoder setFragmentBytes:&crtParams length:sizeof(crtParams) atIndex:0];
    }

    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
    [encoder endEncoding];

    [cb presentDrawable:self.currentDrawable];
    [cb commit];
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {}

// -------------------------------------------------------------------------
// Letterbox layout
// -------------------------------------------------------------------------

- (CGRect)_letterboxedViewportForFrameSize:(CGSize)frameSize
{
    CGSize viewSize = self.drawableSize;
    if (viewSize.width == 0 || viewSize.height == 0 ||
        frameSize.width == 0 || frameSize.height == 0) {
        return CGRectMake(0, 0, viewSize.width, viewSize.height);
    }

    // C64 native aspect: 384 × 272 → ~1.412  (PAL visible area)
    double frameAspect = frameSize.width / frameSize.height;
    double viewAspect  = viewSize.width  / viewSize.height;

    CGSize fitted;
    if (frameAspect > viewAspect) {
        // Pillarbox
        fitted.width  = viewSize.width;
        fitted.height = viewSize.width / frameAspect;
    } else {
        // Letterbox
        fitted.height = viewSize.height;
        fitted.width  = viewSize.height * frameAspect;
    }

    return CGRectMake((viewSize.width  - fitted.width)  / 2.0,
                      (viewSize.height - fitted.height) / 2.0,
                      fitted.width, fitted.height);
}

- (CGRect)viewportRect
{
    return [self _letterboxedViewportForFrameSize:CGSizeMake(_frameWidth, _frameHeight)];
}

// -------------------------------------------------------------------------
// File drag-and-drop — load disk/tape/cartridge onto the running emulator
// -------------------------------------------------------------------------

- (NSURL *)_dragURLFrom:(id<NSDraggingInfo>)sender
{
    NSArray<NSURL *> *urls =
        [sender.draggingPasteboard readObjectsForClasses:@[NSURL.class]
                                                 options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    return urls.firstObject;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender
{
    NSURL *url = [self _dragURLFrom:sender];
    NSString *ext = url.pathExtension.lowercaseString;
    NSMutableSet *supported = [[VICEDisk supportedPathExtensions] mutableCopy];
    [supported addObjectsFromArray:@[@"tap", @"t64", @"crt", @"prg", @"p00"]];
    return [supported containsObject:ext] ? NSDragOperationCopy : NSDragOperationNone;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender
{
    return [self draggingEntered:sender];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender { return YES; }

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender
{
    NSURL *url = [self _dragURLFrom:sender];
    if (!url) return NO;

    VICESession *session = (VICESession *)self.window.windowController.document;
    if (!session || !session.emulator) return NO;

    // Use autostart_autodetect for all file types: it handles disks, tapes,
    // and CRTs uniformly, triggers the appropriate machine state, and resets.
    NSError *err = nil;
    BOOL ok = [session.emulator autostartURL:url error:&err];
    if (ok && [[NSUserDefaults standardUserDefaults] boolForKey:@"VICEPrefsWarpOnStartup"]) {
        [session.emulator enableWarpUntilInput];
    }
    return ok;
}

@end
