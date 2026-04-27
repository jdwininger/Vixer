/**
 * VICEWindowController.m
 */

#import "VICEWindowController.h"
#import "VICEMetalView.h"
#import "VICEInputController.h"
#import "VICESession.h"
#import "VICEEmulator.h"
#import "VICEGamebox.h"
#import "VICEInspectorController.h"
#import "VICELibraryPopoverController.h"
#import "VICEDocumentsPopoverController.h"

// Number of drive LEDs shown in the status bar (drives 8–11).
static const NSUInteger kDriveLEDCount    = 4;
static const CGFloat    kDriveLEDSize     = 9.0;
static const CGFloat    kDriveLEDSpacing  = 5.0;

static NSString * const kToolbarID              = @"VICEWindowToolbar";
static NSString * const kToolbarItemMenu        = @"VICEToolbarMenu";
static NSString * const kToolbarItemLibrary     = @"VICEToolbarLibrary";
static NSString * const kToolbarItemDocuments   = @"VICEToolbarDocuments";
static NSString * const kToolbarItemPause       = @"VICEToolbarPause";
static NSString * const kToolbarItemPlay        = @"VICEToolbarPlay";
static NSString * const kToolbarItemWarp        = @"VICEToolbarWarp";
static NSString * const kToolbarItemVolume      = @"VICEToolbarVolume";
static NSString * const kToolbarItemInspector   = @"VICEToolbarInspector";

@interface VICEWindowController () <NSToolbarDelegate, NSToolbarItemValidation>
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSArray<NSView *> *driveLEDs;  // 4 coloured circles
@property (nonatomic, strong) NSSegmentedControl *portSegment;
@property (nonatomic, strong) VICELibraryPopoverController *libraryPopover;
@property (nonatomic, strong) VICEDocumentsPopoverController *documentsPopover;
@end

// ---------------------------------------------------------------------------
// Hover-highlight wrapper for status bar segment controls
// ---------------------------------------------------------------------------
@interface VICEHoverWrap : NSView
- (instancetype)initWithControl:(NSView *)control;
@end

@implementation VICEHoverWrap {
    NSTrackingArea *_ta;
    BOOL _hovered;
}
- (instancetype)initWithControl:(NSView *)control {
    self = [super initWithFrame:NSInsetRect(control.frame, -4, -3)];
    if (!self) return nil;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 6.0;
    // Re-centre control inside the expanded frame
    control.frame = NSMakeRect(4, 3, control.frame.size.width, control.frame.size.height);
    [self addSubview:control];
    return self;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_ta) [self removeTrackingArea:_ta];
    _ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                       options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow)
                                         owner:self userInfo:nil];
    [self addTrackingArea:_ta];
}
- (void)mouseEntered:(NSEvent *)e { _hovered = YES;  [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)e  { _hovered = NO;   [self setNeedsDisplay:YES]; }
- (void)drawRect:(NSRect)r {
    if (_hovered) {
        [[NSColor colorWithWhite:1.0 alpha:0.10] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:6 yRadius:6] fill];
    }
}
@end

// C64 PAL canvas dimensions (VICE x64sc default)
static const CGFloat kC64Width  = 384.0;
static const CGFloat kC64Height = 272.0;
static const CGFloat kStatusBarHeight = 36.0;


@implementation VICEWindowController {
    BOOL _hasAutoSized;
}

