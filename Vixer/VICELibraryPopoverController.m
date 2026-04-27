/**
 * VICELibraryPopoverController.m
 *
 * A bottom sheet that slides up from inside the emulator window.
 * Games are shown in a grid of 5 tiles per row — each tile is a card
 * with rounded corners and a drop-shadow.  Hovering fades in the game
 * name via a gradient overlay.
 */

#import "VICELibraryPopoverController.h"
#import "VICEGamebox.h"
#import "VICEWindowController.h"
#import <QuartzCore/QuartzCore.h>

// ── Layout ────────────────────────────────────────────────────────────────────
static const CGFloat kDrawerHeight    = 310.0;
static const CGFloat kCellsPerRow     =   5.0;
static const CGFloat kCellSpacing     =  12.0;
static const CGFloat kSectionInset    =  14.0;
static const CGFloat kCellCornerR     =  10.0;

static NSString * const kGamesFolder = @"C64 Games";
static NSString * const kCellID      = @"VICELibraryCell";

#define kCardPlaceBG  [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0]


// =============================================================================
#pragma mark - VICELibraryCellView
// =============================================================================

@interface VICELibraryCellView : NSView
- (void)configureWithGamebox:(VICEGamebox *)box clickHandler:(void (^)(void))handler;
@end

@implementation VICELibraryCellView {
    NSTrackingArea *_trackingArea;
    NSView         *_cardView;      // rounded + masked, contains image + overlay
    NSView         *_nameOverlay;
    BOOL            _hovered;
    void            (^_clickHandler)(void);
}

// ── Init ──────────────────────────────────────────────────────────────────────

- (instancetype)initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (!self) return nil;

    // Outer view: provides the drop shadow.
    // Must NOT have masksToBounds — that would clip the shadow.
    self.wantsLayer = YES;
    self.layer.shadowColor   = NSColor.blackColor.CGColor;
    self.layer.shadowOpacity = 0.55;
    self.layer.shadowRadius  = 8.0;
    self.layer.shadowOffset  = CGSizeMake(0, -4);

    // Card view: clips everything (cover art, gradient) to the rounded rect.
    _cardView = [[NSView alloc] initWithFrame:NSInsetRect(frame, 0, 0)];
    _cardView.autoresizingMask    = NSViewWidthSizable | NSViewHeightSizable;
    _cardView.wantsLayer          = YES;
    _cardView.layer.cornerRadius  = kCellCornerR;
    _cardView.layer.masksToBounds = YES;
    _cardView.layer.backgroundColor = kCardPlaceBG.CGColor;
    [self addSubview:_cardView];

    return self;
}

// ── Sync shadow path with bounds for accurate rounded shadow ──────────────────

- (void)setFrameSize:(NSSize)sz
{
    [super setFrameSize:sz];
    [self _updateShadowPath];
}

- (void)_updateShadowPath
{
    CGRect r = CGRectInset(NSRectToCGRect(self.bounds), 2, 2);
    CGPathRef path = CGPathCreateWithRoundedRect(r, kCellCornerR, kCellCornerR, NULL);
    self.layer.shadowPath = path;
    CGPathRelease(path);
}

// ── Configure ─────────────────────────────────────────────────────────────────

