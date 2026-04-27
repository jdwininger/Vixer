/**
 * VICEImportController.m
 *
 * Boxer-style two-page game import wizard.
 *
 *  Page 1 — Drop zone: accepts disk/tape/cartridge images
 *  Page 2 — Completion: cover-art drop well, name editing, launch buttons
 */

#import "VICEImportController.h"
#import "VICEGamebox.h"
#import "VICEDisk.h"

// ----------------------------------------------------------------------------
// Layout constants
// ----------------------------------------------------------------------------

static const CGFloat kW         = 440.0;  // window width
static const CGFloat kContentH  = 246.0;  // main content area height
static const CGFloat kBarH      =  44.0;  // bottom button bar height
static const CGFloat kTotalH    = kContentH + kBarH;  // 290

// Colours — C64 hardware two-tone (tan panels, brown bars)
#define kPanelBG   [NSColor colorWithSRGBRed:0.780 green:0.700 blue:0.578 alpha:1.0]
#define kBarBG     [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0]
#define kBG        kPanelBG
#define kPrimary   [NSColor colorWithSRGBRed:0.118 green:0.086 blue:0.055 alpha:1.0]
#define kSecondary [NSColor colorWithSRGBRed:0.380 green:0.305 blue:0.225 alpha:1.0]
#define kHintText  [NSColor colorWithSRGBRed:0.520 green:0.430 blue:0.330 alpha:1.0]
#define kDash      [NSColor colorWithSRGBRed:0.430 green:0.350 blue:0.265 alpha:0.7]
#define kDropHL    [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0]

// ----------------------------------------------------------------------------
// Helpers
// ----------------------------------------------------------------------------

static NSSet<NSString *> *importableExtensions(void) {
    static NSSet *s = nil;
    static dispatch_once_t t;
    dispatch_once(&t, ^{
        NSMutableSet *e = [[VICEDisk supportedPathExtensions] mutableCopy];
        [e addObjectsFromArray:@[@"tap", @"t64", @"crt", @"prg", @"p00"]];
        s = [e copy];
    });
    return s;
}

static NSURL *vixerGamesFolderURL(void) {
    NSURL *home   = [NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES];
    NSURL *folder = [home URLByAppendingPathComponent:@"C64 Games" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:folder
                             withIntermediateDirectories:YES attributes:nil error:nil];
    return folder;
}

// Returns the path to the bundled c1541 helper binary, or nil if not found.
static NSURL *c1541BinaryURL(void) {
    NSURL *appDir = NSBundle.mainBundle.executableURL.URLByDeletingLastPathComponent;
    NSURL *candidate = [appDir URLByAppendingPathComponent:@"c1541"];
    if ([[NSFileManager defaultManager] isExecutableFileAtPath:candidate.path])
        return candidate;
    return nil;
}

// Returns a gamebox-friendly name derived from a filename (strips disk-number suffixes).
static NSString *gameNameFromFilename(NSString *filename) {
    NSString *stem = filename.stringByDeletingPathExtension;
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"[\\s_\\-\\(]*[dD]?[iI]?[sS]?[kK]?[\\s_\\-]?\\d+[\\)]*$"
                             options:0 error:nil];
    NSString *name = [re stringByReplacingMatchesInString:stem
                                                  options:0
                                                    range:NSMakeRange(0, stem.length)
                                             withTemplate:@""];
    return name.length ? name : stem;
}


// ============================================================================
#pragma mark - VICEImportDropZoneView  (Page 1)
// ============================================================================

@interface VICEImportDropZoneView : NSView
@property (nonatomic) BOOL highlighted;
@property (nonatomic, copy) void (^filesDropped)(NSArray<NSURL *> *urls);
@end

@implementation VICEImportDropZoneView