- (instancetype)init
{
    // Build the window programmatically — no XIB needed.
    // Open at 2× the PAL canvas (384×272), filling the metal view exactly.
    NSRect contentRect = NSMakeRect(0, 0,
                                    kC64Width  * 2.0,
                                    kC64Height * 2.0 + kStatusBarHeight);

    NSWindow *win = [[NSWindow alloc]
                     initWithContentRect:contentRect
                               styleMask:(NSWindowStyleMaskTitled        |
                                          NSWindowStyleMaskClosable      |
                                          NSWindowStyleMaskMiniaturizable|
                                          NSWindowStyleMaskResizable)
                                 backing:NSBackingStoreBuffered
                                   defer:NO];   // defer:NO so contentView has real bounds
    win.title = @"Vixer";
    win.titlebarAppearsTransparent = YES;
    win.minSize = NSMakeSize(kC64Width, kC64Height + kStatusBarHeight);
    win.backgroundColor = [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0];
    win.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];

    self = [super initWithWindow:win];
    if (!self) return nil;

    // initWithWindow: does NOT call windowDidLoad, so build the content views now.
    [self _setupContentViews];

    // Toolbar with controls + inspector toggle
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:kToolbarID];
    toolbar.delegate = self;
    toolbar.allowsUserCustomization = NO;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    win.toolbar = toolbar;

    [win center];
    return self;
}