- (void)configureWithGamebox:(VICEGamebox *)box clickHandler:(void (^)(void))handler
{
    _clickHandler = handler;
    _hovered      = NO;
    _nameOverlay  = nil;

    for (NSView *v in _cardView.subviews.copy) [v removeFromSuperview];

    // ── Cover art ────────────────────────────────────────────────────────────
    NSImage *art = nil;
    if (box.coverArtURL) art = [[NSImage alloc] initWithContentsOfURL:box.coverArtURL];
    if (!art) {
        // Generic game controller icon as placeholder
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration
            configurationWithPointSize:36 weight:NSFontWeightThin];
        art = [[NSImage imageWithSystemSymbolName:@"gamecontroller.fill"
                           accessibilityDescription:nil]
               imageWithSymbolConfiguration:cfg];
    }

    if (box.coverArtURL && art) {
        // Use a plain CALayer with aspect-fill so the art covers the whole tile
        // without distortion or letterboxing.  _cardView already clips to its
        // rounded rect, so no extra masking needed here.
        CGImageRef cg = [art CGImageForProposedRect:NULL context:nil hints:nil];
        NSView *artView = [[NSView alloc] initWithFrame:_cardView.bounds];
        artView.autoresizingMask    = NSViewWidthSizable | NSViewHeightSizable;
        artView.wantsLayer          = YES;
        artView.layer.contentsGravity = kCAGravityResizeAspectFill;
        artView.layer.masksToBounds   = YES;
        artView.layer.contents        = (__bridge id)cg;
        [_cardView addSubview:artView];
    } else {
        // No cover art — show a centred placeholder symbol
        NSImageView *iv = [[NSImageView alloc] initWithFrame:_cardView.bounds];
        iv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        iv.imageScaling     = NSImageScaleProportionallyUpOrDown;
        iv.image            = art;
        iv.contentTintColor = [NSColor colorWithSRGBRed:0.620 green:0.535 blue:0.410 alpha:1.0];
        [_cardView addSubview:iv];
    }

    // ── Name overlay (gradient + label) ──────────────────────────────────────
    const CGFloat overlayH = 36.0;
    _nameOverlay = [[NSView alloc]
                    initWithFrame:NSMakeRect(0, 0, _cardView.bounds.size.width, overlayH)];
    _nameOverlay.autoresizingMask = NSViewWidthSizable;
    _nameOverlay.wantsLayer       = YES;
    _nameOverlay.alphaValue       = 0.0;  // hidden by default

    // CAGradientLayer: bottom=black, top=clear
    CAGradientLayer *grad = [CAGradientLayer layer];
    grad.frame  = NSRectToCGRect(_nameOverlay.bounds);
    grad.colors = @[
        (__bridge id)[NSColor colorWithWhite:0 alpha:0.80].CGColor,
        (__bridge id)[NSColor clearColor].CGColor,
    ];
    grad.locations  = @[@0.0, @1.0];
    grad.startPoint = CGPointMake(0, 0);
    grad.endPoint   = CGPointMake(0, 1);
    [_nameOverlay.layer addSublayer:grad];

    NSString *name = box.gameName
        ?: [box.bundleURL.lastPathComponent stringByDeletingPathExtension];
    // Belt-and-suspenders: strip .vixer if it somehow survived to this point
    if ([name.pathExtension.lowercaseString isEqualToString:@"vixer"])
        name = name.stringByDeletingPathExtension;
    NSTextField *lbl = [NSTextField labelWithString:name];
    lbl.frame         = NSMakeRect(6, 6, _nameOverlay.bounds.size.width - 12, 15);
    lbl.autoresizingMask = NSViewWidthSizable;
    lbl.font          = [NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold];
    lbl.textColor     = [NSColor whiteColor];
    lbl.lineBreakMode = NSLineBreakByTruncatingTail;
    [_nameOverlay addSubview:lbl];

    [_cardView addSubview:_nameOverlay];

    [self updateTrackingAreas];
    [self _updateShadowPath];
}

// ── Events ────────────────────────────────────────────────────────────────────

- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    if (_trackingArea) [self removeTrackingArea:_trackingArea];
    _trackingArea = [[NSTrackingArea alloc]
                     initWithRect:self.bounds
                          options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp)
                            owner:self userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

- (void)mouseEntered:(NSEvent *)e
{
    _hovered = YES;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.14;
        self->_nameOverlay.animator.alphaValue = 1.0;
        // Lift the card slightly on hover
        self.animator.layer.shadowOpacity = 0.75;
    }];
}

- (void)mouseExited:(NSEvent *)e
{
    _hovered = NO;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.14;
        self->_nameOverlay.animator.alphaValue = 0.0;
        self.animator.layer.shadowOpacity = 0.55;
    }];
}

- (void)mouseUp:(NSEvent *)e
{
    if (_hovered && _clickHandler) _clickHandler();
}

@end


// =============================================================================
#pragma mark - VICELibraryCellItem  (NSCollectionViewItem wrapper)
// =============================================================================

@interface VICELibraryCellItem : NSCollectionViewItem
@end

@implementation VICELibraryCellItem