- (instancetype)initWithFrame:(NSRect)f {
    self = [super initWithFrame:f];
    if (self) [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    return self;
}

- (void)drawRect:(NSRect)dirty {
    NSRect b = self.bounds;

    // Background — match panel blue
    [kBG setFill];
    NSRectFill(b);

    // Dashed drop-zone rect (inset from edges, reserving bottom for text)
    CGFloat pad = 30.0, textH = 76.0;
    NSRect dz = NSMakeRect(pad, textH, b.size.width - pad * 2, b.size.height - textH - 20);

    if (_highlighted) {
        [[kDropHL colorWithAlphaComponent:0.10] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:dz xRadius:14 yRadius:14] fill];
    }

    NSColor *borderColor = _highlighted ? kDropHL : kDash;
    [borderColor setStroke];
    NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:dz xRadius:14 yRadius:14];
    border.lineWidth = 2.0;
    CGFloat dash[] = {9.0, 5.0};
    [border setLineDash:dash count:2 phase:0.0];
    [border stroke];

    // Icons inside the dashed box: disc | folder
    NSImageSymbolConfiguration *cfg =
        [NSImageSymbolConfiguration configurationWithPointSize:50 weight:NSFontWeightThin];
    NSImage *discImg   = [[NSImage imageWithSystemSymbolName:@"opticaldisc"
                                       accessibilityDescription:nil]
                           imageWithSymbolConfiguration:cfg];
    NSImage *folderImg = [[NSImage imageWithSystemSymbolName:@"folder.fill"
                                       accessibilityDescription:nil]
                           imageWithSymbolConfiguration:cfg];

    CGFloat iconW = 50, iconH = 50;
    CGFloat sep   = 18.0;
    CGFloat totalW = iconW + sep + 4.0 + sep + iconW;  // 4 = divider width
    CGFloat cx = NSMidX(dz);
    CGFloat iy = NSMidY(dz) + 6.0;

    CGFloat x1 = cx - totalW / 2.0;
    CGFloat x2 = x1 + iconW + sep + 4.0 + sep;

    CGFloat iconAlpha = _highlighted ? 1.0 : 0.55;

    [discImg drawInRect:NSMakeRect(x1, iy - iconH / 2.0, iconW, iconH)
               fromRect:NSZeroRect
              operation:NSCompositingOperationSourceOver
               fraction:iconAlpha
         respectFlipped:YES hints:nil];

    // Vertical divider between icons
    NSBezierPath *div = [NSBezierPath bezierPath];
    CGFloat divX = x1 + iconW + sep;
    [div moveToPoint:NSMakePoint(divX, iy - 22)];
    [div lineToPoint:NSMakePoint(divX, iy + 22)];
    div.lineWidth = 1.5;
    [[NSColor colorWithWhite:0.55 alpha:0.4] setStroke];
    [div stroke];

    [folderImg drawInRect:NSMakeRect(x2, iy - iconH / 2.0, iconW, iconH)
                 fromRect:NSZeroRect
                operation:NSCompositingOperationSourceOver
                 fraction:iconAlpha
           respectFlipped:YES hints:nil];

    // "Drop your game here." heading
    NSMutableParagraphStyle *center = [[NSMutableParagraphStyle alloc] init];
    center.alignment = NSTextAlignmentCenter;

    NSDictionary *headAttrs = @{
        NSFontAttributeName:            [NSFont systemFontOfSize:22 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: _highlighted ? kDropHL : kPrimary,
        NSParagraphStyleAttributeName:  center,
    };
    [@"Drop your game here." drawInRect:NSMakeRect(16, 42, b.size.width - 32, 28)
                         withAttributes:headAttrs];

    // Subtitle
    NSDictionary *subAttrs = @{
        NSFontAttributeName:            [NSFont systemFontOfSize:12 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: kSecondary,
        NSParagraphStyleAttributeName:  center,
    };
    [@"Drop a disk image (.d64, .d81\u2026), tape (.tap) or cartridge (.crt)\n"
     @"and Vixer will import it into a new gamebox."
     drawInRect:NSMakeRect(16, 6, b.size.width - 32, 36)
     withAttributes:subAttrs];
}

// MARK: NSDraggingDestination

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)s {
    NSDragOperation op = [self _dragOpFor:s];
    if (op != NSDragOperationNone) { _highlighted = YES; [self setNeedsDisplay:YES]; }
    return op;
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)s { return [self _dragOpFor:s]; }
- (void)draggingExited:(id<NSDraggingInfo>)s { _highlighted = NO; [self setNeedsDisplay:YES]; }
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)s { return YES; }

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    _highlighted = NO;
    [self setNeedsDisplay:YES];
    NSArray<NSURL *> *all = [sender.draggingPasteboard
        readObjectsForClasses:@[[NSURL class]]
                      options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    NSMutableArray<NSURL *> *valid = [NSMutableArray array];
    for (NSURL *u in all)
        if ([importableExtensions() containsObject:u.pathExtension.lowercaseString])
            [valid addObject:u];
    if (!valid.count) return NO;
    if (_filesDropped) _filesDropped(valid);
    return YES;
}

