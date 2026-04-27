/**
 * VICEDocumentsPopoverController.m
 *
 * A bottom sheet that slides up from inside the emulator window,
 * listing all files in the active gamebox's Documentation/ folder.
 *
 * Layout:
 *  +--------------------------------------------------+
 *  |  DOCUMENTS                         [reveal icon] |
 *  +--------------------------------------------------+  <- separator
 *  |  [icon]  game_manual.pdf                         |
 *  |  [icon]  readme.txt                              |
 *  |  [icon]  screenshot.jpg                          |
 *  |  ...                                             |
 *  +--------------------------------------------------+
 *
 * Drag any file onto the drawer to copy it into Documentation/.
 * Click a row to open it with the default application.
 */

#import "VICEDocumentsPopoverController.h"
#import "VICEGamebox.h"
#import <QuartzCore/QuartzCore.h>

// ── Layout ────────────────────────────────────────────────────────────────────
static const CGFloat kDocDrawerHeight   = 280.0;
static const CGFloat kDocRowHeight      =  38.0;
static const CGFloat kDocIconSize       =  22.0;
static const CGFloat kDocRowInset       =  14.0;

// ── Color scheme — matches VICELibraryPopoverController ──────────────────────
#define kDocBG          [NSColor colorWithSRGBRed:0.155 green:0.120 blue:0.090 alpha:1.0]
#define kDocHeaderColor [NSColor colorWithSRGBRed:0.480 green:0.395 blue:0.300 alpha:1.0]
#define kDocTextColor   [NSColor colorWithSRGBRed:0.780 green:0.700 blue:0.578 alpha:1.0]
#define kDocSubColor    [NSColor colorWithSRGBRed:0.480 green:0.395 blue:0.300 alpha:1.0]
#define kDocRowHoverBG  [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0]
#define kDocDropBorder  [NSColor colorWithSRGBRed:0.780 green:0.700 blue:0.578 alpha:1.0]
#define kDocDropOverlay [NSColor colorWithSRGBRed:0.118 green:0.086 blue:0.055 alpha:0.80]
#define kDocSepColor    [NSColor colorWithSRGBRed:0.300 green:0.235 blue:0.170 alpha:1.0]

// =============================================================================
#pragma mark - VICEDocItemView  (one row in the list)
// =============================================================================

@interface VICEDocItemView : NSView
- (void)configureWithURL:(NSURL *)url
            clickHandler:(void (^)(void))handler;
@end

@implementation VICEDocItemView {
    NSTrackingArea *_trackingArea;
    BOOL            _hovered;
    void           (^_clickHandler)(void);
}

- (instancetype)initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.wantsLayer = YES;
    return self;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    if (_trackingArea) [self removeTrackingArea:_trackingArea];
    _trackingArea = [[NSTrackingArea alloc]
                     initWithRect:self.bounds
                          options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow)
                            owner:self userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