- (void)_setupContentViews
{
    NSWindow *win = self.window;
    NSSize contentSize = win.contentView.bounds.size;

    // Metal rendering view fills the upper portion
    NSRect metalRect = NSMakeRect(0, kStatusBarHeight,
                                  contentSize.width,
                                  contentSize.height - kStatusBarHeight);
    _renderingView = [[VICEMetalView alloc] initWithFrame:metalRect];
    _renderingView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [win.contentView addSubview:_renderingView];

    // Status bar at the bottom — slightly darker C64 blue
    NSRect statusRect = NSMakeRect(0, 0, contentSize.width, kStatusBarHeight);
    NSView *statusBar = [[NSView alloc] initWithFrame:statusRect];
    statusBar.autoresizingMask = NSViewWidthSizable;
    statusBar.wantsLayer = YES;
    statusBar.layer.backgroundColor = [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0].CGColor;
    statusBar.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [win.contentView addSubview:statusBar];

    // ---- Breakout controls (left side) — native segmented controls ----
    NSImageSymbolConfiguration *segCfg = [NSImageSymbolConfiguration
        configurationWithPointSize:12.0 weight:NSFontWeightRegular];
    const CGFloat segH = 22.0;
    const CGFloat segY = (kStatusBarHeight - segH) * 0.5;
    CGFloat segX = 10.0;

    // Reset group: soft reset | hard reset  (momentary — fires on each press)
    NSSegmentedControl *resetSeg = [NSSegmentedControl
        segmentedControlWithImages:@[
            [[NSImage imageWithSystemSymbolName:@"arrow.counterclockwise"
               accessibilityDescription:@"Soft Reset"] imageWithSymbolConfiguration:segCfg],
            [[NSImage imageWithSystemSymbolName:@"power"
               accessibilityDescription:@"Hard Reset"] imageWithSymbolConfiguration:segCfg]
        ]
        trackingMode:NSSegmentSwitchTrackingMomentary
              target:self
              action:@selector(_resetSegmentChanged:)];
    resetSeg.segmentStyle = NSSegmentStyleRounded;
    resetSeg.frame        = NSMakeRect(segX, segY, 60, segH);
    resetSeg.toolTip      = @"Soft reset | Hard reset";
    VICEHoverWrap *resetWrap = [[VICEHoverWrap alloc] initWithControl:resetSeg];
    resetWrap.frame = NSMakeRect(segX - 4, segY - 3, 60 + 8, segH + 6);
    [statusBar addSubview:resetWrap];
    segX += 60 + 8;

    // Snapshot group: quick save | quick load  (momentary)
    NSSegmentedControl *snapSeg = [NSSegmentedControl
        segmentedControlWithImages:@[
            [[NSImage imageWithSystemSymbolName:@"square.and.arrow.down"
               accessibilityDescription:@"Quick Save"] imageWithSymbolConfiguration:segCfg],
            [[NSImage imageWithSystemSymbolName:@"square.and.arrow.up"
               accessibilityDescription:@"Quick Load"] imageWithSymbolConfiguration:segCfg]
        ]
        trackingMode:NSSegmentSwitchTrackingMomentary
              target:self
              action:@selector(_snapshotSegmentChanged:)];
    snapSeg.segmentStyle = NSSegmentStyleRounded;
    snapSeg.frame        = NSMakeRect(segX, segY, 60, segH);
    snapSeg.toolTip      = @"Quick save | Quick load";
    VICEHoverWrap *snapWrap = [[VICEHoverWrap alloc] initWithControl:snapSeg];
    snapWrap.frame = NSMakeRect(segX - 4, segY - 3, 60 + 8, segH + 6);
    [statusBar addSubview:snapWrap];
    segX += 60 + 8;

    // Port selector: P1 | P2  (sticky toggle)
    _portSegment = [NSSegmentedControl
        segmentedControlWithLabels:@[@"P1", @"P2"]
                      trackingMode:NSSegmentSwitchTrackingSelectOne
                            target:self
                            action:@selector(_portSegmentChanged:)];
    _portSegment.segmentStyle = NSSegmentStyleRounded;
    _portSegment.frame        = NSMakeRect(segX, segY, 72, segH);
    _portSegment.toolTip      = @"Gamepad joystick port";
    [_portSegment setSelectedSegment:1];  // port 2 by default
    VICEHoverWrap *portWrap = [[VICEHoverWrap alloc] initWithControl:_portSegment];
    portWrap.frame = NSMakeRect(segX - 4, segY - 3, 72 + 8, segH + 6);
    [statusBar addSubview:portWrap];
    segX += 72 + 10;

    CGFloat buttonsEndX = segX;

    // Drive LEDs — 4 small circles on the right side of the status bar
    NSMutableArray<NSView *> *leds = [NSMutableArray arrayWithCapacity:kDriveLEDCount];
    CGFloat totalLEDWidth = kDriveLEDCount * kDriveLEDSize + (kDriveLEDCount - 1) * kDriveLEDSpacing;
    CGFloat ledX = contentSize.width - totalLEDWidth - 8.0;
    CGFloat ledY = (kStatusBarHeight - kDriveLEDSize) * 0.5;
    for (NSUInteger i = 0; i < kDriveLEDCount; i++) {
        NSView *led = [[NSView alloc] initWithFrame:NSMakeRect(ledX, ledY, kDriveLEDSize, kDriveLEDSize)];
        led.wantsLayer = YES;
        led.layer.cornerRadius = kDriveLEDSize * 0.5;
        led.layer.backgroundColor = [NSColor colorWithSRGBRed:0.290 green:0.235 blue:0.180 alpha:1.0].CGColor;
        led.autoresizingMask = NSViewMinXMargin;
        [statusBar addSubview:led];
        [leds addObject:led];
        ledX += kDriveLEDSize + kDriveLEDSpacing;
    }
    _driveLEDs = [leds copy];

    // Status label — between buttons and LEDs, shows VICE status text
    CGFloat labelH = 16.0;
    CGFloat labelY = (kStatusBarHeight - labelH) * 0.5;
    CGFloat labelWidth = contentSize.width - totalLEDWidth - 24.0 - buttonsEndX;
    _statusLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(buttonsEndX, labelY, labelWidth, labelH)];
    _statusLabel.bezeled          = NO;
    _statusLabel.drawsBackground  = NO;
    _statusLabel.editable         = NO;
    _statusLabel.selectable       = NO;
    _statusLabel.textColor        = [NSColor colorWithSRGBRed:0.780 green:0.700 blue:0.578 alpha:1.0];
    _statusLabel.font             = [NSFont monospacedSystemFontOfSize:11.0
                                                                weight:NSFontWeightRegular];
    _statusLabel.autoresizingMask = NSViewWidthSizable;
    _statusLabel.stringValue      = @"";
    [statusBar addSubview:_statusLabel];

    // Input controller — document not yet set, wired later in makeWindowControllers
    _inputController = [[VICEInputController alloc] initWithView:_renderingView];
}

// -------------------------------------------------------------------------
// Window loading (never fires for initWithWindow:, kept for completeness)
// -------------------------------------------------------------------------