- (NSDragOperation)_dragOpFor:(id<NSDraggingInfo>)info {
    NSArray<NSURL *> *urls = [info.draggingPasteboard
        readObjectsForClasses:@[[NSURL class]]
                      options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    for (NSURL *u in urls)
        if ([importableExtensions() containsObject:u.pathExtension.lowercaseString])
            return NSDragOperationCopy;
    return NSDragOperationNone;
}

@end


// ============================================================================
#pragma mark - VICEImportArtWell  (Page 2 cover-art drop well)
// ============================================================================

@interface VICEImportArtWell : NSView
@property (nonatomic, strong, nullable) NSImage *image;
@property (nonatomic) BOOL highlighted;
@property (nonatomic, copy) void (^imageDropped)(NSImage *img);
@end

@implementation VICEImportArtWell

- (instancetype)initWithFrame:(NSRect)f {
    self = [super initWithFrame:f];
    if (self) {
        [self registerForDraggedTypes:@[NSPasteboardTypeTIFF, NSPasteboardTypePNG,
                                         NSPasteboardTypeFileURL]];
    }
    return self;
}

- (void)drawRect:(NSRect)dirty {
    NSRect b = self.bounds;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:b xRadius:10 yRadius:10];

    if (_image) {
        [[NSColor colorWithSRGBRed:0.780 green:0.700 blue:0.578 alpha:1.0] setFill];
        [bg fill];
        // Clip image to rounded rect
        [bg setClip];
        [_image drawInRect:b fromRect:NSZeroRect
                 operation:NSCompositingOperationSourceOver
                  fraction:1.0 respectFlipped:YES hints:nil];
    } else {
        // Placeholder: dark rounded square + disc icon
        [[NSColor colorWithSRGBRed:0.700 green:0.620 blue:0.500 alpha:1.0] setFill];
        [bg fill];

        NSImageSymbolConfiguration *cfg =
            [NSImageSymbolConfiguration configurationWithPointSize:44 weight:NSFontWeightThin];
        NSImage *icon = [[NSImage imageWithSystemSymbolName:@"internaldrive.fill"
                                      accessibilityDescription:nil]
                          imageWithSymbolConfiguration:cfg];
        NSSize iSz = icon.size;
        [[NSColor colorWithSRGBRed:0.380 green:0.305 blue:0.225 alpha:0.35] set];
        [icon drawInRect:NSMakeRect((b.size.width  - iSz.width)  / 2.0,
                                    (b.size.height - iSz.height) / 2.0 + 4.0,
                                    iSz.width, iSz.height)
                fromRect:NSZeroRect
               operation:NSCompositingOperationSourceAtop
                fraction:1.0 respectFlipped:YES hints:nil];
    }

    // Drop highlight border
    if (_highlighted) {
        [kDropHL setStroke];
        NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, 2, 2)
                                                               xRadius:9 yRadius:9];
        border.lineWidth = 3.0;
        [border stroke];
    }
}

// MARK: NSDraggingDestination

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)s {
    _highlighted = YES; [self setNeedsDisplay:YES]; return NSDragOperationCopy;
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)s { return NSDragOperationCopy; }
- (void)draggingExited:(id<NSDraggingInfo>)s { _highlighted = NO; [self setNeedsDisplay:YES]; }
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)s { return YES; }

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    _highlighted = NO;
    NSImage *img = [[NSImage alloc] initWithPasteboard:sender.draggingPasteboard];
    if (!img) {
        NSURL *u = [sender.draggingPasteboard
            readObjectsForClasses:@[[NSURL class]]
                          options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}].firstObject;
        if (u) img = [[NSImage alloc] initWithContentsOfURL:u];
    }
    if (!img) { [self setNeedsDisplay:YES]; return NO; }
    self.image = img;
    [self setNeedsDisplay:YES];
    if (_imageDropped) _imageDropped(img);
    return YES;
}