- (void)loadView
{
    self.view = [[VICELibraryCellView alloc]
                 initWithFrame:NSMakeRect(0, 0, 120, 120)];
}

- (void)setSelected:(BOOL)s    { /* suppress default highlight */ }
- (void)setHighlighted:(BOOL)h { /* suppress default highlight */ }

@end


// =============================================================================
#pragma mark - VICELibraryPopoverController
// =============================================================================

@interface VICELibraryPopoverController ()
    <NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout>
@end

@implementation VICELibraryPopoverController {
    NSView                 *_drawerView;
    NSCollectionView       *_collectionView;
    NSArray<VICEGamebox *> *_gameboxes;
    BOOL                    _isOpen;
    NSWindow               *_parentWindow;  // window the drawer is attached to
}

// ── Data ─────────────────────────────────────────────────────────────────────

- (NSURL *)_gamesFolderURL
{
    NSURL *home   = [NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES];
    NSURL *folder = [home URLByAppendingPathComponent:kGamesFolder isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:folder
                             withIntermediateDirectories:YES attributes:nil error:nil];
    static dispatch_once_t iconOnce;
    dispatch_once(&iconOnce, ^{
        NSImage *icon = [NSImage imageNamed:@"C64FolderIcon"];
        if (icon) [[NSWorkspace sharedWorkspace] setIcon:icon forFile:folder.path options:0];
    });
    return folder;
}

- (NSArray<VICEGamebox *> *)_sortedGameboxes
{
    NSArray<NSURL *> *contents =
        [[NSFileManager defaultManager]
             contentsOfDirectoryAtURL:[self _gamesFolderURL]
             includingPropertiesForKeys:@[NSURLNameKey]
                               options:NSDirectoryEnumerationSkipsHiddenFiles
                                 error:nil];
    NSMutableArray<VICEGamebox *> *boxes = [NSMutableArray array];
    for (NSURL *u in contents) {
        if ([u.pathExtension.lowercaseString isEqualToString:@"vixer"]) {
            VICEGamebox *b = [VICEGamebox gameboxWithURL:u];
            if (b) [boxes addObject:b];
        }
    }
    [boxes sortUsingComparator:^NSComparisonResult(VICEGamebox *a, VICEGamebox *b) {
        NSString *rawA = a.gameName ?: [a.bundleURL.lastPathComponent stringByDeletingPathExtension];
        NSString *rawB = b.gameName ?: [b.bundleURL.lastPathComponent stringByDeletingPathExtension];
        NSString *na = [rawA.pathExtension.lowercaseString isEqualToString:@"vixer"] ? rawA.stringByDeletingPathExtension : rawA;
        NSString *nb = [rawB.pathExtension.lowercaseString isEqualToString:@"vixer"] ? rawB.stringByDeletingPathExtension : rawB;
        return [na localizedCaseInsensitiveCompare:nb];
    }];
    return boxes;
}

// ── NSCollectionViewDataSource ────────────────────────────────────────────────

- (NSInteger)collectionView:(NSCollectionView *)cv
     numberOfItemsInSection:(NSInteger)section
{
    return (NSInteger)_gameboxes.count;
}

- (NSCollectionViewItem *)collectionView:(NSCollectionView *)cv
      itemForRepresentedObjectAtIndexPath:(NSIndexPath *)indexPath
{
    VICELibraryCellItem *item =
        [cv makeItemWithIdentifier:kCellID forIndexPath:indexPath];
    VICEGamebox *box = _gameboxes[indexPath.item];
    NSURL *url = box.bundleURL;
    __weak VICELibraryPopoverController *ws = self;
    [(VICELibraryCellView *)item.view configureWithGamebox:box clickHandler:^{
        VICELibraryPopoverController *strong = ws;
        if (!strong) return;
        [strong close];
        // Reuse the existing emulation window rather than opening a new one.
        NSWindow *parent = strong->_parentWindow;
        VICEWindowController *wc = (VICEWindowController *)parent.windowController;
        if (wc) {
            [wc loadGameboxURL:url];
        } else {
            // Fallback: no active emulation window, open normally.
            [[NSDocumentController sharedDocumentController]
                 openDocumentWithContentsOfURL:url
                                       display:YES
                             completionHandler:^(NSDocument *d, BOOL wasOpen, NSError *err) {
                if (err) [NSApp presentError:err];
            }];
        }
    }];
    return item;
}