- (void)windowDidLoad
{
}

// -------------------------------------------------------------------------
// Frame delivery (any thread)
// -------------------------------------------------------------------------

- (void)didRenderFrame:(const uint8_t *)bytes
                 width:(NSUInteger)width
                height:(NSUInteger)height
{
    [_renderingView updateWithRGBABytes:bytes width:width height:height];

    // On the very first real frame, resize the window so the metal area
    // exactly matches the emulator output — no black bars, no letterboxing.
    if (!_hasAutoSized && width > 0 && height > 0) {
        _hasAutoSized = YES;
        NSUInteger fw = width, fh = height;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSWindow *win = self.window;
            if (!win) return;
            // 2x native size + status bar (no toolbar compensation needed;
            // toolbar is above the content rect, not overlapping it)
            NSSize cs = NSMakeSize((CGFloat)fw * 2.0,
                                   (CGFloat)fh * 2.0 + kStatusBarHeight);
            NSRect fr = [win frameRectForContentRect:NSMakeRect(0, 0, cs.width, cs.height)];
            // Keep top-left corner in place
            fr.origin = NSMakePoint(win.frame.origin.x,
                                    NSMaxY(win.frame) - fr.size.height);
            [win setFrame:fr display:YES animate:NO];
        });
    }
}

// -------------------------------------------------------------------------
// Status text (main thread)
// -------------------------------------------------------------------------

- (void)displayStatusText:(NSString *)text
{
    NSAssert([NSThread isMainThread], @"displayStatusText: must be called from the main thread");
    _statusLabel.stringValue = text ?: @"";
}

// -------------------------------------------------------------------------
// Drive LED update (main thread)
// -------------------------------------------------------------------------

- (void)updateDriveState:(NSUInteger)state ledColors:(nullable NSArray<NSNumber *> *)ledColors
{
    NSAssert([NSThread isMainThread], @"updateDriveState:ledColors: must be called from the main thread");

    for (NSUInteger i = 0; i < kDriveLEDCount; i++) {
        NSView *led = _driveLEDs[i];
        BOOL driveEnabled = (state >> i) & 1;

        CGColorRef color;
        if (!driveEnabled) {
            // Drive not enabled — dark indicator
            color = [NSColor colorWithCalibratedWhite:0.25 alpha:1.0].CGColor;
        } else {
            NSUInteger ledCode = (i < ledColors.count) ? [ledColors[i] unsignedIntegerValue] : 0;
            if (ledCode == 0) {
                // Drive enabled but idle — dim green
                color = [NSColor colorWithCalibratedRed:0.1 green:0.4 blue:0.1 alpha:1.0].CGColor;
            } else {
                // Drive active — bright green
                color = [NSColor colorWithCalibratedRed:0.1 green:0.9 blue:0.2 alpha:1.0].CGColor;
            }
        }
        led.layer.backgroundColor = color;
    }
}

// -------------------------------------------------------------------------
// Window delegate
// -------------------------------------------------------------------------

- (void)windowWillClose:(NSNotification *)notification
{
    VICESession *session = (VICESession *)self.document;
    [session.emulator stop];
}

// -------------------------------------------------------------------------
// Session wiring (called from makeWindowControllers)
// -------------------------------------------------------------------------

- (void)wireSession:(VICESession *)session
{
    _inputController.session = session;

    // Update the window title to reflect the gamebox name
    NSString *name = session.gamebox.gameName ?: session.displayName;
    if (name.length) self.window.title = name;
}