@end


// ============================================================================
#pragma mark - VICEImportController
// ============================================================================

@implementation VICEImportController {
    NSView           *_dropPage;
    NSView           *_completionPage;

    VICEGamebox      *_gamebox;

    // Completion-page controls
    VICEImportArtWell *_artWell;
    NSTextField       *_nameField;
    NSTextField       *_congrats;

    // Bottom-bar buttons (shown/hidden per page)
    NSButton          *_showInFinderBtn;
    NSButton          *_launchBtn;
}

// MARK: Init

- (instancetype)init {
    NSRect frame = NSMakeRect(0, 0, kW, kTotalH);
    NSUInteger style = (NSWindowStyleMaskTitled
                        | NSWindowStyleMaskClosable
                        | NSWindowStyleMaskFullSizeContentView);
    NSWindow *win = [[NSWindow alloc] initWithContentRect:frame
                                                styleMask:style
                                                  backing:NSBackingStoreBuffered
                                                    defer:YES];
    win.title                      = @"Import a Game";
    win.titlebarAppearsTransparent = YES;
    win.titleVisibility            = NSWindowTitleHidden;
    win.movableByWindowBackground  = YES;
    win.backgroundColor            = [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0];
    win.appearance                 = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    win.minSize = win.maxSize      = NSMakeSize(kW, kTotalH);

    self = [super initWithWindow:win];
    if (!self) return nil;
    [self _buildUI];
    [self.window center];
    return self;
}

// MARK: Public

- (void)showImportWindow {
    // Reset to page 1
    _dropPage.hidden       = NO;
    _completionPage.hidden = YES;
    _showInFinderBtn.hidden = YES;
    _launchBtn.hidden       = YES;
    _gamebox = nil;
    _artWell.image = nil;
    [_artWell setNeedsDisplay:YES];
    [self.window setTitle:@"Import a Game"];

    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
}

// MARK: UI construction

- (void)_buildUI {
    NSView *content = self.window.contentView;

    // Tan panel background — local Aqua appearance so controls render dark on light
    content.wantsLayer = YES;
    content.layer.backgroundColor = kPanelBG.CGColor;
    content.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];

    NSRect pageFrame = NSMakeRect(0, kBarH, kW, kContentH);

    _dropPage = [self _buildDropPage:pageFrame];
    [content addSubview:_dropPage];

    _completionPage = [self _buildCompletionPage:pageFrame];
    _completionPage.hidden = YES;
    [content addSubview:_completionPage];

    [self _buildBottomBar:content];
}

- (NSView *)_buildDropPage:(NSRect)frame {
    NSView *page = [[NSView alloc] initWithFrame:frame];
    page.wantsLayer = YES;
    page.layer.backgroundColor = kPanelBG.CGColor;

    // Dark brown header covering the macOS titlebar zone
    NSView *hdrBar = [[NSView alloc] initWithFrame:NSMakeRect(0, kContentH - 28, kW, 28)];
    hdrBar.wantsLayer = YES;
    hdrBar.layer.backgroundColor = [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0].CGColor;
    hdrBar.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [page addSubview:hdrBar];

    // Window title — centred in the dark header
    NSTextField *title = [NSTextField labelWithString:@"Import a Game"];
    title.font      = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    title.textColor = [NSColor colorWithSRGBRed:0.920 green:0.870 blue:0.790 alpha:1.0];
    title.alignment = NSTextAlignmentCenter;
    title.frame     = NSMakeRect(0, kContentH - 26, kW, 18);
    [page addSubview:title];

    // Drop zone — fills the area below the title
    __weak __typeof__(self) weak = self;
    VICEImportDropZoneView *dz =
        [[VICEImportDropZoneView alloc] initWithFrame:NSMakeRect(0, 0, kW, kContentH - 40)];
    dz.filesDropped = ^(NSArray<NSURL *> *urls) { [weak _handleDroppedURLs:urls]; };
    [page addSubview:dz];

    return page;
}

