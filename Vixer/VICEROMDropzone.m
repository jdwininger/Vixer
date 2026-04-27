/**
 * VICEROMDropzone.m
 *
 * CALayer-based rendering for the C64 ROM drop-target widget.
 *
 * Layer hierarchy:
 *
 *   self.layer  (root, clips to rounded rect)
 *     ├── backgroundLayer   — filled rounded rect (dark well)
 *     ├── borderLayer       — dashed / solid rounded-rect border
 *     ├── chipIconLayer     — SF Symbol "memorychip" rendered into a CALayer
 *     ├── labelLayer        — CATextLayer  "KERNAL", "BASIC", or "CHARGEN"
 *     ├── statusLayer       — CATextLayer  "Not installed" / "Installed"
 *     ├── badgeLayer        — green tick circle (visible when installed)
 *     └── highlightLayer    — semi-transparent glow overlay (on drag-over)
 */

#import "VICEROMDropzone.h"

// -------------------------------------------------------------------------
// Colours
// -------------------------------------------------------------------------

static NSColor * _backgroundColor(void) {
    return [NSColor colorWithSRGBRed:0.700 green:0.620 blue:0.500 alpha:1.0];
}
static NSColor * _borderColorMissing(void) {
    return [NSColor colorWithSRGBRed:0.430 green:0.350 blue:0.265 alpha:0.8];
}
static NSColor * _borderColorInstalled(void) {
    return [NSColor colorWithSRGBRed:0.20 green:0.65 blue:0.35 alpha:1.0];
}
static NSColor * _borderColorHighlight(void) {
    return [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0];
}
static NSColor * _labelColor(void) {
    return [NSColor colorWithSRGBRed:0.118 green:0.086 blue:0.055 alpha:1.0];
}
static NSColor * _subtitleColor(void) {
    return [NSColor colorWithSRGBRed:0.380 green:0.305 blue:0.225 alpha:1.0];
}
static NSColor * _badgeColor(void) {
    return [NSColor colorWithSRGBRed:0.20 green:0.65 blue:0.35 alpha:1.0];
}

// -------------------------------------------------------------------------
// Constants
// -------------------------------------------------------------------------

static const CGFloat kCornerRadius   = 8.0;
static const CGFloat kBorderWidth    = 1.5;
static const CGFloat kDashLength     = 6.0;
static const CGFloat kDashGap        = 4.0;
static const CGFloat kBadgeSize      = 20.0;

// -------------------------------------------------------------------------

@interface VICEROMDropzone ()
- (void)_buildLayers;
- (void)_syncBorderPath;
- (void)_syncDisplay;
- (void)_updateChipIcon;
- (NSColor *)_currentBorderColor;
@end

@implementation VICEROMDropzone {
    CALayer         *_backgroundLayer;
    CAShapeLayer    *_borderLayer;
    CALayer         *_chipIconLayer;
    CATextLayer     *_labelLayer;
    CATextLayer     *_statusLayer;
    CALayer         *_badgeLayer;
    CATextLayer     *_badgeCheckLayer;
    CALayer         *_highlightLayer;
}

// -------------------------------------------------------------------------
// NSButton / NSView bootstrap
// -------------------------------------------------------------------------

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        [self _setup];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        [self _setup];
    }
    return self;
}

- (void)_setup
{
    // Suppress the standard NSButton appearance entirely
    self.bezelStyle       = NSBezelStyleShadowlessSquare;
    self.bordered         = NO;
    self.buttonType       = NSButtonTypeMomentaryChange;
    self.title            = @"";
    self.imageScaling     = NSImageScaleNone;

    self.wantsLayer = YES;
    self.layer.masksToBounds = NO;

    [self _buildLayers];

    _romType   = VICEROMTypeUnknown;
    _installed = NO;
    // highlighted is inherited from NSControl; starts as NO by default
}

// -------------------------------------------------------------------------
// Layer construction
// -------------------------------------------------------------------------