- (void)loadGameboxURL:(NSURL *)url
{
    // Detach THIS window controller from the current session BEFORE closing it.
    // If we don't, NSDocument.close removes all its window controllers and
    // closes their windows — taking our emulation window with it.
    VICESession *oldSession = (VICESession *)self.document;
    if (oldSession) {
        [oldSession removeWindowController:self];  // unlinks self.document too
        [oldSession close];                        // now safe — our window isn't in its list
    }

    // Build the new session directly — bypassing makeWindowControllers so we
    // reuse this window controller instead of creating a fresh window.
    NSError *err = nil;
    VICESession *session = [[VICESession alloc] initWithContentsOfURL:url
                                                               ofType:@"com.vixer.gamebox"
                                                                error:&err];
    if (!session || err) {
        if (err) [NSApp presentError:err];
        return;
    }

    // Register with the document controller so the app tracks it.
    [[NSDocumentController sharedDocumentController] addDocument:session];

    // Wire this window controller to the new session (sets the document pointer).
    [session addWindowController:self];
    [self wireSession:session];

    // Bind inspector
    [VICEInspectorController sharedController].representedSession = session;

    // Begin emulation
    [session startEmulation];
}

// -------------------------------------------------------------------------
// Breakout bar actions
// -------------------------------------------------------------------------

- (IBAction)softReset:(id)sender {
    (void)sender;
    VICESession *session = (VICESession *)self.document;
    [session.emulator softReset];
}

- (IBAction)hardReset:(id)sender {
    (void)sender;
    VICESession *session = (VICESession *)self.document;
    [session.emulator hardReset];
}

- (NSURL *)_quickSaveURL {
    VICESession *session = (VICESession *)self.document;
    VICEGamebox *gamebox = session.gamebox;
    if (gamebox) {
        return [gamebox.snapshotsFolderURL URLByAppendingPathComponent:@"quicksave.vsf"];
    }
    return [NSURL fileURLWithPath:@"/tmp/vixer_quicksave.vsf"];
}

- (IBAction)quickSave:(id)sender {
    (void)sender;
    VICESession *session = (VICESession *)self.document;
    if (!session.emulator) return;
    NSURL *url = [self _quickSaveURL];
    NSError *err = nil;
    if (![session.emulator saveSnapshotToURL:url error:&err]) {
        [[NSAlert alertWithError:err] runModal];
    }
}

- (IBAction)quickLoad:(id)sender {
    (void)sender;
    VICESession *session = (VICESession *)self.document;
    if (!session.emulator) return;
    NSURL *url = [self _quickSaveURL];
    if (![[NSFileManager defaultManager] fileExistsAtPath:url.path]) return;
    NSError *err = nil;
    if (![session.emulator loadSnapshotFromURL:url error:&err]) {
        [[NSAlert alertWithError:err] runModal];
    }
}

- (IBAction)_resetSegmentChanged:(NSSegmentedControl *)sender {
    if (sender.selectedSegment == 0) [self softReset:nil];
    else                             [self hardReset:nil];
}

- (IBAction)_snapshotSegmentChanged:(NSSegmentedControl *)sender {
    if (sender.selectedSegment == 0) [self quickSave:nil];
    else                             [self quickLoad:nil];
}

- (IBAction)_portSegmentChanged:(NSSegmentedControl *)sender {
    VICEJoystickPort port = (sender.selectedSegment == 0) ? VICEJoystickPort1 : VICEJoystickPort2;
    _inputController.gamepadJoystickPort = port;
}

// -------------------------------------------------------------------------
// Toolbar actions
// -------------------------------------------------------------------------

- (IBAction)openLibrary:(id)sender {
    if (!self.libraryPopover) {
        self.libraryPopover = [[VICELibraryPopoverController alloc] init];
    }
    // Close the documents drawer if open, then toggle the library
    [self.documentsPopover close];
    [self.libraryPopover toggleForWindow:self.window];
}

- (IBAction)openDocuments:(id)sender {
    if (!self.documentsPopover) {
        self.documentsPopover = [[VICEDocumentsPopoverController alloc] init];
    }
    // Close the library drawer if open, then toggle the documents drawer
    [self.libraryPopover close];
    VICESession *session = (VICESession *)self.document;
    [self.documentsPopover toggleForWindow:self.window gamebox:session.gamebox];
}