- (NSView *)_buildCompletionPage:(NSRect)frame {
    NSView *page = [[NSView alloc] initWithFrame:frame];
    page.wantsLayer = YES;
    page.layer.backgroundColor = kPanelBG.CGColor;

    // Dark brown header covering the macOS titlebar zone
    NSView *hdrBar = [[NSView alloc] initWithFrame:NSMakeRect(0, kContentH - 28, kW, 28)];
    hdrBar.wantsLayer = YES;
    hdrBar.layer.backgroundColor = [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0].CGColor;
    hdrBar.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [page addSubview:hdrBar];

    CGFloat cx = kW / 2.0;

    // "Congratulations!" text — shifted down to sit below the dark header
    _congrats = [NSTextField wrappingLabelWithString:
                 @"Congratulations! Your new\ngamebox is ready to play."];
    _congrats.font      = [NSFont systemFontOfSize:18 weight:NSFontWeightSemibold];
    _congrats.textColor = kPrimary;
    _congrats.alignment = NSTextAlignmentCenter;
    _congrats.frame     = NSMakeRect(20, kContentH - 86, kW - 40, 58);
    [page addSubview:_congrats];

    // Cover-art well (110×110, centered)
    CGFloat artSide = 110.0;
    CGFloat artX    = cx - artSide / 2.0;
    CGFloat artY    = kContentH - 86 - 12 - artSide;  // 12px gap below congrats
    _artWell = [[VICEImportArtWell alloc] initWithFrame:NSMakeRect(artX, artY, artSide, artSide)];
    __weak __typeof__(self) weak = self;
    _artWell.imageDropped = ^(NSImage *img) { [weak _saveArtImage:img]; };
    [page addSubview:_artWell];

    // Annotation: left of art well
    NSTextField *hintL = [NSTextField labelWithString:
                          @"Drop in box-art\nto give the game\nyour own icon\u2026"];
    hintL.font      = [NSFont systemFontOfSize:10.5 weight:NSFontWeightRegular];
    hintL.textColor = kHintText;
    hintL.alignment = NSTextAlignmentRight;
    hintL.frame     = NSMakeRect(8, artY + (artSide - 44) / 2.0, artX - 16, 44);
    [page addSubview:hintL];

    // Annotation: right of art well
    NSTextField *hintR = [NSTextField labelWithString:
                          @"Give your game\na prettier name\u2026"];
    hintR.font      = [NSFont systemFontOfSize:10.5 weight:NSFontWeightRegular];
    hintR.textColor = kHintText;
    hintR.alignment = NSTextAlignmentLeft;
    CGFloat hintRX  = artX + artSide + 12;
    hintR.frame     = NSMakeRect(hintRX, artY + (artSide - 30) / 2.0,
                                 kW - hintRX - 8, 30);
    [page addSubview:hintR];

    // Game name field (editable, centered below art)
    CGFloat fieldW = 220.0;
    CGFloat fieldY = artY - 32;
    _nameField = [[NSTextField alloc] initWithFrame:
                  NSMakeRect(cx - fieldW / 2.0, fieldY, fieldW, 24)];
    _nameField.font            = [NSFont systemFontOfSize:14 weight:NSFontWeightMedium];
    _nameField.textColor       = kPrimary;
    _nameField.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.08];
    _nameField.bezeled         = NO;
    _nameField.drawsBackground = YES;
    _nameField.alignment       = NSTextAlignmentCenter;
    _nameField.placeholderString = @"Game name";
    _nameField.target            = self;
    _nameField.action            = @selector(_nameFieldChanged:);
    [page addSubview:_nameField];

    return page;
}