- (void)mouseEntered:(NSEvent *)e { _hovered = YES;  [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)e  { _hovered = NO;   [self setNeedsDisplay:YES]; }
- (void)mouseUp:(NSEvent *)e
{
    BOOL inside = NSPointInRect([self convertPoint:[e locationInWindow] fromView:nil],
                                self.bounds);
    if (inside && _clickHandler) _clickHandler();
}

- (void)drawRect:(NSRect)dirtyRect
{
    if (_hovered) {
        [kDocRowHoverBG setFill];
        NSRectFill(self.bounds);
    }
}

- (void)configureWithURL:(NSURL *)url clickHandler:(void (^)(void))handler
{
    _clickHandler = [handler copy];
    _hovered = NO;

    for (NSView *v in self.subviews.copy) [v removeFromSuperview];

    // Workspace icon
    NSImage *icon = [[NSWorkspace sharedWorkspace] iconForFile:url.path];
    icon.size = NSMakeSize(kDocIconSize, kDocIconSize);
    NSImageView *iv = [[NSImageView alloc] initWithFrame:
                       NSMakeRect(kDocRowInset,
                                  (kDocRowHeight - kDocIconSize) * 0.5,
                                  kDocIconSize, kDocIconSize)];
    iv.image = icon;
    iv.imageScaling = NSImageScaleProportionallyUpOrDown;
    [self addSubview:iv];

    // File name
    NSString *name = url.lastPathComponent;
    NSTextField *nameLbl = [NSTextField labelWithString:name];
    nameLbl.font          = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
    nameLbl.textColor     = kDocTextColor;
    nameLbl.lineBreakMode = NSLineBreakByTruncatingMiddle;
    CGFloat labelX = kDocRowInset + kDocIconSize + 10.0;
    CGFloat labelW = self.bounds.size.width - labelX - kDocRowInset;
    nameLbl.frame = NSMakeRect(labelX,
                               (kDocRowHeight - 15.0) * 0.5,
                               labelW, 15.0);
    [self addSubview:nameLbl];

    // Bottom separator line
    NSView *sep = [[NSView alloc] initWithFrame:
                   NSMakeRect(kDocRowInset, 0,
                              self.bounds.size.width - kDocRowInset, 0.5)];
    sep.wantsLayer = YES;
    sep.layer.backgroundColor = kDocSepColor.CGColor;
    sep.autoresizingMask = NSViewWidthSizable;
    [self addSubview:sep];

    [self updateTrackingAreas];
}

@end


// =============================================================================
#pragma mark - VICEDocDropOverlayView  (shown while dragging over the drawer)
// =============================================================================

@interface VICEDocDropOverlayView : NSView
@property (nonatomic) BOOL active;
@end

@implementation VICEDocDropOverlayView

- (void)setActive:(BOOL)active { _active = active; [self setNeedsDisplay:YES]; }

- (void)drawRect:(NSRect)dirtyRect
{
    if (!_active) return;

    // Dim background
    [kDocDropOverlay setFill];
    NSRectFill(self.bounds);

    // Dashed border
    [kDocDropBorder setStroke];
    NSBezierPath *border = [NSBezierPath
                            bezierPathWithRoundedRect:NSInsetRect(self.bounds, 10, 10)
                            xRadius:10 yRadius:10];
    border.lineWidth = 2.0;
    CGFloat dash[] = {8.0, 5.0};
    [border setLineDash:dash count:2 phase:0];
    [border stroke];

    // "Drop to add" label
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = NSTextAlignmentCenter;
    NSDictionary *attrs = @{
        NSFontAttributeName:            [NSFont systemFontOfSize:14.0 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: kDocDropBorder,
        NSParagraphStyleAttributeName:  ps,
    };
    NSString *msg = @"Drop files to add to documentation";
    NSRect r = NSMakeRect(20,
                          (self.bounds.size.height - 20.0) * 0.5,
                          self.bounds.size.width - 40.0, 20.0);
    [msg drawInRect:r withAttributes:attrs];
}

@end


// =============================================================================
#pragma mark - VICEDocumentsPopoverController
// =============================================================================

@interface VICEDocumentsPopoverController ()
@end

@implementation VICEDocumentsPopoverController {
    NSView                  *_drawerView;
    NSView                  *_listContainer;  // scrolled content view
    NSScrollView            *_scrollView;
    VICEDocDropOverlayView  *_dropOverlay;
    NSArray<NSURL *>        *_documents;
    VICEGamebox             *_gamebox;
    BOOL                     _isOpen;
    NSWindow                *_parentWindow;
}

// ── Documentation folder URL ──────────────────────────────────────────────────

- (nullable NSURL *)_documentationFolderURL
{
    if (!_gamebox) return nil;
    NSURL *dir = [_gamebox.bundleURL
                  URLByAppendingPathComponent:@"Documentation"
                  isDirectory:YES];
    [[NSFileManager defaultManager]
     createDirectoryAtURL:dir
     withIntermediateDirectories:YES
     attributes:nil
     error:nil];
    return dir;
}

// ── File enumeration ──────────────────────────────────────────────────────────

- (NSArray<NSURL *> *)_sortedDocuments
{
    NSURL *dir = [self _documentationFolderURL];
    if (!dir) return @[];

    NSArray<NSURL *> *contents =
        [[NSFileManager defaultManager]
         contentsOfDirectoryAtURL:dir
         includingPropertiesForKeys:@[NSURLNameKey, NSURLIsDirectoryKey]
         options:NSDirectoryEnumerationSkipsHiddenFiles
         error:nil];

    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    for (NSURL *u in contents) {
        NSNumber *isDir = nil;
        [u getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
        if (!isDir.boolValue) [files addObject:u];
    }
    [files sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        return [a.lastPathComponent localizedCaseInsensitiveCompare:b.lastPathComponent];
    }];
    return [files copy];
}

// ── Build the list of rows ────────────────────────────────────────────────────

- (void)_rebuildDocumentList
{
    if (!_listContainer) return;

    for (NSView *v in _listContainer.subviews.copy) [v removeFromSuperview];

    if (!_gamebox) {
        [self _addEmptyStateLabel:@"Open a game to see its documents."
                       toContainer:_listContainer];
        [self _updateContainerHeight:60.0];
        return;
    }

    _documents = [self _sortedDocuments];

    if (_documents.count == 0) {
        [self _addEmptyStateLabel:@"No documents yet. Drop files here to add them."
                       toContainer:_listContainer];
        [self _updateContainerHeight:60.0];
        return;
    }

    CGFloat totalH = _documents.count * kDocRowHeight;
    [self _updateContainerHeight:totalH];

    CGFloat y = totalH;
    for (NSURL *url in _documents) {
        y -= kDocRowHeight;
        NSRect rowFrame = NSMakeRect(0, y,
                                     _listContainer.bounds.size.width,
                                     kDocRowHeight);
        VICEDocItemView *row = [[VICEDocItemView alloc] initWithFrame:rowFrame];
        row.autoresizingMask = NSViewWidthSizable;
        NSURL *capturedURL = url;
        [row configureWithURL:url clickHandler:^{
            [[NSWorkspace sharedWorkspace] openURL:capturedURL];
        }];
        [_listContainer addSubview:row];
    }
}

- (void)_addEmptyStateLabel:(NSString *)text toContainer:(NSView *)container
{
    NSTextField *lbl = [NSTextField wrappingLabelWithString:text];
    lbl.textColor = kDocSubColor;
    lbl.font      = [NSFont systemFontOfSize:12.0];
    lbl.alignment = NSTextAlignmentCenter;
    lbl.frame     = NSMakeRect(20, 18, container.bounds.size.width - 40, 40);
    lbl.autoresizingMask = NSViewWidthSizable;
    [container addSubview:lbl];
}

- (void)_updateContainerHeight:(CGFloat)h
{
    NSRect f = _listContainer.frame;
    f.size.height = MAX(h, _scrollView.bounds.size.height);
    _listContainer.frame = f;
}

// ── Build the drawer view ─────────────────────────────────────────────────────

- (NSView *)_buildDrawerView
{
    NSWindow *win = _parentWindow;
    CGFloat drawerW = win.contentView.bounds.size.width;

    NSView *drawer = [[NSView alloc] initWithFrame:NSZeroRect];
    drawer.translatesAutoresizingMaskIntoConstraints = NO;
    drawer.wantsLayer = YES;
    drawer.layer.backgroundColor = kDocBG.CGColor;

    // ── Top separator ─────────────────────────────────────────────────────────
    NSBox *topSep = [[NSBox alloc] init];
    topSep.boxType = NSBoxSeparator;
    topSep.translatesAutoresizingMaskIntoConstraints = NO;
    [drawer addSubview:topSep];

    // ── "DOCUMENTS" header label ──────────────────────────────────────────────
    NSTextField *hdr = [NSTextField labelWithString:@"DOCUMENTS"];
    hdr.font      = [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightSemibold];
    hdr.textColor = kDocHeaderColor;
    hdr.translatesAutoresizingMaskIntoConstraints = NO;
    [drawer addSubview:hdr];

    // ── "Reveal in Finder" button ─────────────────────────────────────────────
    NSImageSymbolConfiguration *btnCfg = [NSImageSymbolConfiguration
        configurationWithPointSize:12.0 weight:NSFontWeightRegular];
    NSButton *revealBtn = [NSButton buttonWithImage:
                           [[NSImage imageWithSystemSymbolName:@"folder"
                                       accessibilityDescription:@"Reveal in Finder"]
                            imageWithSymbolConfiguration:btnCfg]
                                            target:self
                                            action:@selector(_revealInFinder:)];
    revealBtn.bordered = NO;
    revealBtn.bezelStyle = NSBezelStyleInline;
    revealBtn.contentTintColor = kDocHeaderColor;
    revealBtn.toolTip = @"Show Documentation folder in Finder";
    revealBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [drawer addSubview:revealBtn];

    // ── Header separator ──────────────────────────────────────────────────────
    NSBox *hdrSep = [[NSBox alloc] init];
    hdrSep.boxType = NSBoxSeparator;
    hdrSep.translatesAutoresizingMaskIntoConstraints = NO;
    [drawer addSubview:hdrSep];

    [NSLayoutConstraint activateConstraints:@[
        [topSep.topAnchor       constraintEqualToAnchor:drawer.topAnchor],
        [topSep.leadingAnchor   constraintEqualToAnchor:drawer.leadingAnchor],
        [topSep.trailingAnchor  constraintEqualToAnchor:drawer.trailingAnchor],
        [topSep.heightAnchor    constraintEqualToConstant:0.5],

        [hdr.topAnchor          constraintEqualToAnchor:topSep.bottomAnchor constant:8],
        [hdr.leadingAnchor      constraintEqualToAnchor:drawer.leadingAnchor constant:14],
        [hdr.heightAnchor       constraintEqualToConstant:14],

        [revealBtn.centerYAnchor constraintEqualToAnchor:hdr.centerYAnchor],
        [revealBtn.trailingAnchor constraintEqualToAnchor:drawer.trailingAnchor constant:-12],

        [hdrSep.topAnchor       constraintEqualToAnchor:hdr.bottomAnchor constant:8],
        [hdrSep.leadingAnchor   constraintEqualToAnchor:drawer.leadingAnchor],
        [hdrSep.trailingAnchor  constraintEqualToAnchor:drawer.trailingAnchor],
        [hdrSep.heightAnchor    constraintEqualToConstant:0.5],
    ]];

    // ── Scroll view + list container ──────────────────────────────────────────
    CGFloat scrollTop    = 0.5 + 8 + 14 + 8 + 0.5;  // topSep + padding + hdr + padding + hdrSep
    CGFloat scrollHeight = kDocDrawerHeight - scrollTop;

    _listContainer = [[NSView alloc]
                      initWithFrame:NSMakeRect(0, 0, drawerW, scrollHeight)];
    _listContainer.wantsLayer = YES;

    _scrollView = [[NSScrollView alloc] init];
    _scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _scrollView.hasVerticalScroller   = YES;
    _scrollView.hasHorizontalScroller = NO;
    _scrollView.autohidesScrollers    = YES;
    _scrollView.borderType            = NSNoBorder;
    _scrollView.drawsBackground       = NO;
    _scrollView.documentView          = _listContainer;

    [drawer addSubview:_scrollView];
    [NSLayoutConstraint activateConstraints:@[
        [_scrollView.topAnchor      constraintEqualToAnchor:hdrSep.bottomAnchor],
        [_scrollView.leadingAnchor  constraintEqualToAnchor:drawer.leadingAnchor],
        [_scrollView.trailingAnchor constraintEqualToAnchor:drawer.trailingAnchor],
        [_scrollView.bottomAnchor   constraintEqualToAnchor:drawer.bottomAnchor],
    ]];

    // Pin list container width to clip view so rows resize with window
    NSClipView *clip = _scrollView.contentView;
    [_listContainer.leadingAnchor  constraintEqualToAnchor:clip.leadingAnchor].active  = YES;
    [_listContainer.trailingAnchor constraintEqualToAnchor:clip.trailingAnchor].active = YES;
    [_listContainer.topAnchor      constraintEqualToAnchor:clip.topAnchor].active      = YES;

    // ── Drop overlay (transparent, sits on top of entire drawer) ─────────────
    _dropOverlay = [[VICEDocDropOverlayView alloc]
                    initWithFrame:NSMakeRect(0, 0, drawerW, kDocDrawerHeight)];
    _dropOverlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _dropOverlay.active = NO;
    _dropOverlay.wantsLayer = YES;
    [drawer addSubview:_dropOverlay positioned:NSWindowAbove relativeTo:nil];

    // ── Register as drag destination ──────────────────────────────────────────
    [drawer registerForDraggedTypes:@[NSPasteboardTypeFileURL]];

    return drawer;
}

// ── Reveal in Finder ──────────────────────────────────────────────────────────

- (IBAction)_revealInFinder:(id)sender
{
    NSURL *dir = [self _documentationFolderURL];
    if (dir) [[NSWorkspace sharedWorkspace] openURL:dir];
}

// ── Open / close ──────────────────────────────────────────────────────────────

- (void)_openForWindow:(NSWindow *)win gamebox:(nullable VICEGamebox *)gamebox
{
    _parentWindow = win;
    _gamebox      = gamebox;

    NSView *content = win.contentView;
    _drawerView = [self _buildDrawerView];
    [content addSubview:_drawerView];

    [NSLayoutConstraint activateConstraints:@[
        [_drawerView.leadingAnchor  constraintEqualToAnchor:content.leadingAnchor],
        [_drawerView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [_drawerView.bottomAnchor   constraintEqualToAnchor:content.bottomAnchor],
        [_drawerView.heightAnchor   constraintEqualToConstant:kDocDrawerHeight],
    ]];

    [self _rebuildDocumentList];

    _drawerView.layer.transform = CATransform3DMakeTranslation(0, -kDocDrawerHeight, 0);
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
    _isOpen        = NO;
    _listContainer = nil;
    _scrollView    = nil;
    _dropOverlay   = nil;

    NSView * __strong dv = _drawerView;
    _drawerView = nil;

    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration       = 0.20;
        ctx.timingFunction = [CAMediaTimingFunction
                              functionWithName:kCAMediaTimingFunctionEaseIn];
        dv.layer.transform = CATransform3DMakeTranslation(0, -kDocDrawerHeight, 0);
        dv.animator.alphaValue = 0.0;
    } completionHandler:^{
        [dv removeFromSuperview];
    }];
}

// ── Public ────────────────────────────────────────────────────────────────────

- (void)toggleForWindow:(NSWindow *)parentWindow
                gamebox:(nullable VICEGamebox *)gamebox
{
    if (_isOpen) {
        [self _closeAnimated];
    } else {
        [self _openForWindow:parentWindow gamebox:gamebox];
    }
}

- (void)close
{
    if (_isOpen) [self _closeAnimated];
}

// =============================================================================
#pragma mark - NSDraggingDestination
// =============================================================================

static NSSet<NSString *> *kAllowedDocExtensions(void) {
    static NSSet *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [NSSet setWithArray:@[
            // Documents
            @"pdf", @"txt", @"rtf", @"rtfd",
            // Images
            @"png", @"jpg", @"jpeg", @"gif", @"tiff", @"tif",
            @"bmp", @"heic", @"heif", @"webp",
        ]];
    });
    return s;
}

