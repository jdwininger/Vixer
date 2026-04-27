/**
 * VICELibraryController.m
 *
 * Boxer-style welcome panel.
 *
 *  +----------------------------------------------------+
 *  |              Welcome to Vixer.                     |
 *  +-----------------+-----------------+---------------+
 *  |                 |                 |               |
 *  |   [grid icon]   |  [inbox icon]   | [term icon]   |
 *  |                 |                 |               |
 *  |  Browse your    | Import a new    | Open C64      |
 *  |     games       |     game        |   BASIC       |
 *  +-----------------+-----------------+---------------+
 *
 * The middle panel is also a NSDraggingDestination — dropping disk/tape/
 * cartridge files onto it imports them as a .vixer game package in
 * ~/C64 Games/ with no dialog required. Multiple files for multi-disk
 * games can be dropped at once; they are bundled into one package.
 */

#import "VICELibraryController.h"
#import "VICEImportController.h"
#import "VICEGamebox.h"
#import "VICEDisk.h"

// Window geometry
static const CGFloat kWinW     = 510.0;
static const CGFloat kWinH     = 280.0;
static const CGFloat kTitleH   = 52.0;    // top header height
static const CGFloat kPanelH   = kWinH - kTitleH;
static const CGFloat kPanelW   = kWinW / 3.0;    // 170 each
static const CGFloat kIconPt   = 58.0;            // SF Symbol point size

// Color scheme — C64 hardware two-tone (tan panels, brown bars)
#define kPanelBG    [NSColor colorWithSRGBRed:0.780 green:0.700 blue:0.578 alpha:1.0]
#define kDivColor   [NSColor colorWithSRGBRed:0.430 green:0.350 blue:0.265 alpha:0.5]
#define kTitleColor [NSColor colorWithSRGBRed:0.118 green:0.086 blue:0.055 alpha:1.0]
#define kLabelColor [NSColor colorWithSRGBRed:0.380 green:0.305 blue:0.225 alpha:1.0]
#define kHoverFill  [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0]
#define kPressFill  [NSColor colorWithSRGBRed:0.155 green:0.120 blue:0.090 alpha:1.0]
#define kDropFill   [[NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0] colorWithAlphaComponent:0.18]
#define kDropBorder [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0]

static NSString * const kGamesFolder = @"C64 Games";

static NSSet<NSString *> *kImportableExtensions(void) {
    static NSSet *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableSet *e = [[VICEDisk supportedPathExtensions] mutableCopy];
        [e addObjectsFromArray:@[@"tap", @"t64", @"crt", @"prg", @"p00"]];
        s = [e copy];
    });
    return s;
}


// =============================================================================
#pragma mark - VICEWelcomeButtonView
// =============================================================================

@interface VICEWelcomeButtonView : NSView
@property (nonatomic, copy) NSString       *symbolName;
@property (nonatomic, copy) NSString       *labelText;
@property (nonatomic, copy) void (^action)(void);
@property (nonatomic) BOOL hovered;
@property (nonatomic) BOOL pressed;
@property (nonatomic) BOOL dropHighlighted;
@end

@implementation VICEWelcomeButtonView {
    NSTrackingArea *_trackingArea;
}