- (void)_buildBottomBar:(NSView *)content {
    // Separator line
    NSBox *sep = [[NSBox alloc] initWithFrame:NSMakeRect(0, kBarH - 0.5, kW, 0.5)];
    sep.boxType = NSBoxSeparator;
    [content addSubview:sep];

    // Bottom bar — dark brown; force dark appearance so buttons render light-on-dark
    NSView *bar = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kW, kBarH)];
    bar.wantsLayer = YES;
    bar.layer.backgroundColor = kBarBG.CGColor;
    bar.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [content addSubview:bar];

    CGFloat bY = (kBarH - 22) / 2.0;

    // [?] help button (far left)
    NSButton *helpBtn = [NSButton buttonWithTitle:@"?" target:self action:nil];
    helpBtn.bezelStyle = NSBezelStyleCircular;
    helpBtn.frame      = NSMakeRect(10, bY, 22, 22);
    [bar addSubview:helpBtn];

    // [Launch game] button (default, blue) — hidden until completion page
    _launchBtn = [NSButton buttonWithTitle:@"Launch game"
                                    target:self
                                    action:@selector(_launchGame:)];
    _launchBtn.bezelStyle = NSBezelStyleRounded;
    _launchBtn.keyEquivalent = @"\r";
    [_launchBtn sizeToFit];
    _launchBtn.frame = NSMakeRect(kW - _launchBtn.frame.size.width - 12, bY,
                                  _launchBtn.frame.size.width, 22);
    _launchBtn.hidden = YES;
    [bar addSubview:_launchBtn];

    // [Close] button — positioned to the left of Launch with an 8pt gap
    NSButton *closeBtn = [NSButton buttonWithTitle:@"Close"
                                            target:self
                                            action:@selector(_closeImport:)];
    closeBtn.bezelStyle = NSBezelStyleRounded;
    [closeBtn sizeToFit];
    closeBtn.frame = NSMakeRect(_launchBtn.frame.origin.x - closeBtn.frame.size.width - 8, bY,
                                closeBtn.frame.size.width, 22);
    [bar addSubview:closeBtn];

    // [Show in Finder] button — hidden until completion page
    _showInFinderBtn = [NSButton buttonWithTitle:@"Show in Finder"
                                          target:self
                                          action:@selector(_showInFinder:)];
    _showInFinderBtn.bezelStyle = NSBezelStyleRounded;
    [_showInFinderBtn sizeToFit];
    _showInFinderBtn.frame = NSMakeRect(42, bY,
                                        _showInFinderBtn.frame.size.width, 22);
    _showInFinderBtn.hidden = YES;
    [bar addSubview:_showInFinderBtn];
}

// MARK: Drop handling → gamebox creation