- (IBAction)pauseEmulation:(id)sender {
    (void)sender;
    VICESession *session = (VICESession *)self.document;
    if (!session.emulator.isPaused) [session.emulator togglePause];
}

- (IBAction)resumeEmulation:(id)sender {
    (void)sender;
    VICESession *session = (VICESession *)self.document;
    if (session.emulator.isPaused) [session.emulator togglePause];
}

- (IBAction)toggleWarp:(id)sender {
    (void)sender;
    VICESession *session = (VICESession *)self.document;
    session.emulator.warpEnabled = !session.emulator.isWarpEnabled;
}

- (IBAction)changeVolume:(NSSlider *)sender {
    VICESession *session = (VICESession *)self.document;
    [session.emulator setIntResource:@"SoundVolume" value:(int)sender.doubleValue];
}

- (IBAction)takeScreenshot:(id)sender {
    (void)sender;
    NSData *pngData = [_renderingView captureScreenshotPNGData];
    if (!pngData) {
        NSBeep();
        return;
    }
    NSSavePanel *sp = [NSSavePanel savePanel];
    sp.allowedFileTypes = @[@"png"];  // NOLINT: allowedContentTypes requires macOS 12+ import
    sp.nameFieldStringValue = @"C64 Screenshot.png";
    [sp beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK || !sp.URL) return;
        NSError *err = nil;
        [pngData writeToURL:sp.URL options:NSDataWritingAtomic error:&err];
        if (err) {
            [[NSAlert alertWithError:err] runModal];
        }
    }];
}

// -------------------------------------------------------------------------
// Inspector toggle
// -------------------------------------------------------------------------

- (IBAction)toggleInspector:(id)sender {
    (void)sender;
    [VICEInspectorController toggleInspector];
}

// -------------------------------------------------------------------------
// NSToolbarDelegate
// -------------------------------------------------------------------------

- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[
        kToolbarItemLibrary,
        kToolbarItemDocuments,
        NSToolbarFlexibleSpaceItemIdentifier,
        kToolbarItemPause,
        kToolbarItemPlay,
        kToolbarItemWarp,
        NSToolbarFlexibleSpaceItemIdentifier,
        kToolbarItemVolume,
        kToolbarItemInspector,
    ];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