// ── NSCollectionViewDelegateFlowLayout — 5 tiles per row ─────────────────────

- (NSSize)collectionView:(NSCollectionView *)cv
                  layout:(NSCollectionViewLayout *)layout
  sizeForItemAtIndexPath:(NSIndexPath *)indexPath
{
    CGFloat available = cv.bounds.size.width
                        - 2.0 * kSectionInset
                        - (kCellsPerRow - 1.0) * kCellSpacing;
    CGFloat side = floor(available / kCellsPerRow);
    return NSMakeSize(side, side);
}

// ── Build drawer ──────────────────────────────────────────────────────────────

- (NSView *)_buildDrawerView
{
    NSView *drawer = [[NSView alloc] initWithFrame:NSZeroRect];
    drawer.translatesAutoresizingMaskIntoConstraints = NO;
    drawer.wantsLayer = YES;
    drawer.layer.backgroundColor = [NSColor colorWithSRGBRed:0.155 green:0.120 blue:0.090 alpha:1.0].CGColor;

    // Top separator
    NSBox *topSep = [[NSBox alloc] init];
    topSep.boxType = NSBoxSeparator;
    topSep.translatesAutoresizingMaskIntoConstraints = NO;
    [drawer addSubview:topSep];

    // "LIBRARY" monospaced header
    NSTextField *hdr = [NSTextField labelWithString:@"LIBRARY"];
    hdr.font      = [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightSemibold];
    hdr.textColor = [NSColor colorWithSRGBRed:0.480 green:0.395 blue:0.300 alpha:1.0];
    hdr.translatesAutoresizingMaskIntoConstraints = NO;
    [drawer addSubview:hdr];

    // Header separator
    NSBox *hdrSep = [[NSBox alloc] init];
    hdrSep.boxType = NSBoxSeparator;
    hdrSep.translatesAutoresizingMaskIntoConstraints = NO;
    [drawer addSubview:hdrSep];

    [NSLayoutConstraint activateConstraints:@[
        [topSep.topAnchor      constraintEqualToAnchor:drawer.topAnchor],
        [topSep.leadingAnchor  constraintEqualToAnchor:drawer.leadingAnchor],
        [topSep.trailingAnchor constraintEqualToAnchor:drawer.trailingAnchor],
        [topSep.heightAnchor   constraintEqualToConstant:0.5],

        [hdr.topAnchor     constraintEqualToAnchor:topSep.bottomAnchor constant:8],
        [hdr.leadingAnchor constraintEqualToAnchor:drawer.leadingAnchor constant:14],
        [hdr.heightAnchor  constraintEqualToConstant:14],

        [hdrSep.topAnchor      constraintEqualToAnchor:hdr.bottomAnchor constant:8],
        [hdrSep.leadingAnchor  constraintEqualToAnchor:drawer.leadingAnchor],
        [hdrSep.trailingAnchor constraintEqualToAnchor:drawer.trailingAnchor],
        [hdrSep.heightAnchor   constraintEqualToConstant:0.5],
    ]];

    _gameboxes = [self _sortedGameboxes];

    if (_gameboxes.count == 0) {
        NSTextField *empty = [NSTextField
            wrappingLabelWithString:@"No games found. Drop a disk image to import one."];
        empty.textColor = [NSColor secondaryLabelColor];
        empty.font      = [NSFont systemFontOfSize:12.0];
        empty.alignment = NSTextAlignmentCenter;
        empty.translatesAutoresizingMaskIntoConstraints = NO;
        [drawer addSubview:empty];
        [NSLayoutConstraint activateConstraints:@[
            [empty.topAnchor     constraintEqualToAnchor:hdrSep.bottomAnchor constant:20],
            [empty.centerXAnchor constraintEqualToAnchor:drawer.centerXAnchor],
            [empty.widthAnchor   constraintEqualToConstant:320],
        ]];
        return drawer;
    }

    // ── Collection view ───────────────────────────────────────────────────────

    NSCollectionViewFlowLayout *flowLayout = [[NSCollectionViewFlowLayout alloc] init];
    // itemSize is set via the delegate to achieve exactly 5-per-row;
    // provide a reasonable default in case delegate fires late.
    flowLayout.itemSize                = NSMakeSize(120, 120);
    flowLayout.minimumInteritemSpacing = kCellSpacing;
    flowLayout.minimumLineSpacing      = kCellSpacing;
    flowLayout.sectionInset            = NSEdgeInsetsMake(kSectionInset, kSectionInset,
                                                          kSectionInset, kSectionInset);
    flowLayout.scrollDirection         = NSCollectionViewScrollDirectionVertical;

    _collectionView = [[NSCollectionView alloc] init];
    _collectionView.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionView.collectionViewLayout = flowLayout;
    _collectionView.dataSource           = self;
    _collectionView.delegate             = self;
    _collectionView.selectable           = NO;
    _collectionView.backgroundColors     = @[ [NSColor clearColor] ];
    [_collectionView registerClass:[VICELibraryCellItem class]
             forItemWithIdentifier:kCellID];

    NSScrollView *scroll = [[NSScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller   = YES;
    scroll.hasHorizontalScroller = NO;
    scroll.autohidesScrollers    = YES;
    scroll.borderType            = NSNoBorder;
    scroll.drawsBackground       = NO;
    scroll.documentView          = _collectionView;

    // Pin collection view width to clip view width so flow layout wraps at 5
    NSClipView *clip = scroll.contentView;
    [_collectionView.leadingAnchor  constraintEqualToAnchor:clip.leadingAnchor].active  = YES;
    [_collectionView.trailingAnchor constraintEqualToAnchor:clip.trailingAnchor].active = YES;
    [_collectionView.topAnchor      constraintEqualToAnchor:clip.topAnchor].active      = YES;

    [drawer addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor      constraintEqualToAnchor:hdrSep.bottomAnchor],
        [scroll.leadingAnchor  constraintEqualToAnchor:drawer.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:drawer.trailingAnchor],
        [scroll.bottomAnchor   constraintEqualToAnchor:drawer.bottomAnchor],
    ]];

    return drawer;
}