- (void)_handleDroppedURLs:(NSArray<NSURL *> *)urls {
    // Create the gamebox synchronously on the main thread
    // (file copies for disk images are small — < 1 MB each)
    NSFileManager *fm = [NSFileManager defaultManager];

    // Derive game name from the first file
    NSString *gameName = gameNameFromFilename(urls.firstObject.lastPathComponent);

    // Pick a unique bundle path
    NSString *destName = gameName;
    NSURL *dest = [vixerGamesFolderURL()
        URLByAppendingPathComponent:[destName stringByAppendingPathExtension:@"vixer"]
                       isDirectory:YES];
    NSUInteger sfx = 2;
    while ([fm fileExistsAtPath:dest.path]) {
        destName = [NSString stringWithFormat:@"%@ %lu", gameName, (unsigned long)sfx++];
        dest = [vixerGamesFolderURL()
            URLByAppendingPathComponent:[destName stringByAppendingPathExtension:@"vixer"]
                           isDirectory:YES];
    }

    VICEGamebox *box = [VICEGamebox gameboxWithURL:dest];
    if (!box) return;

    box.gameName       = destName;
    box.gameIdentifier = [[NSUUID UUID] UUIDString];

    NSMutableArray<NSDictionary *> *launchers = [NSMutableArray array];

    for (NSURL *srcOriginal in urls) {
        NSURL   *src = srcOriginal;
        NSString *ext = src.pathExtension.lowercaseString;

        // Convert T64 tape archives to D64 disk images so they land in Disks/
        // with a proper disk launcher. Fall back to Tapes/ if c1541 is unavailable.
        if ([ext isEqualToString:@"t64"]) {
            NSURL *converted = [self _convertT64ToD64AtURL:src destName:destName];
            if (converted) {
                src = converted;
                ext = @"d64";
            }
        }

        NSString *subdir;
        if ([[VICEDisk supportedPathExtensions] containsObject:ext])
            subdir = VICEGameboxDisksFolderName;
        else if ([@[@"tap", @"t64"] containsObject:ext])
            subdir = VICEGameboxTapesFolderName;
        else if ([ext isEqualToString:@"crt"])
            subdir = VICEGameboxCartridgesFolderName;
        else if ([@[@"prg", @"p00"] containsObject:ext])
            subdir = VICEGameboxProgramsFolderName;
        else
            subdir = @"Media";

        NSURL *subdirURL = [dest URLByAppendingPathComponent:subdir isDirectory:YES];
        [fm createDirectoryAtURL:subdirURL withIntermediateDirectories:YES
                      attributes:nil error:nil];
        [fm copyItemAtURL:src
                    toURL:[subdirURL URLByAppendingPathComponent:src.lastPathComponent]
                    error:nil];

        if ([subdir isEqualToString:VICEGameboxDisksFolderName]) {
            // Count already-added disk launchers to determine this disk's ordinal.
            NSUInteger diskOrdinal = 0;
            for (NSDictionary *l in launchers) {
                if (l[VICELauncherDiskRelativePathKey]) diskOrdinal++;
            }
            BOOL isDefault = (diskOrdinal == 0);
            NSString *launcherTitle = isDefault ? destName
                : [NSString stringWithFormat:@"%@ (Disk %lu)", destName, (unsigned long)(diskOrdinal + 1)];
            [launchers addObject:@{
                VICELauncherTitleKey:            launcherTitle,
                VICELauncherDiskRelativePathKey: [subdir stringByAppendingPathComponent:
                                                  src.lastPathComponent],
                VICELauncherIsDefaultKey:        @(isDefault)
            }];
        } else if ([subdir isEqualToString:VICEGameboxCartridgesFolderName] && launchers.count == 0) {
            // First cartridge becomes the default launcher when there are no disks.
            [launchers addObject:@{
                VICELauncherTitleKey:                  destName,
                VICELauncherCartridgeRelativePathKey:  [subdir stringByAppendingPathComponent:
                                                        src.lastPathComponent],
                VICELauncherIsDefaultKey:              @YES
            }];
        } else if ([subdir isEqualToString:VICEGameboxProgramsFolderName] && launchers.count == 0) {
            // .prg / .p00 becomes the default launcher when there are no disks or cartridges.
            [launchers addObject:@{
                VICELauncherTitleKey:                 destName,
                VICELauncherProgramRelativePathKey:   [subdir stringByAppendingPathComponent:
                                                       src.lastPathComponent],
                VICELauncherIsDefaultKey:             @YES
            }];
        }
    }
    if (launchers.count) box.launchers = launchers;
    [box saveGameInfo:nil];

    _gamebox = box;

    // Transition to completion page
    [self _showCompletionPage];
}

- (void)_showCompletionPage {
    NSString *importingTitle =
        [NSString stringWithFormat:@"Importing %@", _gamebox.gameName ?: @"Game"];
    [self.window setTitle:importingTitle];
    _nameField.stringValue = _gamebox.gameName ?: @"";
    _artWell.image = nil;
    [_artWell setNeedsDisplay:YES];

    _dropPage.hidden        = YES;
    _completionPage.hidden  = NO;
    _showInFinderBtn.hidden = NO;
    _launchBtn.hidden       = NO;
}

// MARK: T64 → D64 conversion