- (BOOL)validateToolbarItem:(NSToolbarItem *)item {
    VICESession *session = (VICESession *)self.document;
    VICEEmulator *emulator = session.emulator;
    NSString *ident = item.itemIdentifier;

    if ([ident isEqualToString:kToolbarItemPause]) {
        return emulator != nil && !emulator.isPaused;
    }
    if ([ident isEqualToString:kToolbarItemPlay]) {
        return emulator != nil && emulator.isPaused;
    }
    if ([ident isEqualToString:kToolbarItemWarp]) {
        if (emulator.isWarpEnabled) {
            NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration
                configurationWithPointSize:16.0 weight:NSFontWeightBold];
            item.image = [[NSImage imageWithSystemSymbolName:@"forward.fill"
                                    accessibilityDescription:@"Warp On"]
                          imageWithSymbolConfiguration:cfg];
        } else {
            NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration
                configurationWithPointSize:16.0 weight:NSFontWeightRegular];
            item.image = [[NSImage imageWithSystemSymbolName:@"forward.fill"
                                    accessibilityDescription:@"Warp"]
                          imageWithSymbolConfiguration:cfg];
        }
        return emulator != nil;
    }
    if ([ident isEqualToString:kToolbarItemVolume]) {
        return emulator != nil;
    }
    return YES;
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSString *)itemIdentifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar; (void)flag;

    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration
        configurationWithPointSize:16.0 weight:NSFontWeightRegular];

    if ([itemIdentifier isEqualToString:kToolbarItemLibrary]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
        item.label   = @"";
        item.toolTip = @"Open game\u2026";
        item.target  = self;
        item.action  = @selector(openLibrary:);
        item.image = [[NSImage imageWithSystemSymbolName:@"books.vertical.fill"
                                accessibilityDescription:@"Library"]
                      imageWithSymbolConfiguration:cfg];
        return item;
    }
    if ([itemIdentifier isEqualToString:kToolbarItemDocuments]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
        item.label   = @"";
        item.toolTip = @"Game documents\u2026";
        item.target  = self;
        item.action  = @selector(openDocuments:);
        item.image = [[NSImage imageWithSystemSymbolName:@"doc.on.doc"
                                accessibilityDescription:@"Documents"]
                      imageWithSymbolConfiguration:cfg];
        return item;
    }
    if ([itemIdentifier isEqualToString:kToolbarItemPause]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
        item.label   = @"";
        item.toolTip = @"Pause";
        item.target  = self;
        item.action  = @selector(pauseEmulation:);
        item.image = [[NSImage imageWithSystemSymbolName:@"pause.fill"
                                accessibilityDescription:@"Pause"]
                      imageWithSymbolConfiguration:cfg];
        return item;
    }
    if ([itemIdentifier isEqualToString:kToolbarItemPlay]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
        item.label   = @"";
        item.toolTip = @"Resume";
        item.target  = self;
        item.action  = @selector(resumeEmulation:);
        item.image = [[NSImage imageWithSystemSymbolName:@"play.fill"
                                accessibilityDescription:@"Play"]
                      imageWithSymbolConfiguration:cfg];
        return item;
    }
    if ([itemIdentifier isEqualToString:kToolbarItemWarp]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
        item.label   = @"";
        item.toolTip = @"Warp \u2014 run at maximum speed";
        item.target  = self;
        item.action  = @selector(toggleWarp:);
        item.image = [[NSImage imageWithSystemSymbolName:@"forward.fill"
                                accessibilityDescription:@"Warp"]
                      imageWithSymbolConfiguration:cfg];
        return item;
    }
    if ([itemIdentifier isEqualToString:kToolbarItemVolume]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
        item.label   = @"Volume";
        item.toolTip = @"Volume";

        // Container: [speaker.fill] [slider] [speaker.wave.3.fill]
        NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 148, 18)];

        NSImageSymbolConfiguration *icnCfg = [NSImageSymbolConfiguration
            configurationWithPointSize:12.0 weight:NSFontWeightRegular];

        NSImageView *leftIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 1, 16, 16)];
        leftIcon.image = [[NSImage imageWithSystemSymbolName:@"speaker.fill"
                                    accessibilityDescription:@"Quiet"]
                          imageWithSymbolConfiguration:icnCfg];
        leftIcon.imageScaling = NSImageScaleProportionallyUpOrDown;
        [container addSubview:leftIcon];

        NSSlider *slider = [[NSSlider alloc] initWithFrame:NSMakeRect(22, 0, 104, 18)];
        slider.sliderType = NSSliderTypeLinear;
        slider.minValue   = 0;
        slider.maxValue   = 100;
        slider.doubleValue = 100;
        slider.target = self;
        slider.action = @selector(changeVolume:);
        [container addSubview:slider];

        NSImageView *rightIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(132, 1, 16, 16)];
        rightIcon.image = [[NSImage imageWithSystemSymbolName:@"speaker.wave.3.fill"
                                     accessibilityDescription:@"Loud"]
                           imageWithSymbolConfiguration:icnCfg];
        rightIcon.imageScaling = NSImageScaleProportionallyUpOrDown;
        [container addSubview:rightIcon];

        item.view = container;
        return item;
    }
    if ([itemIdentifier isEqualToString:kToolbarItemInspector]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
        item.label   = @"";
        item.toolTip = @"Inspector";
        item.target  = self;
        item.action  = @selector(toggleInspector:);
        item.image = [[NSImage imageWithSystemSymbolName:@"magnifyingglass"
                                accessibilityDescription:@"Inspector"]
                      imageWithSymbolConfiguration:cfg];
        return item;
    }
    return nil;
}

@end