- (void)_buildLayers
{
    CGRect b = self.bounds;

    // ---- Background ----
    _backgroundLayer = [CALayer layer];
    _backgroundLayer.frame = b;
    _backgroundLayer.cornerRadius = kCornerRadius;
    _backgroundLayer.backgroundColor = _backgroundColor().CGColor;
    _backgroundLayer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
    [self.layer addSublayer:_backgroundLayer];

    // ---- Dashed / solid border ----
    _borderLayer = [CAShapeLayer layer];
    _borderLayer.frame = b;
    _borderLayer.fillColor = nil;
    _borderLayer.strokeColor = _borderColorMissing().CGColor;
    _borderLayer.lineWidth = kBorderWidth;
    _borderLayer.lineDashPattern = @[@(kDashLength), @(kDashGap)];
    _borderLayer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
    _borderLayer.path = [NSBezierPath bezierPathWithRoundedRect:b
                                                   xRadius:kCornerRadius
                                                   yRadius:kCornerRadius].CGPath;
    [self.layer addSublayer:_borderLayer];

    // ---- Chip icon (SF Symbol rendered into a CALayer) ----
    _chipIconLayer = [CALayer layer];
    CGFloat iconSize = 40.0;
    _chipIconLayer.frame = CGRectMake((b.size.width - iconSize) / 2.0,
                                      b.size.height - iconSize - 16.0,
                                      iconSize, iconSize);
    _chipIconLayer.contentsGravity = kCAGravityResizeAspect;
    [self _updateChipIcon];
    [self.layer addSublayer:_chipIconLayer];

    // ---- ROM name label ----
    _labelLayer = [CATextLayer layer];
    _labelLayer.frame = CGRectMake(0, b.size.height / 2.0 - 24, b.size.width, 22);
    _labelLayer.alignmentMode = kCAAlignmentCenter;
    _labelLayer.contentsScale = [NSScreen mainScreen].backingScaleFactor;
    _labelLayer.font = (__bridge CFTypeRef)[NSFont boldSystemFontOfSize:14.0];
    _labelLayer.fontSize = 14.0;
    _labelLayer.foregroundColor = _labelColor().CGColor;
    _labelLayer.string = @"";
    _labelLayer.autoresizingMask = kCALayerWidthSizable;
    [self.layer addSublayer:_labelLayer];

    // ---- Status text ----
    _statusLayer = [CATextLayer layer];
    _statusLayer.frame = CGRectMake(0, b.size.height / 2.0 - 46, b.size.width, 18);
    _statusLayer.alignmentMode = kCAAlignmentCenter;
    _statusLayer.contentsScale = [NSScreen mainScreen].backingScaleFactor;
    _statusLayer.font = (__bridge CFTypeRef)[NSFont systemFontOfSize:11.0];
    _statusLayer.fontSize = 11.0;
    _statusLayer.foregroundColor = _subtitleColor().CGColor;
    _statusLayer.string = @"Not installed";
    _statusLayer.autoresizingMask = kCALayerWidthSizable;
    [self.layer addSublayer:_statusLayer];

    // ---- Installed badge (green circle with checkmark) ----
    _badgeLayer = [CALayer layer];
    _badgeLayer.frame = CGRectMake(b.size.width - kBadgeSize - 6, 6, kBadgeSize, kBadgeSize);
    _badgeLayer.cornerRadius = kBadgeSize / 2.0;
    _badgeLayer.backgroundColor = _badgeColor().CGColor;
    _badgeLayer.opacity = 0.0;
    [self.layer addSublayer:_badgeLayer];

    _badgeCheckLayer = [CATextLayer layer];
    _badgeCheckLayer.frame = _badgeLayer.bounds;
    _badgeCheckLayer.alignmentMode = kCAAlignmentCenter;
    _badgeCheckLayer.contentsScale = [NSScreen mainScreen].backingScaleFactor;
    _badgeCheckLayer.font = (__bridge CFTypeRef)[NSFont systemFontOfSize:12.0 weight:NSFontWeightBold];
    _badgeCheckLayer.fontSize = 12.0;
    _badgeCheckLayer.foregroundColor = [NSColor whiteColor].CGColor;
    _badgeCheckLayer.string = @"✓";
    _badgeCheckLayer.frame = CGRectMake(0, 2, kBadgeSize, kBadgeSize - 2);
    [_badgeLayer addSublayer:_badgeCheckLayer];

    // ---- Highlight overlay ----
    _highlightLayer = [CALayer layer];
    _highlightLayer.frame = b;
    _highlightLayer.cornerRadius = kCornerRadius;
    _highlightLayer.backgroundColor =
        [NSColor colorWithSRGBRed:0.30 green:0.60 blue:1.00 alpha:0.12].CGColor;
    _highlightLayer.opacity = 0.0;
    _highlightLayer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
    [self.layer addSublayer:_highlightLayer];

    [self _syncBorderPath];
}