// ── Open / close ──────────────────────────────────────────────────────────────

- (void)_openForWindow:(NSWindow *)win
{
    _parentWindow = win;
    NSView *content = win.contentView;
    _drawerView = [self _buildDrawerView];
    [content addSubview:_drawerView];

    [NSLayoutConstraint activateConstraints:@[
        [_drawerView.leadingAnchor  constraintEqualToAnchor:content.leadingAnchor],
        [_drawerView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [_drawerView.bottomAnchor   constraintEqualToAnchor:content.bottomAnchor],
        [_drawerView.heightAnchor   constraintEqualToConstant:kDrawerHeight],
    ]];

    _drawerView.layer.transform = CATransform3DMakeTranslation(0, -kDrawerHeight, 0);
    [content layoutSubtreeIfNeeded];
    _isOpen = YES;

    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration       = 0.25;
        ctx.timingFunction = [CAMediaTimingFunction
                              functionWithName:kCAMediaTimingFunctionEaseOut];
        self->_drawerView.layer.transform = CATransform3DIdentity;
        self->_drawerView.animator.alphaValue = 1.0;
    }];
}

- (void)_closeAnimated
{
    _isOpen = NO;
    _collectionView = nil;
    NSView * __strong dv = _drawerView;
    _drawerView = nil;

    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration       = 0.20;
        ctx.timingFunction = [CAMediaTimingFunction
                              functionWithName:kCAMediaTimingFunctionEaseIn];
        dv.layer.transform = CATransform3DMakeTranslation(0, -kDrawerHeight, 0);
        dv.animator.alphaValue = 0.0;
    } completionHandler:^{
        [dv removeFromSuperview];
    }];
}

// ── Public ────────────────────────────────────────────────────────────────────

- (void)toggleForWindow:(NSWindow *)parentWindow
{
    if (_isOpen) {
        [self _closeAnimated];
    } else {
        [self _openForWindow:parentWindow];
    }
}

- (void)close
{
    if (_isOpen) [self _closeAnimated];
}

@end