- (instancetype)initWithFrame:(NSRect)frame
                   symbolName:(NSString *)sym
                        label:(NSString *)label
                       action:(void (^)(void))action
{
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _symbolName = [sym copy];
    _labelText  = [label copy];
    _action     = [action copy];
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
               owner:self
            userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

- (void)mouseEntered:(NSEvent *)e { _hovered = YES;  [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)e  { _hovered = NO;   [self setNeedsDisplay:YES]; }
- (void)mouseDown:(NSEvent *)e    { _pressed = YES;  [self setNeedsDisplay:YES]; }
- (void)mouseUp:(NSEvent *)e
{
    BOOL inside = NSPointInRect([self convertPoint:[e locationInWindow] fromView:nil],
                                self.bounds);
    _pressed = NO;
    [self setNeedsDisplay:YES];
    if (inside && _action) _action();
}

- (void)setDropHighlighted:(BOOL)v { _dropHighlighted = v; [self setNeedsDisplay:YES]; }

- (void)drawRect:(NSRect)dirtyRect
{
    NSRect bounds = self.bounds;

    // --- Background ---
    NSColor *bg = _dropHighlighted ? kDropFill
                : _pressed         ? kPressFill
                : _hovered         ? kHoverFill
                : [NSColor clearColor];
    [bg setFill];
    NSRectFill(bounds);

    // --- Drop border ---
    if (_dropHighlighted) {
        [kDropBorder setStroke];
        NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 8, 8)
                                                               xRadius:10 yRadius:10];
        border.lineWidth = 2;
        CGFloat dash[] = {7, 4};
        [border setLineDash:dash count:2 phase:0];
        [border stroke];
    }

    // --- SF Symbol icon ---
    NSImage *img = [NSImage imageWithSystemSymbolName:_symbolName
                                accessibilityDescription:nil];
    NSImageSymbolConfiguration *cfg =
        [NSImageSymbolConfiguration configurationWithPointSize:kIconPt
                                                        weight:NSFontWeightThin];
    img = [img imageWithSymbolConfiguration:cfg];

    NSColor *iconColor = _dropHighlighted       ? kDropBorder
                         : (_hovered || _pressed) ? [NSColor whiteColor]
                         : kTitleColor;
    // Build a tinted version: fill with iconColor then mask to symbol shape.
    NSImage *tinted = [NSImage imageWithSize:img.size flipped:NO drawingHandler:^BOOL(NSRect r) {
        [iconColor setFill];
        NSRectFill(r);
        [img drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationDestinationIn fraction:1.0];
        return YES;
    }];
    NSSize iSz = img.size;
    CGFloat ix = (bounds.size.width - iSz.width) / 2.0;
    CGFloat iy = (bounds.size.height - iSz.height) / 2.0 + 22.0; // shift up to leave room for label
    [tinted drawInRect:NSMakeRect(ix, iy, iSz.width, iSz.height)
              fromRect:NSZeroRect
             operation:NSCompositingOperationSourceOver
              fraction:1.0
        respectFlipped:YES hints:nil];

    // --- Label ---
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = NSTextAlignmentCenter;
    ps.lineBreakMode = NSLineBreakByWordWrapping;
    NSDictionary *attrs = @{
        NSFontAttributeName:            [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: _dropHighlighted       ? kDropBorder
                                       : (_hovered || _pressed) ? [NSColor whiteColor]
                                       : kLabelColor,
        NSParagraphStyleAttributeName:  ps
    };
    NSRect labelRect = NSMakeRect(8, 10, bounds.size.width - 16, 36);
    [_labelText drawInRect:labelRect withAttributes:attrs];
}

@end


// =============================================================================
#pragma mark - VICELibraryController
// =============================================================================

@implementation VICELibraryController {
    VICEWelcomeButtonView *_importPanel;   // middle — also drop zone
    VICEImportController  *_importController;
}

// --- Init --------------------------------------------------------------------

- (instancetype)init
{
    NSRect frame = NSMakeRect(0, 0, kWinW, kWinH);
    NSUInteger style = (NSWindowStyleMaskTitled
                        | NSWindowStyleMaskClosable
                        | NSWindowStyleMaskFullSizeContentView);
    NSWindow *win = [[NSWindow alloc] initWithContentRect:frame
                                                styleMask:style
                                                  backing:NSBackingStoreBuffered
                                                    defer:YES];
    win.title                          = @"Vixer";
    win.titlebarAppearsTransparent     = YES;
    win.titleVisibility                = NSWindowTitleHidden;
    win.movableByWindowBackground      = YES;
    win.backgroundColor                = [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0];
    win.appearance                     = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    // Fixed size — not resizable
    win.minSize = win.maxSize = NSMakeSize(kWinW, kWinH);

    self = [super initWithWindow:win];
    if (!self) return nil;

    [self _buildUI];
    [self.window center];
    return self;
}

// --- Public ------------------------------------------------------------------

- (void)showLibrary
{
    if (!self.isWindowLoaded) [self loadWindow];
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
}

- (NSURL *)gamesFolderURL
{
    NSURL *home   = [NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES];
    NSURL *folder = [home URLByAppendingPathComponent:kGamesFolder isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:folder
                             withIntermediateDirectories:YES attributes:nil error:nil];
    // Apply the custom folder icon once per launch (works for existing folders too).
    static dispatch_once_t iconOnce;
    dispatch_once(&iconOnce, ^{
        NSImage *icon = [NSImage imageNamed:@"C64FolderIcon"];
        if (icon) [[NSWorkspace sharedWorkspace] setIcon:icon forFile:folder.path options:0];
    });
    return folder;
}

// --- UI construction ---------------------------------------------------------

- (void)_buildUI
{
    NSView *content = self.window.contentView;

    // Tan panel background — local Aqua appearance so labels/controls render dark on light
    content.wantsLayer = YES;
    content.layer.backgroundColor = kPanelBG.CGColor;
    content.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];

    // ── Dark brown header covering the titlebar + title zone ──────────────────
    NSView *hdrBar = [[NSView alloc] initWithFrame:NSMakeRect(0, kPanelH, kWinW, kTitleH)];
    hdrBar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    hdrBar.wantsLayer = YES;
    hdrBar.layer.backgroundColor = [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0].CGColor;
    hdrBar.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [content addSubview:hdrBar];

    // ── Title label ──────────────────────────────────────────────────────────
    NSTextField *title = [NSTextField labelWithString:@"Welcome to Vixer."];
    title.font      = [NSFont systemFontOfSize:22 weight:NSFontWeightSemibold];
    title.textColor = [NSColor colorWithSRGBRed:0.920 green:0.870 blue:0.790 alpha:1.0];
    title.alignment = NSTextAlignmentCenter;
    title.frame     = NSMakeRect(0, kWinH - kTitleH + 2, kWinW, kTitleH - 4);
    title.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [content addSubview:title];

    // ── Horizontal rule below title ───────────────────────────────────────────
    NSBox *rule = [[NSBox alloc] initWithFrame:NSMakeRect(0, kPanelH, kWinW, 0.5)];
    rule.boxType   = NSBoxSeparator;
    rule.autoresizingMask = NSViewWidthSizable;
    [content addSubview:rule];

    // ── Three button panels ────────────────────────────────────────────────────
    __weak __typeof__(self) weak = self;

    NSArray *defs = @[
        @{ @"sym": @"rectangle.grid.2x2.fill", @"lbl": @"Browse your games" },
        @{ @"sym": @"tray.and.arrow.down.fill", @"lbl": @"Import a new game" },
        @{ @"sym": @"terminal",                 @"lbl": @"Open C64 BASIC"    }
    ];

    for (NSInteger i = 0; i < 3; i++) {
        NSRect pRect = NSMakeRect(i * kPanelW, 0, kPanelW, kPanelH);
        NSDictionary *def = defs[i];

        void (^act)(void) = nil;
        if (i == 0) act = ^{ [weak _browseGames];  };
        if (i == 1) act = ^{ [weak _clickImport];  };
        if (i == 2) act = ^{ [weak _openBasic];    };

        VICEWelcomeButtonView *btn =
            [[VICEWelcomeButtonView alloc] initWithFrame:pRect
                                              symbolName:def[@"sym"]
                                                   label:def[@"lbl"]
                                                  action:act];
        btn.autoresizingMask = NSViewMaxXMargin | NSViewHeightSizable;
        [content addSubview:btn];

        // Keep reference to import panel for drop highlighting
        if (i == 1) _importPanel = btn;

        // Vertical dividers
        if (i < 2) {
            NSBox *div = [[NSBox alloc] initWithFrame:
                NSMakeRect((i + 1) * kPanelW - 0.5, 0, 0.5, kPanelH)];
            div.boxType   = NSBoxSeparator;
            div.autoresizingMask = NSViewMaxXMargin | NSViewHeightSizable;
            [content addSubview:div];
        }
    }

    // Register the entire window for drops (handled via NSDraggingDestination
    // on the window controller, which we implement below).
    [content registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
}

// --- Button actions ----------------------------------------------------------

- (void)_browseGames
{
    [[NSWorkspace sharedWorkspace] openURL:self.gamesFolderURL];
}

- (void)_clickImport
{
    if (!_importController) _importController = [[VICEImportController alloc] init];
    [_importController showImportWindow];
}

- (void)_openBasic
{
    // Create an untitled VICESession — no disk → bare C64 BASIC prompt.
    NSError *err = nil;
    [[NSDocumentController sharedDocumentController]
        openUntitledDocumentAndDisplay:YES error:&err];
    if (err) [[NSAlert alertWithError:err] runModal];
}

// --- Auto-import (same logic as before) --------------------------------------

- (void)_importURLs:(NSArray<NSURL *> *)urls
{
    // Filter to importable media
    NSMutableArray<NSURL *> *media = [NSMutableArray array];
    NSSet<NSString *> *ok = kImportableExtensions();
    for (NSURL *u in urls) {
        if ([ok containsObject:u.pathExtension.lowercaseString]) [media addObject:u];
    }
    if (!media.count) return;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];

        // Group multi-disk sets by base name
        NSMutableDictionary<NSString *, NSMutableArray<NSURL *> *> *groups =
            [NSMutableDictionary dictionary];
        for (NSURL *u in media) {
            NSString *stem = u.lastPathComponent.stringByDeletingPathExtension;
            NSRegularExpression *re =
                [NSRegularExpression
                    regularExpressionWithPattern:@"[\\s_\\-\\(]*[dD]?[iI]?[sS]?[kK]?[\\s_\\-]?\\d+[\\)]*$"
                                         options:0 error:nil];
            NSString *base = [re stringByReplacingMatchesInString:stem
                                                          options:0
                                                            range:NSMakeRange(0, stem.length)
                                                     withTemplate:@""];
            if (!base.length) base = stem;
            if (!groups[base]) groups[base] = [NSMutableArray array];
            [groups[base] addObject:u];
        }

        for (NSString *gameName in groups) {
            NSArray<NSURL *> *files = groups[gameName];

            NSString *destName = gameName;
            NSURL *dest = [self.gamesFolderURL
                URLByAppendingPathComponent:[destName stringByAppendingPathExtension:@"vixer"]
                               isDirectory:YES];
            NSUInteger sfx = 2;
            while ([fm fileExistsAtPath:dest.path]) {
                destName = [NSString stringWithFormat:@"%@ %lu", gameName, (unsigned long)sfx++];
                dest = [self.gamesFolderURL
                    URLByAppendingPathComponent:[destName stringByAppendingPathExtension:@"vixer"]
                                   isDirectory:YES];
            }

            VICEGamebox *box = [VICEGamebox gameboxWithURL:dest];
            if (!box) continue;
            box.gameName       = destName;
            box.gameIdentifier = [[NSUUID UUID] UUIDString];

            NSMutableArray<NSDictionary *> *launchers = [NSMutableArray array];
            BOOL firstDisk = YES;
            for (NSURL *src in files) {
                NSString *ext = src.pathExtension.lowercaseString;
                NSString *subdir;
                if ([[VICEDisk supportedPathExtensions] containsObject:ext])
                    subdir = VICEGameboxDisksFolderName;
                else if ([@[@"tap", @"t64"] containsObject:ext])
                    subdir = VICEGameboxTapesFolderName;
                else if ([ext isEqualToString:@"crt"])
                    subdir = VICEGameboxCartridgesFolderName;
                else
                    subdir = @"Media";

                NSURL *subdirURL = [dest URLByAppendingPathComponent:subdir isDirectory:YES];
                [fm createDirectoryAtURL:subdirURL withIntermediateDirectories:YES
                              attributes:nil error:nil];
                [fm copyItemAtURL:src
                            toURL:[subdirURL URLByAppendingPathComponent:src.lastPathComponent]
                            error:nil];

                if ([subdir isEqualToString:VICEGameboxDisksFolderName] && firstDisk) {
                    [launchers addObject:@{
                        VICELauncherTitleKey:            destName,
                        VICELauncherDiskRelativePathKey: [subdir stringByAppendingPathComponent:src.lastPathComponent],
                        VICELauncherIsDefaultKey:        @YES
                    }];
                    firstDisk = NO;
                }
            }
            if (launchers.count) box.launchers = launchers;
            [box saveGameInfo:nil];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            // Briefly flash the import panel to confirm
            [self.window makeKeyAndOrderFront:nil];
        });
    });
}

// --- NSDraggingDestination ---------------------------------------------------

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender
{
    NSDragOperation op = [self _dragOpFor:sender];
    _importPanel.dropHighlighted = (op != NSDragOperationNone);
    return op;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender
{
    NSDragOperation op = [self _dragOpFor:sender];
    _importPanel.dropHighlighted = (op != NSDragOperationNone);
    return op;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender { _importPanel.dropHighlighted = NO; }
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender { return YES; }

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender
{
    _importPanel.dropHighlighted = NO;
    NSArray<NSURL *> *urls = [sender.draggingPasteboard
        readObjectsForClasses:@[[NSURL class]]
                      options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (!urls.count) return NO;
    [self _importURLs:urls];
    return YES;
}

- (NSDragOperation)_dragOpFor:(id<NSDraggingInfo>)info
{
    NSArray<NSURL *> *urls = [info.draggingPasteboard
        readObjectsForClasses:@[[NSURL class]]
                      options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    NSSet<NSString *> *ok = kImportableExtensions();
    for (NSURL *u in urls) {
        if ([ok containsObject:u.pathExtension.lowercaseString]) return NSDragOperationCopy;
    }
    return NSDragOperationNone;
}

@end