// Helper — update the border CAShapeLayer path to match current bounds
- (void)_syncBorderPath
{
    CGRect inset = CGRectInset(self.bounds, kBorderWidth / 2.0, kBorderWidth / 2.0);
    CGPathRef path = CGPathCreateWithRoundedRect(inset, kCornerRadius, kCornerRadius, NULL);
    _borderLayer.path = path;
    CGPathRelease(path);
}

- (void)layout
{
    [super layout];
    CGRect b = self.bounds;
    [self _syncBorderPath];
    _backgroundLayer.frame = b;
    _highlightLayer.frame  = b;

    CGFloat iconSize = 40.0;
    _chipIconLayer.frame = CGRectMake((b.size.width - iconSize) / 2.0,
                                      b.size.height - iconSize - 16.0,
                                      iconSize, iconSize);

    _labelLayer.frame  = CGRectMake(0, b.size.height / 2.0 - 24, b.size.width, 22);
    _statusLayer.frame = CGRectMake(0, b.size.height / 2.0 - 46, b.size.width, 18);

    _badgeLayer.frame = CGRectMake(b.size.width - kBadgeSize - 6, 6, kBadgeSize, kBadgeSize);
}

// -------------------------------------------------------------------------
// State changes
// -------------------------------------------------------------------------

- (void)setRomType:(VICEROMType)romType
{
    _romType = romType;
    [self _syncDisplay];
}

- (void)setInstalled:(BOOL)installed
{
    _installed = installed;
    [self _syncDisplay];
}

- (void)setHighlighted:(BOOL)highlighted
{
    [super setHighlighted:highlighted];
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.15];
    _highlightLayer.opacity = highlighted ? 1.0 : 0.0;
    _borderLayer.strokeColor = [self _currentBorderColor].CGColor;
    _borderLayer.shadowOpacity = highlighted ? 0.6 : 0.0;
    [CATransaction commit];
}

- (void)_syncDisplay
{
    // Label
    _labelLayer.string = VICEROMTypeName(_romType);

    // Status text
    _statusLayer.string = _installed ? @"Installed" : @"Drop file here";
    _statusLayer.foregroundColor = _installed
        ? _borderColorInstalled().CGColor
        : _subtitleColor().CGColor;

    // Badge
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.20];
    _badgeLayer.opacity = _installed ? 1.0 : 0.0;
    [CATransaction commit];

    // Border style
    _borderLayer.strokeColor = [self _currentBorderColor].CGColor;
    _borderLayer.lineDashPattern = _installed
        ? nil                                       // solid when installed
        : @[@(kDashLength), @(kDashGap)];          // dashed when missing

    [self _updateChipIcon];
}

- (NSColor *)_currentBorderColor
{
    if (self.isHighlighted)  return _borderColorHighlight();
    if (_installed)    return _borderColorInstalled();
    return _borderColorMissing();
}

- (void)_updateChipIcon
{
    // Use an SF Symbol "memorychip" (available macOS 12+); fall back to a
    // plain square if unavailable.
    NSImage *img = [NSImage imageWithSystemSymbolName:@"memorychip"
                              accessibilityDescription:VICEROMTypeName(_romType)];
    if (!img) {
        img = [NSImage imageWithSystemSymbolName:@"square.fill"
                         accessibilityDescription:nil];
    }

    if (img) {
        NSImage *tinted = [img imageWithSymbolConfiguration:
                           [NSImageSymbolConfiguration configurationWithScale:NSImageSymbolScaleLarge]];
        _chipIconLayer.contents = tinted;
        _chipIconLayer.opacity  = _installed ? 1.0 : 0.45;
    }
}

// -------------------------------------------------------------------------
// Suppress NSButton default drawing — we render entirely via CALayer
// -------------------------------------------------------------------------

- (void)drawRect:(NSRect)dirtyRect
{
    // Intentionally empty — all drawing is done in CALayer sublayers.
}

@end