/** Returns YES if at least one URL in the pasteboard has an allowed extension. */
- (BOOL)_pasteboardContainsAllowedFiles:(NSPasteboard *)pb
{
    NSArray<NSURL *> *urls =
        [pb readObjectsForClasses:@[[NSURL class]]
                          options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    for (NSURL *u in urls) {
        if ([kAllowedDocExtensions() containsObject:u.pathExtension.lowercaseString]) {
            return YES;
        }
    }
    return NO;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender
{
    if (!_gamebox) return NSDragOperationNone;
    if (![self _pasteboardContainsAllowedFiles:sender.draggingPasteboard]) {
        return NSDragOperationNone;
    }
    _dropOverlay.active = YES;
    return NSDragOperationCopy;
}

- (void)draggingExited:(nullable id<NSDraggingInfo>)sender
{
    _dropOverlay.active = NO;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender
{
    _dropOverlay.active = NO;

    if (!_gamebox) return NO;

    NSURL *docDir = [self _documentationFolderURL];
    if (!docDir) return NO;

    NSPasteboard *pb = sender.draggingPasteboard;
    NSArray<NSURL *> *urls =
        [pb readObjectsForClasses:@[[NSURL class]]
                          options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (urls.count == 0) return NO;

    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSURL *src in urls) {
        // Skip disallowed file types
        if (![kAllowedDocExtensions() containsObject:src.pathExtension.lowercaseString]) {
            continue;
        }
        NSString *name = src.lastPathComponent;
        NSURL *dest = [docDir URLByAppendingPathComponent:name];

        // If a file with this name already exists, find a unique name
        NSUInteger counter = 1;
        NSString *base = [name stringByDeletingPathExtension];
        NSString *ext  = name.pathExtension;
        while ([fm fileExistsAtPath:dest.path]) {
            NSString *newName = ext.length
                ? [NSString stringWithFormat:@"%@ %lu.%@", base, (unsigned long)counter, ext]
                : [NSString stringWithFormat:@"%@ %lu", base, (unsigned long)counter];
            dest = [docDir URLByAppendingPathComponent:newName];
            counter++;
        }

        NSError *err = nil;
        [fm copyItemAtURL:src toURL:dest error:&err];
        // Continue even if one file fails
    }

    // Refresh the list
    [self _rebuildDocumentList];
    return YES;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender
{
    return [self draggingEntered:sender];
}

@end