// Converts a T64 tape archive to a D64 disk image using the bundled c1541 tool.
// Returns a temporary D64 URL on success, or nil if c1541 is unavailable or fails
// (in which case the caller should fall back to importing the T64 as a tape).
- (nullable NSURL *)_convertT64ToD64AtURL:(NSURL *)t64URL destName:(NSString *)name {
    NSURL *c1541 = c1541BinaryURL();
    if (!c1541) return nil;

    // CBM disk names are max 16 characters.
    NSString *diskName = name.length > 16 ? [name substringToIndex:16] : name;
    NSString *formatArg = [diskName stringByAppendingString:@",01"];

    NSString *stem  = t64URL.lastPathComponent.stringByDeletingPathExtension;
    NSURL *tmpDir   = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
    NSURL *d64URL   = [tmpDir URLByAppendingPathComponent:
                       [stem stringByAppendingPathExtension:@"d64"]];

    [[NSFileManager defaultManager] removeItemAtURL:d64URL error:nil];

    NSTask *task = [[NSTask alloc] init];
    task.executableURL = c1541;
    task.arguments = @[
        @"-format", formatArg, @"d64", d64URL.path,
        @"-tape",   t64URL.path
    ];
    // Suppress c1541 stdout/stderr so it doesn't bleed into the app's console.
    task.standardOutput = [NSPipe pipe];
    task.standardError  = [NSPipe pipe];

    NSError *err = nil;
    if (![task launchAndReturnError:&err]) return nil;
    [task waitUntilExit];

    if (task.terminationStatus != 0) return nil;
    if (![[NSFileManager defaultManager] fileExistsAtPath:d64URL.path]) return nil;
    return d64URL;
}

// MARK: Cover-art save

- (void)_saveArtImage:(NSImage *)img {
    if (!_gamebox) return;
    NSURL *dest = [_gamebox.bundleURL URLByAppendingPathComponent:VICEGameboxCoverArtFileName];
    // Save as PNG
    CGImageRef cg = [img CGImageForProposedRect:nil context:nil hints:nil];
    if (!cg) return;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:cg];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    [png writeToURL:dest atomically:YES];
    [[NSWorkspace sharedWorkspace] setIcon:img forFile:_gamebox.bundleURL.path options:0];
}

// MARK: Bottom-bar actions

- (void)_nameFieldChanged:(NSTextField *)field {
    NSString *newName = [field.stringValue stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!newName.length || !_gamebox) return;

    // Rename the .vixer bundle folder on disk to match the user-typed name.
    NSURL *oldURL = _gamebox.bundleURL;
    NSURL *parent = oldURL.URLByDeletingLastPathComponent;
    NSURL *newURL = [parent URLByAppendingPathComponent:
                     [newName stringByAppendingPathExtension:@"vixer"]
                                           isDirectory:YES];

    if (![newURL isEqual:oldURL]) {
        NSFileManager *fm = [NSFileManager defaultManager];
        // Ensure the destination name is unique (skip if it's our own current bundle)
        NSString *finalName = newName;
        NSUInteger sfx = 2;
        while ([fm fileExistsAtPath:newURL.path]) {
            finalName = [NSString stringWithFormat:@"%@ %lu", newName, (unsigned long)sfx++];
            newURL = [parent URLByAppendingPathComponent:
                      [finalName stringByAppendingPathExtension:@"vixer"]
                                            isDirectory:YES];
        }
        NSError *err = nil;
        if ([fm moveItemAtURL:oldURL toURL:newURL error:&err]) {
            // NSBundle caches its internal path; reload from the new URL.
            _gamebox = [VICEGamebox gameboxWithURL:newURL];
        }
    }

    _gamebox.gameName = newName;
    [_gamebox saveGameInfo:nil];
    [self.window setTitle:[NSString stringWithFormat:@"Importing %@", newName]];
}

- (IBAction)_showInFinder:(id)sender {
    if (_gamebox)
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:
         @[_gamebox.bundleURL]];
}

- (IBAction)_closeImport:(id)sender {
    [self.window orderOut:nil];
}

- (IBAction)_launchGame:(id)sender {
    if (!_gamebox) return;
    NSURL *url = _gamebox.bundleURL;
    [self.window orderOut:nil];
    [[NSDocumentController sharedDocumentController]
        openDocumentWithContentsOfURL:url
                              display:YES
                    completionHandler:^(NSDocument *doc, BOOL wasOpen, NSError *err) {
        if (err) [NSApp presentError:err];
    }];
}

@end
