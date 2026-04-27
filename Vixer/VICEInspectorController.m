/**
 * VICEInspectorController.m
 *
 * Boxer-style floating inspector panel for Vixer.
 * Built entirely in code — no XIB required.
 *
 * Layout (content-view coordinates, origin at bottom-left):
 *
 *   ┌─────────────────────────────┐  ← title bar (system-drawn)
 *   │  Gamebox  CPU  Joystick  Drives │  ← tab bar (kTabBarHeight)
 *   ├─────────────────────────────┤  ← separator (1 pt)
 *   │                             │
 *   │        content pane         │  ← kContentHeight
 *   │                             │
 *   └─────────────────────────────┘
 */

#import "VICEInspectorController.h"
#import "VICESession.h"
#import "VICEGamebox.h"
#import "VICEDisk.h"
#import "VICEInputController.h"
#import "VICEWindowController.h"
#import "VICEEmulator.h"
#import "VICEMetalView.h"
#import <GameController/GameController.h>

// ---------------------------------------------------------------------------
// UserDefaults keys (mirror VICEPreferencesController / VICESession)
// ---------------------------------------------------------------------------
static NSString * const kPrefsUseNTSC      = @"VICEPrefsUseNTSC";
static NSString * const kPrefsSIDModel     = @"VICEPrefsSIDModel";
static NSString * const kPrefsTrueDrive    = @"VICEPrefsTrueDriveEmulation";
static NSString * const kPrefsWarpStartup  = @"VICEPrefsWarpOnStartup";

// ---------------------------------------------------------------------------
// CPU speed slider discrete stops (index 0-4 maps to these percentages)
// ---------------------------------------------------------------------------
static const NSInteger kSpeedStops[]     = {10, 50, 100, 200, 500};
static const NSUInteger kSpeedStopCount  = 5;
static const NSUInteger kSpeedDefaultIdx = 2;  // 100%

// ---------------------------------------------------------------------------
// Dimensions
// ---------------------------------------------------------------------------
static const CGFloat kPanelWidth      = 316.0;
static const CGFloat kTabBarHeight    =  76.0;
static const CGFloat kContentHeight   = 430.0;   // viewport height (all panes except CPU)
static const CGFloat kCPUPaneContentH = 660.0;   // CPU pane content scrolls; taller than viewport
static const CGFloat kPad             =  16.0;

// ---------------------------------------------------------------------------
// Tab indices
// ---------------------------------------------------------------------------
typedef NS_ENUM(NSInteger, VICEInspectorTab) {
    VICEInspectorTabGamebox  = 0,
    VICEInspectorTabCPU      = 1,
    VICEInspectorTabJoystick = 2,
    VICEInspectorTabDrives   = 3,
    VICEInspectorTabVideo    = 4,
};

// ---------------------------------------------------------------------------
// Cover-art image well — accepts dropped image files
// ---------------------------------------------------------------------------

@interface VICECoverArtWell : NSImageView
@property (nonatomic, copy) void (^imageDropped)(NSImage *image);
@end

@implementation VICECoverArtWell

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.imageScaling = NSImageScaleProportionallyUpOrDown;
        self.imageAlignment = NSImageAlignCenter;
        self.editable = YES;
        self.animates = NO;
        [self registerForDraggedTypes:@[NSPasteboardTypeTIFF, NSPasteboardTypePNG,
                                        (NSString *)kUTTypeFileURL]];
    }
    return self;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    return NSDragOperationCopy;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = sender.draggingPasteboard;

    // Try image data first
    NSImage *img = [[NSImage alloc] initWithPasteboard:pb];
    if (!img) {
        // Try file URL
        NSURL *url = [NSURL URLFromPasteboard:pb];
        if (url) img = [[NSImage alloc] initWithContentsOfURL:url];
    }
    if (!img) return NO;

    self.image = img;
    if (self.imageDropped) self.imageDropped(img);
    return YES;
}

@end


// ---------------------------------------------------------------------------
// Drives table data source / delegate helper
// ---------------------------------------------------------------------------

@interface VICEDriveRow : NSObject
@property NSUInteger unit;       // 8–11
@property NSString *name;
@property NSString *subtitle;
@end
@implementation VICEDriveRow
@end


// ---------------------------------------------------------------------------
// Private interface
// ---------------------------------------------------------------------------

@interface VICEInspectorController ()
    <NSTableViewDataSource, NSTableViewDelegate, NSDraggingDestination>

// Tab cells (custom views — NSButton bezel overrides icon size)
@property (nonatomic, strong) NSArray<NSView *>       *tabCells;
@property (nonatomic, strong) NSArray<NSImageView *>  *tabIconViews;
@property (nonatomic, strong) NSArray<NSTextField *>  *tabLabelViews;
@property (nonatomic) VICEInspectorTab selectedTab;

// Panes (one per tab)
@property (nonatomic, strong) NSView *gameboxPane;
@property (nonatomic, strong) NSView *cpuPane;
@property (nonatomic, strong) NSView *joystickPane;
@property (nonatomic, strong) NSView *drivesPane;
@property (nonatomic, strong) NSView *contentContainer;  // swaps panes

// --- Gamebox pane controls ---
@property (nonatomic, strong) VICECoverArtWell *coverArtWell;
@property (nonatomic, strong) NSTextField      *coverArtPlaceholder;
@property (nonatomic, strong) NSPopUpButton    *launchPopup;
@property (nonatomic, strong) NSButton         *closeAfterExitCheckbox;

// --- CPU pane controls ---
@property (nonatomic, strong) NSSlider         *cpuSpeedSlider;
@property (nonatomic, strong) NSTextField      *cpuSpeedLabel;
@property (nonatomic, strong) NSPopUpButton    *tvStandardPopup;
// SID1
@property (nonatomic, strong) NSPopUpButton    *sid1ModelPopup;
// SID2
@property (nonatomic, strong) NSButton         *stereoSIDCheckbox;
@property (nonatomic, strong) NSPopUpButton    *sid2ModelPopup;
@property (nonatomic, strong) NSPopUpButton    *sid2AddressPopup;
// SID3
@property (nonatomic, strong) NSButton         *tripleSIDCheckbox;
@property (nonatomic, strong) NSPopUpButton    *sid3ModelPopup;
@property (nonatomic, strong) NSPopUpButton    *sid3AddressPopup;
// Other
@property (nonatomic, strong) NSButton         *trueDriveCheckbox;
@property (nonatomic, strong) NSButton         *warpCheckbox;
// Audio / REU extras (in scrolling CPU pane)
@property (nonatomic, strong) NSButton         *sidFilterCheckbox;
@property (nonatomic, strong) NSPopUpButton    *sidSamplingPopup;
@property (nonatomic, strong) NSButton         *reuCheckbox;
@property (nonatomic, strong) NSPopUpButton    *reuSizePopup;

// --- Joystick pane controls ---
@property (nonatomic, strong) NSPopUpButton    *gamepadPortPopup;
@property (nonatomic, strong) NSTextField      *gamepadStatusLabel;
@property (nonatomic, strong) NSTableView      *gamepadTable;
@property (nonatomic, strong) NSButton         *mouseJoystickCheckbox;
@property (nonatomic, strong) NSPopUpButton    *mousePortPopup;
@property (nonatomic, strong) NSButton         *autoFireCheckbox;
@property (nonatomic, strong) NSPopUpButton    *autoFireSpeedPopup;
// --- Joystick test indicators ---
@property (nonatomic, strong) NSTextField      *testCellUp;
@property (nonatomic, strong) NSTextField      *testCellDown;
@property (nonatomic, strong) NSTextField      *testCellLeft;
@property (nonatomic, strong) NSTextField      *testCellRight;
@property (nonatomic, strong) NSTextField      *testCellA;       // A = fire
@property (nonatomic, strong) NSTextField      *testCellB;       // B = joystick up
@property (nonatomic, strong) NSTextField      *testCellX;       // X button
@property (nonatomic, strong) NSTextField      *testCellY;       // Y = space bar
@property (nonatomic, strong) NSTextField      *testCellMenu;    // Start/Menu = Run/Stop
@property (nonatomic, strong) NSTextField      *testCellOptions; // Select/Options = Return

// --- Drives pane controls ---
@property (nonatomic, strong) NSTableView      *drivesTable;
@property (nonatomic, strong) NSButton         *removeDriveButton;
@property (nonatomic, strong) NSMutableArray<VICEDriveRow *> *driveRows;

// --- Video pane controls ---
@property (nonatomic, strong) NSView           *videoPane;
@property (nonatomic, strong) NSPopUpButton    *renderingStylePopup;
@property (nonatomic, strong) NSPopUpButton    *borderModePopup;

@end


// ---------------------------------------------------------------------------
// Blank D64 disk generation helpers
// ---------------------------------------------------------------------------

static NSUInteger d64SectorsPerTrack(NSUInteger track) {
    if (track <= 17) return 21;
    if (track <= 24) return 19;
    if (track <= 30) return 18;
    return 17; // tracks 31–35
}

static NSUInteger d64TrackOffset(NSUInteger track) {
    NSUInteger off = 0;
    for (NSUInteger t = 1; t < track; t++) off += d64SectorsPerTrack(t) * 256;
    return off;
}

// ---------------------------------------------------------------------------
// Implementation
// ---------------------------------------------------------------------------

@implementation VICEInspectorController

// ---------------------------------------------------------------------------
// Singleton
// ---------------------------------------------------------------------------

static VICEInspectorController *_sharedInstance;

+ (instancetype)sharedController {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        _sharedInstance = [[VICEInspectorController alloc] init];
    });
    return _sharedInstance;
}

+ (void)toggleInspector {
    VICEInspectorController *ctrl = [self sharedController];
    if (ctrl.window.visible) {
        [ctrl close];
    } else {
        [ctrl showWindow:nil];
    }
}

// ---------------------------------------------------------------------------
// Initialization
// ---------------------------------------------------------------------------

- (instancetype)init {
    CGFloat totalHeight = kTabBarHeight + 1.0 + kContentHeight;
    NSRect contentRect = NSMakeRect(0, 0, kPanelWidth, totalHeight);
    NSPanel *panel = [[NSPanel alloc]
                      initWithContentRect:contentRect
                                styleMask:(NSWindowStyleMaskTitled     |
                                           NSWindowStyleMaskClosable   |
                                           NSWindowStyleMaskUtilityWindow)
                                  backing:NSBackingStoreBuffered
                                    defer:NO];
    panel.title = @"Gamebox Inspector";
    panel.floatingPanel = YES;
    panel.becomesKeyOnlyIfNeeded = YES;
    panel.hidesOnDeactivate = NO;
    panel.minSize = contentRect.size;
    panel.maxSize = contentRect.size;
    panel.appearance      = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    panel.backgroundColor = [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0];

    self = [super initWithWindow:panel];
    if (!self) return nil;

    _driveRows = [NSMutableArray array];
    [self _buildUI];
    [panel center];
    return self;
}

// ---------------------------------------------------------------------------
// UI construction
// ---------------------------------------------------------------------------

- (void)_buildUI {
    NSView *root = self.window.contentView;
    CGFloat totalHeight = NSHeight(root.bounds);

    // --- Tab bar background --- dark brown, with local dark appearance so controls render light
    CGFloat tabY = totalHeight - kTabBarHeight;
    NSView *tabBar = [[NSView alloc] initWithFrame:NSMakeRect(0, tabY, kPanelWidth, kTabBarHeight)];
    tabBar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    tabBar.wantsLayer = YES;
    tabBar.layer.backgroundColor = [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0].CGColor;
    tabBar.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [root addSubview:tabBar];

    // --- Separator ---
    NSView *sep = [[NSView alloc] initWithFrame:NSMakeRect(0, tabY - 1, kPanelWidth, 1)];
    sep.wantsLayer = YES;
    sep.layer.backgroundColor = [NSColor colorWithSRGBRed:0.410 green:0.265 blue:0.153 alpha:1.0].CGColor;
    sep.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [root addSubview:sep];

    // --- Content container ---
    _contentContainer = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kPanelWidth, kContentHeight)];
    _contentContainer.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _contentContainer.wantsLayer = YES;
    _contentContainer.layer.backgroundColor = [NSColor colorWithSRGBRed:0.240 green:0.190 blue:0.140 alpha:1.0].CGColor;
    [root addSubview:_contentContainer];

    // --- Tab cells (custom views so icon size is not overridden by button bezel) ---
    NSArray *titles  = @[@"Gamebox", @"CPU", @"Input", @"Drives", @"Video"];
    NSArray *symbols = @[@"square.stack.3d.up.fill",
                         @"cpu",
                         @"gamecontroller.fill",
                         @"externaldrive.fill",
                         @"display"];

    const CGFloat iconPt  = 26.0;  // SF symbol point size
    const CGFloat iconH   = 30.0;  // rendered height
    const CGFloat labelH  = 13.0;
    const CGFloat gap     =  3.0;
    CGFloat totalH = iconH + gap + labelH;
    CGFloat iconBaseY  = (kTabBarHeight + totalH) / 2.0 - iconH;  // bottom of icon (flipped coords)
    CGFloat labelBaseY = iconBaseY - gap - labelH;

    NSMutableArray<NSView *>      *cells      = [NSMutableArray array];
    NSMutableArray<NSImageView *> *iconViews  = [NSMutableArray array];
    NSMutableArray<NSTextField *> *labelViews = [NSMutableArray array];

    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration
        configurationWithPointSize:iconPt weight:NSFontWeightRegular];

    CGFloat btnW = floor(kPanelWidth / (CGFloat)titles.count);
    for (NSInteger i = 0; i < (NSInteger)titles.count; i++) {
        NSView *cell = [[NSView alloc] initWithFrame:NSMakeRect(i * btnW, 0, btnW, kTabBarHeight)];

        NSImage *rawImg = [NSImage imageWithSystemSymbolName:symbols[i]
                                      accessibilityDescription:titles[i]];
        NSImageView *imgView = [[NSImageView alloc]
            initWithFrame:NSMakeRect((btnW - iconH) / 2.0, iconBaseY, iconH, iconH)];
        imgView.image = [rawImg imageWithSymbolConfiguration:cfg];
        imgView.imageScaling = NSImageScaleProportionallyUpOrDown;
        imgView.contentTintColor = [NSColor colorWithSRGBRed:0.620 green:0.535 blue:0.410 alpha:1.0];
        [cell addSubview:imgView];
        [iconViews addObject:imgView];

        NSTextField *lbl = [NSTextField labelWithString:titles[i]];
        lbl.font      = [NSFont systemFontOfSize:10.0 weight:NSFontWeightMedium];
        lbl.textColor = [NSColor colorWithSRGBRed:0.620 green:0.535 blue:0.410 alpha:1.0];
        lbl.alignment = NSTextAlignmentCenter;
        lbl.frame     = NSMakeRect(0, labelBaseY, btnW, labelH);
        [cell addSubview:lbl];
        [labelViews addObject:lbl];

        NSClickGestureRecognizer *click = [[NSClickGestureRecognizer alloc]
            initWithTarget:self action:@selector(_tabCellClicked:)];
        [cell addGestureRecognizer:click];

        [tabBar addSubview:cell];
        [cells addObject:cell];
    }
    _tabCells      = [cells copy];
    _tabIconViews  = [iconViews copy];
    _tabLabelViews = [labelViews copy];

    // --- Build each pane ---
    _gameboxPane  = [self _buildGameboxPane];
    _cpuPane      = [self _buildCPUPane];
    _joystickPane = [self _buildJoystickPane];
    _drivesPane   = [self _buildDrivesPane];
    _videoPane    = [self _buildVideoPane];

    // Select first tab
    [self _selectTab:VICEInspectorTabGamebox];
}

// ---------------------------------------------------------------------------
// Tab switching
// ---------------------------------------------------------------------------

- (void)_tabCellClicked:(NSClickGestureRecognizer *)recognizer {
    NSView *cell = recognizer.view;
    NSInteger idx = [_tabCells indexOfObject:cell];
    if (idx != NSNotFound) {
        [self _selectTab:(VICEInspectorTab)idx];
    }
}

- (void)_selectTab:(VICEInspectorTab)tab {
    _selectedTab = tab;

    // Update tab cell tint colours
    NSColor *activeColor   = [NSColor colorWithSRGBRed:0.920 green:0.870 blue:0.790 alpha:1.0];
    NSColor *inactiveColor = [NSColor colorWithSRGBRed:0.620 green:0.535 blue:0.410 alpha:1.0];
    for (NSInteger i = 0; i < (NSInteger)_tabCells.count; i++) {
        BOOL sel = (i == (NSInteger)tab);
        _tabIconViews[i].contentTintColor  = sel ? activeColor : inactiveColor;
        _tabLabelViews[i].textColor        = sel ? activeColor : inactiveColor;
    }

    // Swap pane
    NSArray *panes = @[_gameboxPane, _cpuPane, _joystickPane, _drivesPane, _videoPane];
    for (NSView *pane in _contentContainer.subviews) {
        [pane removeFromSuperview];
    }
    NSView *active = panes[tab];
    active.frame = _contentContainer.bounds;
    active.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [_contentContainer addSubview:active];

    // CPU pane is a scrollview — scroll to top (highest y = first controls)
    if (tab == VICEInspectorTabCPU && [active isKindOfClass:[NSScrollView class]]) {
        NSScrollView *sv = (NSScrollView *)active;
        NSClipView *clip = sv.contentView;
        CGFloat topY = NSHeight(sv.documentView.frame) - NSHeight(clip.bounds);
        [clip scrollToPoint:NSMakePoint(0, MAX(topY, 0))];
        [sv reflectScrolledClipView:clip];
    }

    // Update window title
    NSArray *titles = @[@"Gamebox Inspector", @"CPU Inspector",
                        @"Input Inspector", @"Drives Inspector", @"Video Inspector"];
    self.window.title = titles[tab];
}

// ---------------------------------------------------------------------------
// Gamebox pane
// ---------------------------------------------------------------------------

- (NSView *)_buildGameboxPane {
    NSView *pane = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kPanelWidth, kContentHeight)];

    // Cover art well
    CGFloat artW = 180.0, artH = 135.0;
    CGFloat artX = (kPanelWidth - artW) * 0.5;
    CGFloat artY = kContentHeight - artH - kPad;

    _coverArtWell = [[VICECoverArtWell alloc] initWithFrame:NSMakeRect(artX, artY, artW, artH)];
    _coverArtWell.wantsLayer = YES;
    _coverArtWell.layer.cornerRadius = 6.0;
    _coverArtWell.layer.borderWidth  = 1.0;
    _coverArtWell.layer.borderColor  = [NSColor colorWithSRGBRed:0.50 green:0.33 blue:0.20 alpha:1.0].CGColor;
    _coverArtWell.layer.backgroundColor = [NSColor colorWithSRGBRed:0.295 green:0.252 blue:0.226 alpha:1.0].CGColor;

    __weak VICEInspectorController *wself = self;
    _coverArtWell.imageDropped = ^(NSImage *image) {
        [wself _saveCoverArt:image];
    };
    [pane addSubview:_coverArtWell];

    // Placeholder text (centered over the well, hidden when art is present)
    _coverArtPlaceholder = [NSTextField labelWithString:
        @"Drop your own cover art here\nto change this game\u2019s icon."];
    _coverArtPlaceholder.alignment    = NSTextAlignmentCenter;
    _coverArtPlaceholder.textColor    = [NSColor colorWithWhite:0.5 alpha:1.0];
    _coverArtPlaceholder.font         = [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular];
    _coverArtPlaceholder.maximumNumberOfLines = 0;
    [_coverArtPlaceholder sizeToFit];
    NSSize phSize = _coverArtPlaceholder.bounds.size;
    _coverArtPlaceholder.frame =
        NSMakeRect(artX + (artW - phSize.width) * 0.5,
                   artY + (artH - phSize.height) * 0.5,
                   phSize.width, phSize.height);
    [pane addSubview:_coverArtPlaceholder];

    // "When starting up, launch:" label
    CGFloat launchLabelY = artY - 24.0;
    NSTextField *launchLabel = [NSTextField labelWithString:@"When starting up, launch:"];
    launchLabel.font  = [NSFont boldSystemFontOfSize:11.0];
    launchLabel.textColor = [NSColor colorWithWhite:0.9 alpha:1.0];
    launchLabel.frame = NSMakeRect(kPad, launchLabelY, kPanelWidth - kPad * 2, 16);
    [pane addSubview:launchLabel];

    // Launch popup
    _launchPopup = [[NSPopUpButton alloc] initWithFrame:
        NSMakeRect(kPad, launchLabelY - 28, kPanelWidth - kPad * 2, 24)
                                              pullsDown:NO];
    [_launchPopup addItemWithTitle:@"Nothing (show a BASIC prompt)"];
    [_launchPopup addItemWithTitle:@"Autostart first disk image"];
    [_launchPopup setTarget:self];
    [_launchPopup setAction:@selector(_launchPopupChanged:)];
    [pane addSubview:_launchPopup];

    // "Close window after exiting" checkbox
    CGFloat checkY = launchLabelY - 28 - 30.0;
    _closeAfterExitCheckbox = [NSButton checkboxWithTitle:@"Close window after exiting"
                                                   target:self
                                                   action:@selector(_closeAfterExitChanged:)];
    _closeAfterExitCheckbox.frame = NSMakeRect(kPad, checkY, kPanelWidth - kPad * 2, 20);
    [pane addSubview:_closeAfterExitCheckbox];

    // Help text
    NSTextField *helpText = [NSTextField wrappingLabelWithString:
        @"Hold down Option while quitting to return to the BASIC prompt instead."];
    helpText.font      = [NSFont systemFontOfSize:11.0];
    helpText.textColor = [NSColor colorWithWhite:0.5 alpha:1.0];
    helpText.frame     = NSMakeRect(kPad, checkY - 40, kPanelWidth - kPad * 2, 36);
    [pane addSubview:helpText];

    return pane;
}

// ---------------------------------------------------------------------------
// CPU pane
// ---------------------------------------------------------------------------

- (NSView *)_buildCPUPane {
    // Content view is taller than the viewport; wrapped in a scrollview below.
    NSView *pane = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kPanelWidth, kCPUPaneContentH)];

    CGFloat y = kCPUPaneContentH - kPad;
    CGFloat innerW = kPanelWidth - kPad * 2;
    CGFloat labelW = 100.0;
    CGFloat popupX = kPad + labelW + 8.0;
    CGFloat popupW = kPanelWidth - popupX - kPad;

    // ── CPU Speed ──────────────────────────────────────────────────────────
    y -= 18;
    NSTextField *speedHeader = [NSTextField labelWithString:@"CPU Speed:"];
    speedHeader.font      = [NSFont boldSystemFontOfSize:12.0];
    speedHeader.textColor = [NSColor colorWithWhite:1.0 alpha:1.0];
    speedHeader.frame     = NSMakeRect(kPad, y, labelW, 16);
    [pane addSubview:speedHeader];

    _cpuSpeedLabel = [NSTextField labelWithString:@"100%"];
    _cpuSpeedLabel.font      = [NSFont systemFontOfSize:12.0];
    _cpuSpeedLabel.textColor = [NSColor colorWithWhite:0.85 alpha:1.0];
    _cpuSpeedLabel.alignment = NSTextAlignmentRight;
    _cpuSpeedLabel.frame     = NSMakeRect(kPad + labelW + 8.0, y, popupW, 16);
    [pane addSubview:_cpuSpeedLabel];

    y -= 24;
    _cpuSpeedSlider = [[NSSlider alloc] initWithFrame:NSMakeRect(kPad, y, innerW, 20)];
    _cpuSpeedSlider.minValue              = 0;
    _cpuSpeedSlider.maxValue              = (double)(kSpeedStopCount - 1);
    _cpuSpeedSlider.numberOfTickMarks     = (NSInteger)kSpeedStopCount;
    _cpuSpeedSlider.allowsTickMarkValuesOnly = YES;
    _cpuSpeedSlider.integerValue          = (NSInteger)kSpeedDefaultIdx;
    _cpuSpeedSlider.target = self;
    _cpuSpeedSlider.action = @selector(_cpuSpeedChanged:);
    [pane addSubview:_cpuSpeedSlider];

    y -= 20;
    // Tick labels underneath slider
    NSArray *speedTicks = @[@"10%", @"50%", @"100%", @"200%", @"500%"];
    CGFloat tickStep    = innerW / ((CGFloat)(speedTicks.count - 1));
    for (NSUInteger i = 0; i < speedTicks.count; i++) {
        NSTextField *lbl = [NSTextField labelWithString:speedTicks[i]];
        lbl.font      = [NSFont systemFontOfSize:9.0];
        lbl.textColor = [NSColor colorWithWhite:0.5 alpha:1.0];
        lbl.alignment = (i == 0) ? NSTextAlignmentLeft
                      : (i == speedTicks.count - 1) ? NSTextAlignmentRight
                      : NSTextAlignmentCenter;
        CGFloat lx = kPad + i * tickStep - (i == speedTicks.count-1 ? 22 : 0);
        lbl.frame = NSMakeRect(lx, y, 38, 13);
        [pane addSubview:lbl];
    }
    y -= 32;

    // ── TV Standard ────────────────────────────────────────────────────────
    [pane addSubview:[self _sectionLabel:@"TV Standard:" atY:y]];
    _tvStandardPopup = [self _popupAtX:popupX y:y-2 width:popupW];
    [_tvStandardPopup addItemWithTitle:@"PAL (Europe)"];
    [_tvStandardPopup addItemWithTitle:@"NTSC (USA/Japan)"];
    [_tvStandardPopup setTarget:self];
    [_tvStandardPopup setAction:@selector(_tvStandardChanged:)];
    [pane addSubview:_tvStandardPopup];
    y -= 38;

    // ── SID Chip 1 ─────────────────────────────────────────────────────────
    NSTextField *sid1Header = [NSTextField labelWithString:@"SID CHIPS"];
    sid1Header.font      = [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightSemibold];
    sid1Header.textColor = [NSColor colorWithWhite:0.45 alpha:1.0];
    sid1Header.frame     = NSMakeRect(kPad, y, innerW, 13);
    [pane addSubview:sid1Header];
    y -= 22;

    [pane addSubview:[self _sectionLabel:@"SID 1:" atY:y]];
    _sid1ModelPopup = [self _popupAtX:popupX y:y-2 width:popupW];
    [_sid1ModelPopup addItemWithTitle:@"MOS 6581 (old)"];
    [_sid1ModelPopup addItemWithTitle:@"MOS 8580 (new)"];
    [_sid1ModelPopup setTarget:self];
    [_sid1ModelPopup setAction:@selector(_sid1ModelChanged:)];
    [pane addSubview:_sid1ModelPopup];
    y -= 34;

    // ── SID 2 (Stereo) ─────────────────────────────────────────────────────
    _stereoSIDCheckbox = [NSButton checkboxWithTitle:@"Second SID (stereo)"
                                              target:self
                                              action:@selector(_stereoSIDToggled:)];
    _stereoSIDCheckbox.font  = [NSFont systemFontOfSize:12.0];
    _stereoSIDCheckbox.frame = NSMakeRect(kPad, y, innerW, 18);
    [pane addSubview:_stereoSIDCheckbox];
    y -= 30;

    _sid2ModelPopup = [self _popupAtX:popupX y:y-2 width:popupW];
    [_sid2ModelPopup addItemWithTitle:@"MOS 6581 (old)"];
    [_sid2ModelPopup addItemWithTitle:@"MOS 8580 (new)"];
    [_sid2ModelPopup setTarget:self];
    [_sid2ModelPopup setAction:@selector(_sid2ModelChanged:)];
    [pane addSubview:[self _sectionLabel:@"  Model:" atY:y]];
    [pane addSubview:_sid2ModelPopup];
    y -= 30;

    _sid2AddressPopup = [self _popupAtX:popupX y:y-2 width:popupW];
    for (NSString *addr in @[@"$D420", @"$D500", @"$DE00", @"$DF00"])
        [_sid2AddressPopup addItemWithTitle:addr];
    [_sid2AddressPopup selectItemAtIndex:2];  // $DE00 default
    [_sid2AddressPopup setTarget:self];
    [_sid2AddressPopup setAction:@selector(_sid2AddressChanged:)];
    [pane addSubview:[self _sectionLabel:@"  Address:" atY:y]];
    [pane addSubview:_sid2AddressPopup];
    y -= 34;

    // ── SID 3 (Triple) ─────────────────────────────────────────────────────
    _tripleSIDCheckbox = [NSButton checkboxWithTitle:@"Third SID (triple)"
                                              target:self
                                              action:@selector(_tripleSIDToggled:)];
    _tripleSIDCheckbox.font  = [NSFont systemFontOfSize:12.0];
    _tripleSIDCheckbox.frame = NSMakeRect(kPad, y, innerW, 18);
    [pane addSubview:_tripleSIDCheckbox];
    y -= 30;

    _sid3ModelPopup = [self _popupAtX:popupX y:y-2 width:popupW];
    [_sid3ModelPopup addItemWithTitle:@"MOS 6581 (old)"];
    [_sid3ModelPopup addItemWithTitle:@"MOS 8580 (new)"];
    [_sid3ModelPopup setTarget:self];
    [_sid3ModelPopup setAction:@selector(_sid3ModelChanged:)];
    [pane addSubview:[self _sectionLabel:@"  Model:" atY:y]];
    [pane addSubview:_sid3ModelPopup];
    y -= 30;

    _sid3AddressPopup = [self _popupAtX:popupX y:y-2 width:popupW];
    for (NSString *addr in @[@"$D440", @"$DF00", @"$DE00"])
        [_sid3AddressPopup addItemWithTitle:addr];
    [_sid3AddressPopup selectItemAtIndex:1];  // $DF00 default
    [_sid3AddressPopup setTarget:self];
    [_sid3AddressPopup setAction:@selector(_sid3AddressChanged:)];
    [pane addSubview:[self _sectionLabel:@"  Address:" atY:y]];
    [pane addSubview:_sid3AddressPopup];
    y -= 34;

    // ── Miscellaneous checkboxes ───────────────────────────────────────────
    _trueDriveCheckbox = [NSButton checkboxWithTitle:@"True drive emulation"
                                              target:self
                                              action:@selector(_trueDriveChanged:)];
    _trueDriveCheckbox.font  = [NSFont systemFontOfSize:12.0];
    _trueDriveCheckbox.frame = NSMakeRect(kPad, y, innerW, 18);
    [pane addSubview:_trueDriveCheckbox];
    y -= 28;

    _warpCheckbox = [NSButton checkboxWithTitle:@"Warp on startup"
                                         target:self
                                         action:@selector(_warpChanged:)];
    _warpCheckbox.font  = [NSFont systemFontOfSize:12.0];
    _warpCheckbox.frame = NSMakeRect(kPad, y, innerW, 18);
    [pane addSubview:_warpCheckbox];

    // ── AUDIO section ──────────────────────────────────────────────────────
    y -= 24;
    [pane addSubview:[self _separator:y]];
    y -= 4;
    NSTextField *audioHeader = [NSTextField labelWithString:@"AUDIO"];
    audioHeader.font      = [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightSemibold];
    audioHeader.textColor = [NSColor colorWithWhite:0.45 alpha:1.0];
    audioHeader.frame     = NSMakeRect(kPad, y, innerW, 13);
    [pane addSubview:audioHeader];
    y -= 22;

    _sidFilterCheckbox = [NSButton checkboxWithTitle:@"SID chip filter"
                                              target:self
                                              action:@selector(_sidFilterChanged:)];
    _sidFilterCheckbox.font  = [NSFont systemFontOfSize:12.0];
    _sidFilterCheckbox.frame = NSMakeRect(kPad, y, innerW, 18);
    [pane addSubview:_sidFilterCheckbox];
    y -= 30;

    [pane addSubview:[self _sectionLabel:@"Sampling:" atY:y]];
    _sidSamplingPopup = [self _popupAtX:popupX y:y-2 width:popupW];
    [_sidSamplingPopup addItemWithTitle:@"Fast"];
    [_sidSamplingPopup addItemWithTitle:@"Interpolating"];
    [_sidSamplingPopup addItemWithTitle:@"Resampling"];
    [_sidSamplingPopup setTarget:self];
    [_sidSamplingPopup setAction:@selector(_sidSamplingChanged:)];
    [pane addSubview:_sidSamplingPopup];
    y -= 38;

    // ── MEMORY section ─────────────────────────────────────────────────────
    y -= 12;
    [pane addSubview:[self _separator:y]];
    y -= 4;
    NSTextField *memHeader = [NSTextField labelWithString:@"MEMORY"];
    memHeader.font      = [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightSemibold];
    memHeader.textColor = [NSColor colorWithWhite:0.45 alpha:1.0];
    memHeader.frame     = NSMakeRect(kPad, y, innerW, 13);
    [pane addSubview:memHeader];
    y -= 22;

    _reuCheckbox = [NSButton checkboxWithTitle:@"RAM Expansion Unit"
                                        target:self
                                        action:@selector(_reuChanged:)];
    _reuCheckbox.font  = [NSFont systemFontOfSize:12.0];
    _reuCheckbox.frame = NSMakeRect(kPad, y, 152, 18);
    [pane addSubview:_reuCheckbox];

    CGFloat reuPopupX = kPad + 156;
    CGFloat reuPopupW = kPanelWidth - reuPopupX - kPad;
    _reuSizePopup = [self _popupAtX:reuPopupX y:y-2 width:reuPopupW];
    for (NSString *s in @[@"128 KB", @"256 KB", @"512 KB", @"1 MB",
                           @"2 MB", @"4 MB", @"8 MB", @"16 MB"])
        [_reuSizePopup addItemWithTitle:s];
    [_reuSizePopup selectItemAtIndex:2];  // 512 KB default
    [_reuSizePopup setTarget:self];
    [_reuSizePopup setAction:@selector(_reuSizeChanged:)];
    _reuSizePopup.enabled = NO;
    [pane addSubview:_reuSizePopup];

    // Initial enabled state for collapsed SID rows
    [self _updateSIDControlStates];

    // Wrap in a scroll view so all controls are accessible
    NSScrollView *sv = [[NSScrollView alloc]
        initWithFrame:NSMakeRect(0, 0, kPanelWidth, kContentHeight)];
    sv.documentView = pane;
    sv.hasVerticalScroller = YES;
    sv.autohidesScrollers  = YES;
    sv.drawsBackground     = NO;
    sv.borderType          = NSNoBorder;
    return sv;
}

// Helpers for repeated UI patterns
- (NSView *)_separator:(CGFloat)y {
    NSView *sep = [[NSView alloc] initWithFrame:NSMakeRect(kPad, y, kPanelWidth - kPad*2, 1)];
    sep.wantsLayer = YES;
    sep.layer.backgroundColor = [NSColor colorWithSRGBRed:0.410 green:0.265 blue:0.153 alpha:1.0].CGColor;
    return sep;
}

- (NSTextField *)_sectionLabel:(NSString *)str atY:(CGFloat)y {
    NSTextField *lbl = [NSTextField labelWithString:str];
    lbl.font      = [NSFont boldSystemFontOfSize:11.0];
    lbl.textColor = [NSColor colorWithWhite:0.85 alpha:1.0];
    lbl.frame     = NSMakeRect(kPad, y, 108, 16);
    return lbl;
}

- (NSPopUpButton *)_popupAtX:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    NSPopUpButton *btn = [[NSPopUpButton alloc]
        initWithFrame:NSMakeRect(x, y, w, 22) pullsDown:NO];
    return btn;
}

// Show/hide SID 2 & 3 controls based on checkbox state
- (void)_updateSIDControlStates {
    BOOL hasStereo = (_stereoSIDCheckbox.state == NSControlStateValueOn);
    BOOL hasTriple = (_tripleSIDCheckbox.state == NSControlStateValueOn);

    _sid2ModelPopup.enabled   = hasStereo;
    _sid2AddressPopup.enabled = hasStereo;
    _tripleSIDCheckbox.enabled = hasStereo;

    _sid3ModelPopup.enabled   = hasStereo && hasTriple;
    _sid3AddressPopup.enabled = hasStereo && hasTriple;
}

// ---------------------------------------------------------------------------
// Joystick test indicator helpers
// ---------------------------------------------------------------------------

- (NSTextField *)_makeTestIndicator:(NSString *)text inPane:(NSView *)pane
                                atX:(CGFloat)x y:(CGFloat)y size:(CGFloat)sz
{
    NSTextField *cell = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y, sz, sz)];
    cell.bezeled         = NO;
    cell.editable        = NO;
    cell.selectable      = NO;
    cell.drawsBackground = NO;
    cell.wantsLayer      = YES;
    cell.layer.cornerRadius = 4.0;
    cell.layer.backgroundColor = [NSColor colorWithWhite:0.15 alpha:1.0].CGColor;
    cell.stringValue     = text;
    cell.font            = [NSFont systemFontOfSize:13.0];
    cell.textColor       = [NSColor colorWithWhite:0.5 alpha:1.0];
    cell.alignment       = NSTextAlignmentCenter;
    [pane addSubview:cell];
    return cell;
}

- (void)_setTestIndicator:(NSTextField *)cell active:(BOOL)active
{
    if (!cell) return;
    cell.layer.backgroundColor = active
        ? [NSColor colorWithSRGBRed:0.1 green:0.85 blue:0.2 alpha:1.0].CGColor
        : [NSColor colorWithWhite:0.15 alpha:1.0].CGColor;
    cell.textColor = active ? [NSColor whiteColor] : [NSColor colorWithWhite:0.5 alpha:1.0];
}

// ---------------------------------------------------------------------------

- (NSView *)_buildJoystickPane {
    NSView *pane = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kPanelWidth, kContentHeight)];

    // --- Section header: Connected controllers ---
    CGFloat y = kContentHeight - kPad - 18;
    NSTextField *header1 = [NSTextField labelWithString:@"CONNECTED CONTROLLERS"];
    header1.font      = [NSFont boldSystemFontOfSize:10.0];
    header1.textColor = [NSColor colorWithWhite:0.5 alpha:1.0];
    header1.frame     = NSMakeRect(kPad, y, kPanelWidth - kPad * 2, 14);
    [pane addSubview:header1];
    y -= 4;

    // Compact controller table (80 px) — keeps the rest of the pane roomy.
    CGFloat tableH = 80.0;
    y -= tableH;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:
        NSMakeRect(0, y, kPanelWidth, tableH)];
    scroll.borderType          = NSNoBorder;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers  = YES;
    scroll.drawsBackground     = NO;

    _gamepadTable = [[NSTableView alloc] initWithFrame:scroll.bounds];
    _gamepadTable.backgroundColor         = NSColor.clearColor;
    _gamepadTable.headerView              = nil;
    _gamepadTable.intercellSpacing        = NSMakeSize(0, 0);
    _gamepadTable.rowHeight               = 34.0;
    _gamepadTable.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    _gamepadTable.dataSource              = self;
    _gamepadTable.delegate                = self;
    _gamepadTable.identifier              = @"gamepadTable";

    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"controller"];
    col.width = kPanelWidth;
    col.resizingMask = NSTableColumnAutoresizingMask;
    [_gamepadTable addTableColumn:col];

    scroll.documentView = _gamepadTable;
    [pane addSubview:scroll];
    y -= 8;

    // "No controllers" placeholder
    _gamepadStatusLabel = [NSTextField wrappingLabelWithString:
        @"No game controllers detected. Connect a controller to your Mac."];
    _gamepadStatusLabel.alignment = NSTextAlignmentCenter;
    _gamepadStatusLabel.textColor = [NSColor colorWithWhite:0.5 alpha:1.0];
    _gamepadStatusLabel.font      = [NSFont systemFontOfSize:12.0];
    _gamepadStatusLabel.frame     = NSMakeRect(kPad, y - 22, kPanelWidth - kPad * 2, 44);
    _gamepadStatusLabel.hidden    = YES;
    [pane addSubview:_gamepadStatusLabel];

    // --- Section: Joystick port assignment ---
    y -= 28;
    NSTextField *header2 = [NSTextField labelWithString:@"JOYSTICK PORT ASSIGNMENT"];
    header2.font      = [NSFont boldSystemFontOfSize:10.0];
    header2.textColor = [NSColor colorWithWhite:0.5 alpha:1.0];
    header2.frame     = NSMakeRect(kPad, y, kPanelWidth - kPad * 2, 14);
    [pane addSubview:header2];
    y -= 26;

    NSTextField *gpLabel = [NSTextField labelWithString:@"Gamepad routes to:"];
    gpLabel.font      = [NSFont systemFontOfSize:11.0];
    gpLabel.textColor = [NSColor colorWithWhite:0.8 alpha:1.0];
    gpLabel.frame     = NSMakeRect(kPad, y - 2, 148, 16);
    [pane addSubview:gpLabel];

    _gamepadPortPopup = [[NSPopUpButton alloc]
        initWithFrame:NSMakeRect(kPad + 154, y - 4, 110, 22)
            pullsDown:NO];
    [_gamepadPortPopup addItemWithTitle:@"Joystick Port 1"];
    [_gamepadPortPopup addItemWithTitle:@"Joystick Port 2"];
    [_gamepadPortPopup selectItemAtIndex:1];
    [_gamepadPortPopup setTarget:self];
    [_gamepadPortPopup setAction:@selector(_gamepadPortChanged:)];
    [pane addSubview:_gamepadPortPopup];
    y -= 24;

    NSTextField *kbLabel = [NSTextField labelWithString:@"Keyboard arrows always route to the C64."];
    kbLabel.font      = [NSFont systemFontOfSize:11.0];
    kbLabel.textColor = [NSColor colorWithWhite:0.45 alpha:1.0];
    kbLabel.frame     = NSMakeRect(kPad, y - 2, kPanelWidth - kPad * 2, 16);
    [pane addSubview:kbLabel];
    y -= 22;

    // --- Section: Mouse as joystick ---
    NSTextField *header3 = [NSTextField labelWithString:@"MOUSE AS JOYSTICK"];
    header3.font      = [NSFont boldSystemFontOfSize:10.0];
    header3.textColor = [NSColor colorWithWhite:0.5 alpha:1.0];
    header3.frame     = NSMakeRect(kPad, y, kPanelWidth - kPad * 2, 14);
    [pane addSubview:header3];
    y -= 24;

    _mouseJoystickCheckbox = [NSButton checkboxWithTitle:@"Use mouse as joystick"
                                                  target:self
                                                  action:@selector(_mouseJoystickChanged:)];
    _mouseJoystickCheckbox.font  = [NSFont systemFontOfSize:11.0];
    _mouseJoystickCheckbox.frame = NSMakeRect(kPad, y - 2, 168, 18);
    [pane addSubview:_mouseJoystickCheckbox];

    _mousePortPopup = [[NSPopUpButton alloc]
        initWithFrame:NSMakeRect(kPad + 174, y - 4, 100, 22)
            pullsDown:NO];
    [_mousePortPopup addItemWithTitle:@"Port 1"];
    [_mousePortPopup addItemWithTitle:@"Port 2"];
    [_mousePortPopup selectItemAtIndex:1];
    [_mousePortPopup setTarget:self];
    [_mousePortPopup setAction:@selector(_mousePortChanged:)];
    _mousePortPopup.enabled = NO;
    [pane addSubview:_mousePortPopup];
    y -= 22;

    // --- Section: Auto-fire ---
    NSTextField *header4 = [NSTextField labelWithString:@"AUTO-FIRE"];
    header4.font      = [NSFont boldSystemFontOfSize:10.0];
    header4.textColor = [NSColor colorWithWhite:0.5 alpha:1.0];
    header4.frame     = NSMakeRect(kPad, y, kPanelWidth - kPad * 2, 14);
    [pane addSubview:header4];
    y -= 24;

    _autoFireCheckbox = [NSButton checkboxWithTitle:@"Auto-fire (hold A/X to fire)"
                                             target:self
                                             action:@selector(_autoFireChanged:)];
    _autoFireCheckbox.font  = [NSFont systemFontOfSize:11.0];
    _autoFireCheckbox.frame = NSMakeRect(kPad, y - 2, 184, 18);
    [pane addSubview:_autoFireCheckbox];

    _autoFireSpeedPopup = [[NSPopUpButton alloc]
        initWithFrame:NSMakeRect(kPad + 190, y - 4, 86, 22)
            pullsDown:NO];
    [_autoFireSpeedPopup addItemWithTitle:@"Slow"];
    [_autoFireSpeedPopup addItemWithTitle:@"Normal"];
    [_autoFireSpeedPopup addItemWithTitle:@"Fast"];
    [_autoFireSpeedPopup selectItemAtIndex:1];
    [_autoFireSpeedPopup setTarget:self];
    [_autoFireSpeedPopup setAction:@selector(_autoFireSpeedChanged:)];
    _autoFireSpeedPopup.enabled = NO;
    [pane addSubview:_autoFireSpeedPopup];
    y -= 26;

    // ---- Section header: Gamepad test ----
    NSTextField *testHeader = [NSTextField labelWithString:@"GAMEPAD TEST"];
    testHeader.font      = [NSFont boldSystemFontOfSize:10.0];
    testHeader.textColor = [NSColor colorWithWhite:0.5 alpha:1.0];
    testHeader.frame     = NSMakeRect(kPad, y, kPanelWidth - kPad * 2, 14);
    [pane addSubview:testHeader];

    // Gamepad-style test grid, centred across the panel:
    //   [D-pad cross]   [▶ ≡]   [ABXY cross]
    const CGFloat cs  = 22.0;                          // face-button cell size
    const CGFloat gs  =  3.0;                          // gap between cells
    const CGFloat ss  = 20.0;                          // start/select button size
    const CGFloat mg  = 14.0;                          // margin between groups

    const CGFloat dpadW = 3.0*cs + 2.0*gs;             // 72 pt
    const CGFloat ssW   = 2.0*ss + gs;                 // 43 pt
    const CGFloat abxyW = dpadW;                       // 72 pt
    CGFloat totalW = dpadW + mg + ssW + mg + abxyW;
    CGFloat startX = kPad + floor((kPanelWidth - kPad*2.0 - totalW) / 2.0);

    // Group left-edge X positions
    CGFloat dL  = startX;
    CGFloat ssL = dL  + dpadW + mg;
    CGFloat abL = ssL + ssW   + mg;

    // Three rows
    CGFloat rowTop = y - 8.0 - cs;
    CGFloat rowMid = rowTop - gs - cs;
    CGFloat rowBot = rowMid - gs - cs;

    // --- D-pad cross ---
    CGFloat dpCL = dL,  dpCC = dL + cs + gs,  dpCR = dL + 2.0*(cs + gs);
    _testCellUp    = [self _makeTestIndicator:@"\u2191" inPane:pane atX:dpCC y:rowTop size:cs];
    _testCellLeft  = [self _makeTestIndicator:@"\u2190" inPane:pane atX:dpCL y:rowMid size:cs];
    NSTextField *dpDot = [self _makeTestIndicator:@"\u00b7" inPane:pane atX:dpCC y:rowMid size:cs];
    dpDot.layer.backgroundColor = [NSColor colorWithWhite:0.08 alpha:1.0].CGColor;
    _testCellRight = [self _makeTestIndicator:@"\u2192" inPane:pane atX:dpCR y:rowMid size:cs];
    _testCellDown  = [self _makeTestIndicator:@"\u2193" inPane:pane atX:dpCC y:rowBot size:cs];

    // --- Start / Select (Menu / Options) — centred vertically in the row block ---
    CGFloat ssY = rowMid + floor((cs - ss) / 2.0);
    _testCellMenu    = [self _makeTestIndicator:@"\u25b6" inPane:pane atX:ssL        y:ssY size:ss];
    _testCellOptions = [self _makeTestIndicator:@"\u2261"  inPane:pane atX:ssL+ss+gs  y:ssY size:ss];

    // --- ABXY cross (Y=top, X=left, B=right, A=bottom) ---
    CGFloat abCL = abL,  abCC = abL + cs + gs,  abCR = abL + 2.0*(cs + gs);
    _testCellY = [self _makeTestIndicator:@"Y" inPane:pane atX:abCC y:rowTop size:cs];
    _testCellX = [self _makeTestIndicator:@"X" inPane:pane atX:abCL y:rowMid size:cs];
    NSTextField *abDot = [self _makeTestIndicator:@"\u00b7" inPane:pane atX:abCC y:rowMid size:cs];
    abDot.layer.backgroundColor = [NSColor colorWithWhite:0.08 alpha:1.0].CGColor;
    _testCellB = [self _makeTestIndicator:@"B" inPane:pane atX:abCR y:rowMid size:cs];
    _testCellA = [self _makeTestIndicator:@"A" inPane:pane atX:abCC y:rowBot size:cs];

    NSTextField *legend = [NSTextField labelWithString:@"A=fire  B=\u2191  Y=space  \u25b6=run/stop  \u2261=return"];
    legend.font      = [NSFont systemFontOfSize:10.0];
    legend.textColor = [NSColor colorWithWhite:0.38 alpha:1.0];
    legend.frame     = NSMakeRect(kPad, rowBot - 14.0, kPanelWidth - kPad * 2, 13);
    [pane addSubview:legend];

    // Observe controller connect/disconnect to refresh the table
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(_refreshJoystickPane)
        name:GCControllerDidConnectNotification
        object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(_refreshJoystickPane)
        name:GCControllerDidDisconnectNotification
        object:nil];

    return pane;
}

// ---------------------------------------------------------------------------
// Drives pane
// ---------------------------------------------------------------------------

- (NSView *)_buildDrivesPane {
    NSView *pane = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kPanelWidth, kContentHeight)];

    // Drop-zone hint at the top
    CGFloat hintH = 50.0;
    CGFloat hintY = kContentHeight - hintH - kPad;
    NSTextField *dropHint = [NSTextField wrappingLabelWithString:
        @"Drop disk images (.d64, .d81\u2026) here to add them as C64 drives."];
    dropHint.alignment = NSTextAlignmentCenter;
    dropHint.textColor = [NSColor colorWithWhite:0.5 alpha:1.0];
    dropHint.font      = [NSFont systemFontOfSize:12.0];
    dropHint.frame     = NSMakeRect(kPad, hintY, kPanelWidth - kPad * 2, hintH);
    [pane addSubview:dropHint];

    // Table view
    CGFloat tableTop = hintY - 8.0;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:
        NSMakeRect(0, 36, kPanelWidth, tableTop - 8)];
    scroll.borderType          = NSNoBorder;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers  = YES;
    scroll.drawsBackground     = NO;
    scroll.autoresizingMask    = NSViewWidthSizable | NSViewHeightSizable;

    _drivesTable = [[NSTableView alloc] initWithFrame:scroll.bounds];
    _drivesTable.backgroundColor   = NSColor.clearColor;
    _drivesTable.intercellSpacing   = NSMakeSize(0, 0);
    _drivesTable.selectionHighlightStyle = NSTableViewSelectionHighlightStyleRegular;
    _drivesTable.headerView         = nil;
    _drivesTable.gridStyleMask      = NSTableViewGridNone;
    _drivesTable.rowHeight          = 44.0;
    _drivesTable.dataSource         = self;
    _drivesTable.delegate           = self;
    [_drivesTable setTarget:self];
    [_drivesTable setAction:@selector(_driveRowSelected:)];

    // Single view-based column
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"drive"];
    col.width = kPanelWidth;
    col.resizingMask = NSTableColumnAutoresizingMask;
    [_drivesTable addTableColumn:col];

    scroll.documentView = _drivesTable;
    [pane addSubview:scroll];

    // Bottom bar: + – buttons  — dark brown; force dark appearance so buttons render light
    NSView *bottomBar = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kPanelWidth, 36)];
    bottomBar.wantsLayer = YES;
    bottomBar.layer.backgroundColor = [NSColor colorWithSRGBRed:0.215 green:0.170 blue:0.128 alpha:1.0].CGColor;
    bottomBar.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [pane addSubview:bottomBar];

    NSButton *addBtn = [NSButton buttonWithTitle:@"+" target:self action:@selector(_addDrive:)];
    addBtn.bezelStyle = NSBezelStyleSmallSquare;
    addBtn.font  = [NSFont boldSystemFontOfSize:14.0];
    addBtn.frame = NSMakeRect(8, 6, 24, 24);
    [bottomBar addSubview:addBtn];

    _removeDriveButton = [NSButton buttonWithTitle:@"−" target:self action:@selector(_removeDrive:)];
    _removeDriveButton.bezelStyle = NSBezelStyleSmallSquare;
    _removeDriveButton.font  = [NSFont boldSystemFontOfSize:14.0];
    _removeDriveButton.frame = NSMakeRect(36, 6, 24, 24);
    _removeDriveButton.enabled = NO;
    [bottomBar addSubview:_removeDriveButton];

    NSButton *newDiskBtn = [NSButton buttonWithTitle:@"New Disk\u2026"
                                             target:self
                                             action:@selector(_createBlankDisk:)];
    newDiskBtn.bezelStyle = NSBezelStyleSmallSquare;
    newDiskBtn.font  = [NSFont systemFontOfSize:11.0];
    CGFloat ndW = 74.0;
    newDiskBtn.frame = NSMakeRect(kPanelWidth - ndW - 8, 6, ndW, 24);
    [bottomBar addSubview:newDiskBtn];

    // Register pane for disk-image drops
    [pane registerForDraggedTypes:@[(NSString *)kUTTypeFileURL]];
    [(NSObject *)pane.layer setValue:@"drivesDropTarget" forKey:@"role"];

    return pane;
}

// ---------------------------------------------------------------------------
// Video pane  (rendering style, border mode, screenshot)
// ---------------------------------------------------------------------------

- (NSView *)_buildVideoPane {
    NSView *pane = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kPanelWidth, kContentHeight)];

    CGFloat y = kContentHeight - kPad;
    CGFloat innerW = kPanelWidth - kPad * 2;
    CGFloat labelW = 100.0;
    CGFloat popupX = kPad + labelW + 8.0;
    CGFloat popupW = kPanelWidth - popupX - kPad;

    // ── DISPLAY section ────────────────────────────────────────────────────
    y -= 4;
    NSTextField *displayHeader = [NSTextField labelWithString:@"DISPLAY"];
    displayHeader.font      = [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightSemibold];
    displayHeader.textColor = [NSColor colorWithWhite:0.45 alpha:1.0];
    displayHeader.frame     = NSMakeRect(kPad, y, innerW, 13);
    [pane addSubview:displayHeader];
    y -= 22;

    // Rendering style
    [pane addSubview:[self _sectionLabel:@"Rendering:" atY:y]];
    _renderingStylePopup = [self _popupAtX:popupX y:y-2 width:popupW];
    [_renderingStylePopup addItemWithTitle:@"Normal (sharp pixels)"];
    [_renderingStylePopup addItemWithTitle:@"Smooth (bilinear)"];
    [_renderingStylePopup addItemWithTitle:@"CRT (scanlines)"];
    [_renderingStylePopup setTarget:self];
    [_renderingStylePopup setAction:@selector(_renderingStyleChanged:)];
    [pane addSubview:_renderingStylePopup];
    y -= 38;

    // Border mode
    [pane addSubview:[self _sectionLabel:@"Border:" atY:y]];
    _borderModePopup = [self _popupAtX:popupX y:y-2 width:popupW];
    [_borderModePopup addItemWithTitle:@"Normal"];
    [_borderModePopup addItemWithTitle:@"Full"];
    [_borderModePopup addItemWithTitle:@"No border"];
    [_borderModePopup setTarget:self];
    [_borderModePopup setAction:@selector(_borderModeChanged:)];
    [pane addSubview:_borderModePopup];
    y -= 38;

    // ── SCREENSHOT section ─────────────────────────────────────────────────
    y -= 14;
    [pane addSubview:[self _separator:y]];
    y -= 4;
    NSTextField *ssHeader = [NSTextField labelWithString:@"SCREENSHOT"];
    ssHeader.font      = [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightSemibold];
    ssHeader.textColor = [NSColor colorWithWhite:0.45 alpha:1.0];
    ssHeader.frame     = NSMakeRect(kPad, y, innerW, 13);
    [pane addSubview:ssHeader];
    y -= 22;

    NSTextField *ssHint = [NSTextField wrappingLabelWithString:
        @"Saves a pixel-perfect PNG of the current C64 frame."];
    ssHint.font      = [NSFont systemFontOfSize:11.0];
    ssHint.textColor = [NSColor colorWithWhite:0.5 alpha:1.0];
    ssHint.frame     = NSMakeRect(kPad, y - 26, innerW, 24);
    [pane addSubview:ssHint];
    y -= 34;

    NSButton *ssBtn = [NSButton buttonWithTitle:@"Save Screenshot\u2026"
                                         target:self
                                         action:@selector(_screenshotButtonClicked:)];
    ssBtn.bezelStyle = NSBezelStyleRounded;
    ssBtn.frame      = NSMakeRect(kPad, y - 28, innerW, 28);
    [pane addSubview:ssBtn];

    return pane;
}

// ---------------------------------------------------------------------------
// Gamebox-aware setting helpers
// ---------------------------------------------------------------------------

/** Read a per-gamebox integer setting, falling back to a global NSUserDefaults key. */
- (NSInteger)_intSettingForKey:(NSString *)gameboxKey
                      globalKey:(nullable NSString *)globalKey
                   defaultValue:(NSInteger)def
{
    id val = [_representedSession gameSettingForKey:gameboxKey];
    if (val) return [val integerValue];
    if (globalKey) {
        id global = [[NSUserDefaults standardUserDefaults] objectForKey:globalKey];
        if (global) return [global integerValue];
    }
    return def;
}

/** Read a per-gamebox boolean setting, falling back to a global NSUserDefaults key. */
- (BOOL)_boolSettingForKey:(NSString *)gameboxKey
                  globalKey:(nullable NSString *)globalKey
               defaultValue:(BOOL)def
{
    id val = [_representedSession gameSettingForKey:gameboxKey];
    if (val != nil) return [val boolValue];
    if (globalKey) {
        id global = [[NSUserDefaults standardUserDefaults] objectForKey:globalKey];
        if (global != nil) return [global boolValue];
    }
    return def;
}

// ---------------------------------------------------------------------------
// Session binding
// ---------------------------------------------------------------------------

- (void)setRepresentedSession:(VICESession *)representedSession {
    // Unobserve old session
    if (_representedSession) {
        [_representedSession removeObserver:self forKeyPath:@"mountedDisks"];
    }

    _representedSession = representedSession;

    if (representedSession) {
        [representedSession addObserver:self
                             forKeyPath:@"mountedDisks"
                                options:NSKeyValueObservingOptionNew
                                context:NULL];
    }

    [self _refreshAllPanes];
    [self _applyGameboxSettings];
}

/// Apply gamebox-specific settings that live outside the emulator (rendering
/// style on the Metal view, and input controller preferences) after the
/// session is bound so they take effect immediately.
- (void)_applyGameboxSettings {
    if (!_representedSession) return;
    VICEWindowController *wc =
        (VICEWindowController *)_representedSession.windowControllers.firstObject;

    // Rendering style
    VICEMetalView *mv = wc.renderingView;
    if (mv) {
        id saved = [_representedSession gameSettingForKey:VICEGameSettingRenderingStyle];
        if (saved) mv.renderingStyle = (VICERenderingStyle)[saved integerValue];
    }

    // Input controller settings
    VICEInputController *ic = wc.inputController;
    if (ic) {
        id gpPort = [_representedSession gameSettingForKey:VICEGameSettingGamepadPort];
        if (gpPort) {
            ic.gamepadJoystickPort = ([gpPort integerValue] == 0)
                ? VICEJoystickPort1 : VICEJoystickPort2;
        }
        id mouseOn = [_representedSession gameSettingForKey:VICEGameSettingMouseJoystick];
        if (mouseOn) ic.mouseJoystickEnabled = [mouseOn boolValue];
        id mousePort = [_representedSession gameSettingForKey:VICEGameSettingMousePort];
        if (mousePort) {
            ic.mouseJoystickPort = ([mousePort integerValue] == 0)
                ? VICEJoystickPort1 : VICEJoystickPort2;
        }
        id af = [_representedSession gameSettingForKey:VICEGameSettingAutoFire];
        if (af) ic.autoFireEnabled = [af boolValue];
        id afRate = [_representedSession gameSettingForKey:VICEGameSettingAutoFireRate];
        if (afRate) ic.autoFireRate = (NSUInteger)[afRate integerValue];
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    if ([keyPath isEqualToString:@"mountedDisks"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self _refreshDrivesPane];
        });
    }
}

// ---------------------------------------------------------------------------
// Pane refresh
// ---------------------------------------------------------------------------

- (void)_refreshAllPanes {
    [self _refreshGameboxPane];
    [self _refreshCPUPane];
    [self _refreshJoystickPane];
    [self _refreshDrivesPane];
    [self _refreshVideoPane];
}

- (void)_refreshGameboxPane {
    VICEGamebox *box = _representedSession.gamebox;

    // Cover art
    NSImage *art = nil;
    if (box.coverArtURL) {
        art = [[NSImage alloc] initWithContentsOfURL:box.coverArtURL];
    }
    _coverArtWell.image           = art;
    _coverArtPlaceholder.hidden   = (art != nil);

    // Launch popup — populate from gamebox launchers
    [_launchPopup removeAllItems];
    [_launchPopup addItemWithTitle:@"Nothing (show a BASIC prompt)"];
    [_launchPopup addItemWithTitle:@"Autostart first disk image"];
    for (NSDictionary *launcher in box.launchers) {
        NSString *title = launcher[VICELauncherTitleKey] ?: @"Unnamed launcher";
        [_launchPopup addItemWithTitle:title];
    }
    // Select based on autostartDisk and default launcher
    if (!box.autostartDisk) {
        [_launchPopup selectItemAtIndex:0];
    } else {
        NSDictionary *def = box.defaultLauncher;
        NSString *defTitle = def[VICELauncherTitleKey];
        if (defTitle && [_launchPopup itemWithTitle:defTitle]) {
            [_launchPopup selectItemWithTitle:defTitle];
        } else {
            [_launchPopup selectItemAtIndex:1];  // generic "Autostart first disk image"
        }
    }

    // Close after exit — stored in session game settings
    id val = [_representedSession gameSettingForKey:@"closeAfterExit"];
    _closeAfterExitCheckbox.state = [val boolValue]
        ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)_refreshCPUPane {
    VICEEmulator *em = _representedSession.emulator;

    // CPU speed — prefer gamebox setting; fall back to emulator live value
    NSInteger savedSpeed = [self _intSettingForKey:VICEGameSettingCPUSpeed globalKey:nil defaultValue:0];
    NSInteger spd = (savedSpeed > 0) ? savedSpeed : (em ? em.emulationSpeed : 100);
    // Map the saved speed to the nearest discrete stop index
    NSUInteger stopIdx = kSpeedDefaultIdx;
    NSInteger bestDiff = NSIntegerMax;
    for (NSUInteger i = 0; i < kSpeedStopCount; i++) {
        NSInteger diff = ABS(kSpeedStops[i] - spd);
        if (diff < bestDiff) { bestDiff = diff; stopIdx = i; }
    }
    _cpuSpeedSlider.integerValue = (NSInteger)stopIdx;
    _cpuSpeedLabel.stringValue   = [NSString stringWithFormat:@"%ld%%", (long)kSpeedStops[stopIdx]];

    // TV standard
    BOOL useNTSC = [self _boolSettingForKey:VICEGameSettingTVStandard
                                   globalKey:kPrefsUseNTSC
                                defaultValue:NO];
    [_tvStandardPopup selectItemAtIndex:useNTSC ? 1 : 0];

    // SID 1 model
    NSInteger sid1 = [self _intSettingForKey:VICEGameSettingSID1Model
                                    globalKey:kPrefsSIDModel
                                 defaultValue:0];
    [_sid1ModelPopup selectItemAtIndex:sid1];

    // Extra SIDs
    NSUInteger extra = (NSUInteger)[self _intSettingForKey:VICEGameSettingExtraSIDCount
                                                  globalKey:nil
                                               defaultValue:em ? (NSInteger)em.extraSIDCount : 0];
    _stereoSIDCheckbox.state = (extra >= 1) ? NSControlStateValueOn : NSControlStateValueOff;
    _tripleSIDCheckbox.state  = (extra >= 2) ? NSControlStateValueOn : NSControlStateValueOff;

    NSInteger sid2Model = [self _intSettingForKey:VICEGameSettingSID2Model globalKey:nil defaultValue:em ? (NSInteger)em.sid2Model : 0];
    NSInteger sid3Model = [self _intSettingForKey:VICEGameSettingSID3Model globalKey:nil defaultValue:em ? (NSInteger)em.sid3Model : 0];
    NSUInteger sid2Addr = (NSUInteger)[self _intSettingForKey:VICEGameSettingSID2Address globalKey:nil defaultValue:em ? (NSInteger)em.sid2Address : 0xDE00];
    NSUInteger sid3Addr = (NSUInteger)[self _intSettingForKey:VICEGameSettingSID3Address globalKey:nil defaultValue:em ? (NSInteger)em.sid3Address : 0xDF00];
    [_sid2ModelPopup   selectItemAtIndex:sid2Model];
    [_sid3ModelPopup   selectItemAtIndex:sid3Model];
    [_sid2AddressPopup selectItemAtIndex:[self _sid2AddressIndex:sid2Addr]];
    [_sid3AddressPopup selectItemAtIndex:[self _sid3AddressIndex:sid3Addr]];

    // Checkboxes
    BOOL tde = [self _boolSettingForKey:VICEGameSettingTrueDriveEmulation
                               globalKey:kPrefsTrueDrive
                            defaultValue:NO];
    _trueDriveCheckbox.state = tde ? NSControlStateValueOn : NSControlStateValueOff;

    BOOL warp = [self _boolSettingForKey:VICEGameSettingWarpOnStartup
                                globalKey:kPrefsWarpStartup
                             defaultValue:NO];
    _warpCheckbox.state = warp ? NSControlStateValueOn : NSControlStateValueOff;

    // SID filter
    BOOL filterOn = [self _boolSettingForKey:VICEGameSettingSIDFilter
                                    globalKey:nil
                                 defaultValue:em ? em.sidFilterEnabled : YES];
    _sidFilterCheckbox.state = filterOn ? NSControlStateValueOn : NSControlStateValueOff;

    // reSID sampling
    NSInteger sampling = [self _intSettingForKey:VICEGameSettingSIDSampling
                                        globalKey:nil
                                     defaultValue:em ? (NSInteger)em.sidSamplingMethod : 2];
    [_sidSamplingPopup selectItemAtIndex:(NSInteger)MIN((NSUInteger)sampling, 2U)];

    // REU
    BOOL reuOn = [self _boolSettingForKey:VICEGameSettingREUEnabled globalKey:nil defaultValue:em ? em.reuEnabled : NO];
    _reuCheckbox.state = reuOn ? NSControlStateValueOn : NSControlStateValueOff;
    _reuSizePopup.enabled = reuOn;
    if (em) {
        NSInteger savedREU = [self _intSettingForKey:VICEGameSettingREUSizeKB globalKey:nil defaultValue:0];
        NSUInteger reuKB = (savedREU > 0) ? (NSUInteger)savedREU : em.reuSize;
        NSArray<NSNumber *> *sizes = @[@128, @256, @512, @1024, @2048, @4096, @8192, @16384];
        NSUInteger reuIdx = [sizes indexOfObject:@(reuKB)];
        if (reuIdx == NSNotFound) reuIdx = 2;
        [_reuSizePopup selectItemAtIndex:(NSInteger)reuIdx];
    }

    [self _updateSIDControlStates];
}

- (NSInteger)_sid2AddressIndex:(NSUInteger)addr {
    // $D420, $D500, $DE00, $DF00
    NSArray *addrs = @[@(0xD420), @(0xD500), @(0xDE00), @(0xDF00)];
    NSUInteger idx = [addrs indexOfObject:@(addr)];
    return (idx == NSNotFound) ? 2 : (NSInteger)idx;
}

- (NSInteger)_sid3AddressIndex:(NSUInteger)addr {
    // $D440, $DF00, $DE00
    NSArray *addrs = @[@(0xD440), @(0xDF00), @(0xDE00)];
    NSUInteger idx = [addrs indexOfObject:@(addr)];
    return (idx == NSNotFound) ? 1 : (NSInteger)idx;
}

- (void)_refreshVideoPane {
    VICEWindowController *wc =
        (VICEWindowController *)_representedSession.windowControllers.firstObject;
    VICEMetalView *mv = wc.renderingView;

    NSInteger renderStyle = [self _intSettingForKey:VICEGameSettingRenderingStyle
                                           globalKey:nil
                                        defaultValue:mv ? (NSInteger)mv.renderingStyle : 0];
    [_renderingStylePopup selectItemAtIndex:renderStyle];

    VICEEmulator *em = _representedSession.emulator;
    NSUInteger liveBorderVICEMode = em ? em.borderMode : 0;
    // Map VICE border modes 0,1,3 → popup index 0,1,2
    NSInteger liveBorderIdx = (liveBorderVICEMode == 0) ? 0 : (liveBorderVICEMode == 1) ? 1 : 2;
    NSInteger savedBorderVICEMode = [self _intSettingForKey:VICEGameSettingBorderMode
                                                   globalKey:nil
                                                defaultValue:-1];
    NSInteger borderIdx = (savedBorderVICEMode >= 0)
        ? ((savedBorderVICEMode == 0) ? 0 : (savedBorderVICEMode == 1) ? 1 : 2)
        : liveBorderIdx;
    [_borderModePopup selectItemAtIndex:borderIdx];
}

- (void)_refreshJoystickPane {
    // Must run on main thread (UI updates)
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self _refreshJoystickPane]; });
        return;
    }

    // Read port assignments from the session's input controller
    VICEWindowController *wc =
        (VICEWindowController *)_representedSession.windowControllers.firstObject;
    VICEInputController *ic = wc.inputController;
    if (ic) {
        // Gamepad port — prefer gamebox setting
        NSInteger gpPort = [self _intSettingForKey:VICEGameSettingGamepadPort globalKey:nil
                                      defaultValue:(ic.gamepadJoystickPort == VICEJoystickPort1) ? 0 : 1];
        [_gamepadPortPopup selectItemAtIndex:gpPort];

        // Mouse as joystick
        BOOL mouseOn = [self _boolSettingForKey:VICEGameSettingMouseJoystick globalKey:nil
                                   defaultValue:ic.isMouseJoystickEnabled];
        _mouseJoystickCheckbox.state = mouseOn ? NSControlStateValueOn : NSControlStateValueOff;
        NSInteger mousePort = [self _intSettingForKey:VICEGameSettingMousePort globalKey:nil
                                         defaultValue:(ic.mouseJoystickPort == VICEJoystickPort1) ? 0 : 1];
        [_mousePortPopup selectItemAtIndex:mousePort];
        _mousePortPopup.enabled = mouseOn;

        // Auto-fire
        BOOL afOn = [self _boolSettingForKey:VICEGameSettingAutoFire globalKey:nil
                                defaultValue:ic.isAutoFireEnabled];
        _autoFireCheckbox.state = afOn ? NSControlStateValueOn : NSControlStateValueOff;
        NSInteger afRate = [self _intSettingForKey:VICEGameSettingAutoFireRate globalKey:nil
                                      defaultValue:(NSInteger)ic.autoFireRate];
        NSUInteger rateIdx = (afRate <= 4) ? 0 : (afRate <= 8) ? 1 : 2;
        [_autoFireSpeedPopup selectItemAtIndex:(NSInteger)rateIdx];
        _autoFireSpeedPopup.enabled = afOn;
    }

    // Reload the controller table and toggle the placeholder label
    [_gamepadTable reloadData];
    BOOL hasControllers = ([GCController controllers].count > 0);
    _gamepadStatusLabel.hidden = hasControllers;
    _gamepadTable.enclosingScrollView.hidden = !hasControllers;

    // Reset all test indicators to inactive, then rewire element handlers
    // for the first connected controller so the test display reflects live input.
    [self _setTestIndicator:_testCellUp    active:NO];
    [self _setTestIndicator:_testCellDown  active:NO];
    [self _setTestIndicator:_testCellLeft  active:NO];
    [self _setTestIndicator:_testCellRight active:NO];
    [self _setTestIndicator:_testCellA       active:NO];
    [self _setTestIndicator:_testCellB       active:NO];
    [self _setTestIndicator:_testCellX       active:NO];
    [self _setTestIndicator:_testCellY       active:NO];
    [self _setTestIndicator:_testCellMenu    active:NO];
    [self _setTestIndicator:_testCellOptions active:NO];

    GCExtendedGamepad *gp = [GCController controllers].firstObject.extendedGamepad;
    if (gp) {
        __weak __typeof__(self) ws = self;
        gp.dpad.up.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL pressed) {
            dispatch_async(dispatch_get_main_queue(), ^{ [ws _setTestIndicator:ws.testCellUp active:pressed]; });
        };
        gp.dpad.down.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL pressed) {
            dispatch_async(dispatch_get_main_queue(), ^{ [ws _setTestIndicator:ws.testCellDown active:pressed]; });
        };
        gp.dpad.left.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL pressed) {
            dispatch_async(dispatch_get_main_queue(), ^{ [ws _setTestIndicator:ws.testCellLeft active:pressed]; });
        };
        gp.dpad.right.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL pressed) {
            dispatch_async(dispatch_get_main_queue(), ^{ [ws _setTestIndicator:ws.testCellRight active:pressed]; });
        };
        gp.buttonA.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL pressed) {
            dispatch_async(dispatch_get_main_queue(), ^{ [ws _setTestIndicator:ws.testCellA active:pressed]; });
        };
        gp.buttonB.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL pressed) {
            dispatch_async(dispatch_get_main_queue(), ^{ [ws _setTestIndicator:ws.testCellB active:pressed]; });
        };
        gp.buttonX.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL pressed) {
            dispatch_async(dispatch_get_main_queue(), ^{ [ws _setTestIndicator:ws.testCellX active:pressed]; });
        };
        gp.buttonY.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL pressed) {
            dispatch_async(dispatch_get_main_queue(), ^{ [ws _setTestIndicator:ws.testCellY active:pressed]; });
        };
        gp.buttonMenu.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL pressed) {
            dispatch_async(dispatch_get_main_queue(), ^{ [ws _setTestIndicator:ws.testCellMenu active:pressed]; });
        };
        if (gp.buttonOptions) {
            gp.buttonOptions.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL pressed) {
                dispatch_async(dispatch_get_main_queue(), ^{ [ws _setTestIndicator:ws.testCellOptions active:pressed]; });
            };
        }
    }
}

- (void)_refreshDrivesPane {
    [_driveRows removeAllObjects];

    NSDictionary<NSNumber *, VICEDisk *> *mounted = _representedSession.mountedDisks;
    NSArray *sortedKeys = [mounted.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (NSNumber *unit in sortedKeys) {
        VICEDisk *disk = mounted[unit];
        VICEDriveRow *row = [[VICEDriveRow alloc] init];
        row.unit     = unit.unsignedIntegerValue;
        row.name     = disk.displayName;
        row.subtitle = [self _subtitleForFormat:disk.diskFormat];
        [_driveRows addObject:row];
    }
    [_drivesTable reloadData];
    _removeDriveButton.enabled = (_driveRows.count > 0);
}

- (NSString *)_subtitleForFormat:(VICEDiskFormat)fmt {
    switch (fmt) {
        case VICEDiskFormat1541: return @"1541 disk image";
        case VICEDiskFormat1571: return @"1571 disk image";
        case VICEDiskFormat1581: return @"1581 disk image";
        case VICEDiskFormat8050: return @"8050 disk image";
        case VICEDiskFormat8250: return @"8250 disk image";
        case VICEDiskFormatP64:  return @"P64 magnetic-flux image";
        default:                 return @"Disk image";
    }
}

// ---------------------------------------------------------------------------
// NSTableViewDataSource + Delegate (drives table + gamepad table)
// ---------------------------------------------------------------------------

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv {
    if ([tv.identifier isEqualToString:@"gamepadTable"]) {
        return (NSInteger)[GCController controllers].count;
    }
    return (NSInteger)_driveRows.count;
}

- (NSView *)tableView:(NSTableView *)tv
   viewForTableColumn:(NSTableColumn *)col
                  row:(NSInteger)row {
    (void)col;

    // --- Gamepad table row ---
    if ([tv.identifier isEqualToString:@"gamepadTable"]) {
        static NSString *gpCellID = @"VICEGamepadCell";
        NSTableCellView *cell = [tv makeViewWithIdentifier:gpCellID owner:self];
        if (!cell) {
            cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, kPanelWidth, 34)];
            cell.identifier = gpCellID;

            NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration
                configurationWithPointSize:18 weight:NSFontWeightLight];
            NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(10, 7, 22, 22)];
            icon.image = [[NSImage imageWithSystemSymbolName:@"gamecontroller"
                                      accessibilityDescription:@"controller"]
                          imageWithSymbolConfiguration:cfg];
            icon.contentTintColor = [NSColor colorWithWhite:0.65 alpha:1.0];
            icon.identifier = @"icon";
            [cell addSubview:icon];

            NSTextField *nameField = [NSTextField labelWithString:@""];
            nameField.font        = [NSFont systemFontOfSize:12.0];
            nameField.textColor   = [NSColor colorWithWhite:0.9 alpha:1.0];
            nameField.frame       = NSMakeRect(40, 10, kPanelWidth - 52, 16);
            nameField.identifier  = @"name";
            [cell addSubview:nameField];
        }

        NSArray<GCController *> *controllers = [GCController controllers];
        if (row < (NSInteger)controllers.count) {
            GCController *c = controllers[(NSUInteger)row];
            NSString *name = c.productCategory ?: c.vendorName ?: @"Game Controller";
            for (NSView *sub in cell.subviews) {
                if ([sub.identifier isEqualToString:@"name"]) {
                    ((NSTextField *)sub).stringValue = name;
                }
            }
        }
        return cell;
    }

    // --- Drives table row ---
    static NSString *cellID = @"VICEDriveCell";
    NSTableCellView *cell = [tv makeViewWithIdentifier:cellID owner:self];
    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, kPanelWidth, 44)];
        cell.identifier = cellID;

        // Drive icon
        NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(10, 10, 28, 28)];
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration
            configurationWithPointSize:22 weight:NSFontWeightLight];
        icon.image = [[NSImage imageWithSystemSymbolName:@"internaldrive"
                                   accessibilityDescription:@"drive"]
                      imageWithSymbolConfiguration:cfg];
        icon.contentTintColor = [NSColor colorWithWhite:0.6 alpha:1.0];
        icon.identifier = @"icon";
        [cell addSubview:icon];

        // Primary label
        NSTextField *nameField = [NSTextField labelWithString:@""];
        nameField.font      = [NSFont boldSystemFontOfSize:13.0];
        nameField.textColor = [NSColor colorWithWhite:0.95 alpha:1.0];
        nameField.frame     = NSMakeRect(46, 22, kPanelWidth - 60, 16);
        nameField.identifier = @"name";
        [cell addSubview:nameField];

        // Subtitle
        NSTextField *subField = [NSTextField labelWithString:@""];
        subField.font      = [NSFont systemFontOfSize:11.0];
        subField.textColor = [NSColor colorWithWhite:0.55 alpha:1.0];
        subField.frame     = NSMakeRect(46, 6, kPanelWidth - 60, 14);
        subField.identifier = @"subtitle";
        [cell addSubview:subField];
    }

    VICEDriveRow *driveRow = _driveRows[(NSUInteger)row];
    // Find and update sub-views by identifier
    for (NSView *sub in cell.subviews) {
        if ([sub.identifier isEqualToString:@"name"]) {
            NSString *unitStr = [NSString stringWithFormat:@"Drive %lu: %@",
                                 (unsigned long)driveRow.unit, driveRow.name];
            ((NSTextField *)sub).stringValue = unitStr;
        } else if ([sub.identifier isEqualToString:@"subtitle"]) {
            ((NSTextField *)sub).stringValue = driveRow.subtitle;
        }
    }
    return cell;
}

- (void)_driveRowSelected:(id)sender {
    _removeDriveButton.enabled = (_drivesTable.selectedRow >= 0);
}

// ---------------------------------------------------------------------------
// Control actions — Gamebox
// ---------------------------------------------------------------------------

- (void)_saveCoverArt:(NSImage *)image {
    VICEGamebox *box = _representedSession.gamebox;
    if (!box) return;

    NSURL *dest = [box.bundleURL URLByAppendingPathComponent:VICEGameboxCoverArtFileName];
    NSData *png = [image TIFFRepresentation];
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:png];
    NSData *pngData = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    [pngData writeToURL:dest atomically:YES];
    [[NSWorkspace sharedWorkspace] setIcon:image forFile:box.bundleURL.path options:0];
}

- (void)_launchPopupChanged:(NSPopUpButton *)sender {
    VICEGamebox *box = _representedSession.gamebox;
    if (!box) return;
    // Index 0 = "Nothing (show a BASIC prompt)" → no autostart
    // Index 1+ = autostart (either generic or a named launcher)
    box.autostartDisk = (sender.indexOfSelectedItem != 0);
    [box saveGameInfo:nil];
}

- (void)_closeAfterExitChanged:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    [_representedSession setGameSetting:@(on) forKey:@"closeAfterExit"];
}

// ---------------------------------------------------------------------------
// Control actions — CPU
// ---------------------------------------------------------------------------

- (void)_cpuSpeedChanged:(NSSlider *)sender {
    NSInteger rawIdx = MIN(MAX(sender.integerValue, 0), (NSInteger)(kSpeedStopCount - 1));
    NSUInteger idx = (NSUInteger)rawIdx;
    NSInteger pct = kSpeedStops[idx];
    _cpuSpeedLabel.stringValue = [NSString stringWithFormat:@"%ld%%", (long)pct];
    _representedSession.emulator.emulationSpeed = pct;
    [_representedSession setGameSetting:@(pct) forKey:VICEGameSettingCPUSpeed];
}

- (void)_tvStandardChanged:(NSPopUpButton *)sender {
    BOOL ntsc = (sender.indexOfSelectedItem == 1);
    [[NSUserDefaults standardUserDefaults] setBool:ntsc forKey:kPrefsUseNTSC];
    _representedSession.emulator.useNTSC = ntsc;
    [_representedSession setGameSetting:@(sender.indexOfSelectedItem) forKey:VICEGameSettingTVStandard];
}

- (void)_sid1ModelChanged:(NSPopUpButton *)sender {
    NSInteger idx = sender.indexOfSelectedItem;
    [[NSUserDefaults standardUserDefaults] setInteger:idx forKey:kPrefsSIDModel];
    _representedSession.emulator.sidModel = (NSUInteger)idx;
    [_representedSession setGameSetting:@(idx) forKey:VICEGameSettingSID1Model];
}

- (void)_stereoSIDToggled:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    if (!on) {
        _tripleSIDCheckbox.state = NSControlStateValueOff;
        _representedSession.emulator.extraSIDCount = 0;
        [_representedSession setGameSetting:@(0) forKey:VICEGameSettingExtraSIDCount];
    } else {
        _representedSession.emulator.extraSIDCount = 1;
        [_representedSession setGameSetting:@(1) forKey:VICEGameSettingExtraSIDCount];
    }
    [self _updateSIDControlStates];
}

- (void)_tripleSIDToggled:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    NSUInteger count = on ? 2 : 1;
    _representedSession.emulator.extraSIDCount = count;
    [_representedSession setGameSetting:@(count) forKey:VICEGameSettingExtraSIDCount];
    [self _updateSIDControlStates];
}

- (void)_sid2ModelChanged:(NSPopUpButton *)sender {
    _representedSession.emulator.sid2Model = (NSUInteger)sender.indexOfSelectedItem;
    [_representedSession setGameSetting:@(sender.indexOfSelectedItem) forKey:VICEGameSettingSID2Model];
}

- (void)_sid3ModelChanged:(NSPopUpButton *)sender {
    _representedSession.emulator.sid3Model = (NSUInteger)sender.indexOfSelectedItem;
    [_representedSession setGameSetting:@(sender.indexOfSelectedItem) forKey:VICEGameSettingSID3Model];
}

- (void)_sid2AddressChanged:(NSPopUpButton *)sender {
    NSArray *addrs = @[@(0xD420), @(0xD500), @(0xDE00), @(0xDF00)];
    NSUInteger idx = (NSUInteger)sender.indexOfSelectedItem;
    if (idx < addrs.count) {
        NSUInteger addr = [addrs[idx] unsignedIntegerValue];
        _representedSession.emulator.sid2Address = addr;
        [_representedSession setGameSetting:@(addr) forKey:VICEGameSettingSID2Address];
    }
}

- (void)_sid3AddressChanged:(NSPopUpButton *)sender {
    NSArray *addrs = @[@(0xD440), @(0xDF00), @(0xDE00)];
    NSUInteger idx = (NSUInteger)sender.indexOfSelectedItem;
    if (idx < addrs.count) {
        NSUInteger addr = [addrs[idx] unsignedIntegerValue];
        _representedSession.emulator.sid3Address = addr;
        [_representedSession setGameSetting:@(addr) forKey:VICEGameSettingSID3Address];
    }
}

- (void)_trueDriveChanged:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kPrefsTrueDrive];
    _representedSession.emulator.trueDriveEmulation = on;
    [_representedSession setGameSetting:@(on) forKey:VICEGameSettingTrueDriveEmulation];
}

- (void)_warpChanged:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kPrefsWarpStartup];
    _representedSession.emulator.warpEnabled = on;
    [_representedSession setGameSetting:@(on) forKey:VICEGameSettingWarpOnStartup];
}

- (void)_sidFilterChanged:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    _representedSession.emulator.sidFilterEnabled = on;
    [_representedSession setGameSetting:@(on) forKey:VICEGameSettingSIDFilter];
}

- (void)_sidSamplingChanged:(NSPopUpButton *)sender {
    NSUInteger method = (NSUInteger)sender.indexOfSelectedItem;
    _representedSession.emulator.sidSamplingMethod = method;
    [_representedSession setGameSetting:@(method) forKey:VICEGameSettingSIDSampling];
}

- (void)_reuChanged:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    _representedSession.emulator.reuEnabled = on;
    _reuSizePopup.enabled = on;
    [_representedSession setGameSetting:@(on) forKey:VICEGameSettingREUEnabled];
}

- (void)_reuSizeChanged:(NSPopUpButton *)sender {
    NSArray<NSNumber *> *sizes = @[@128, @256, @512, @1024, @2048, @4096, @8192, @16384];
    NSUInteger idx = (NSUInteger)sender.indexOfSelectedItem;
    if (idx < sizes.count) {
        NSUInteger kb = sizes[idx].unsignedIntegerValue;
        _representedSession.emulator.reuSize = kb;
        [_representedSession setGameSetting:@(kb) forKey:VICEGameSettingREUSizeKB];
    }
}

// ---------------------------------------------------------------------------
// Control actions — Joystick
// ---------------------------------------------------------------------------

- (void)_keyboardPortChanged:(NSPopUpButton *)sender {
    (void)sender; /* keyboard always routes to C64 matrix — port N/A */
}

- (void)_gamepadPortChanged:(NSPopUpButton *)sender {
    VICEJoystickPort port = (sender.indexOfSelectedItem == 0)
        ? VICEJoystickPort1 : VICEJoystickPort2;
    VICEWindowController *wc =
        (VICEWindowController *)_representedSession.windowControllers.firstObject;
    wc.inputController.gamepadJoystickPort = port;
    [_representedSession setGameSetting:@(sender.indexOfSelectedItem) forKey:VICEGameSettingGamepadPort];
}

- (void)_mouseJoystickChanged:(NSButton *)sender {
    VICEWindowController *wc =
        (VICEWindowController *)_representedSession.windowControllers.firstObject;
    BOOL enabled = sender.state == NSControlStateValueOn;
    wc.inputController.mouseJoystickEnabled = enabled;
    _mousePortPopup.enabled = enabled;
    [_representedSession setGameSetting:@(enabled) forKey:VICEGameSettingMouseJoystick];
}

- (void)_mousePortChanged:(NSPopUpButton *)sender {
    VICEJoystickPort port = (sender.indexOfSelectedItem == 0)
        ? VICEJoystickPort1 : VICEJoystickPort2;
    VICEWindowController *wc =
        (VICEWindowController *)_representedSession.windowControllers.firstObject;
    wc.inputController.mouseJoystickPort = port;
    [_representedSession setGameSetting:@(sender.indexOfSelectedItem) forKey:VICEGameSettingMousePort];
}

- (void)_autoFireChanged:(NSButton *)sender {
    VICEWindowController *wc =
        (VICEWindowController *)_representedSession.windowControllers.firstObject;
    BOOL enabled = sender.state == NSControlStateValueOn;
    wc.inputController.autoFireEnabled = enabled;
    _autoFireSpeedPopup.enabled = enabled;
    [_representedSession setGameSetting:@(enabled) forKey:VICEGameSettingAutoFire];
}

- (void)_autoFireSpeedChanged:(NSPopUpButton *)sender {
    static const NSUInteger rates[] = {4, 8, 15};
    NSUInteger idx = (NSUInteger)MIN(sender.indexOfSelectedItem, 2);
    VICEWindowController *wc =
        (VICEWindowController *)_representedSession.windowControllers.firstObject;
    wc.inputController.autoFireRate = rates[idx];
    [_representedSession setGameSetting:@(rates[idx]) forKey:VICEGameSettingAutoFireRate];
}

// ---------------------------------------------------------------------------
// Control actions — Drives
// ---------------------------------------------------------------------------

- (void)_addDrive:(id)sender {
    (void)sender;
    NSOpenPanel *op = [NSOpenPanel openPanel];
    op.title               = @"Choose a disk image";
    op.allowsMultipleSelection = YES;
    op.allowedFileTypes    = @[@"d64", @"d71", @"d81", @"d80", @"d82",
                                @"g64", @"g71", @"nib", @"x64", @"p64"];
    [op beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK) return;
        for (NSURL *url in op.URLs) {
            VICEDisk *disk = [VICEDisk diskWithURL:url];
            if (!disk) continue;
            NSError *err = nil;
            [self.representedSession mountDisk:disk error:&err];
        }
    }];
}

- (void)_removeDrive:(id)sender {
    (void)sender;
    NSInteger row = _drivesTable.selectedRow;
    if (row < 0 || row >= (NSInteger)_driveRows.count) return;
    VICEDriveRow *driveRow = _driveRows[(NSUInteger)row];
    [_representedSession unmountDiskFromUnit:driveRow.unit];
}

// ---------------------------------------------------------------------------
// Control actions — Video
// ---------------------------------------------------------------------------

- (void)_renderingStyleChanged:(NSPopUpButton *)sender {
    VICEWindowController *wc =
        (VICEWindowController *)_representedSession.windowControllers.firstObject;
    VICERenderingStyle style = (VICERenderingStyle)sender.indexOfSelectedItem;
    wc.renderingView.renderingStyle = style;
    [_representedSession setGameSetting:@(style) forKey:VICEGameSettingRenderingStyle];
}

- (void)_borderModeChanged:(NSPopUpButton *)sender {
    // Popup: 0=Normal, 1=Full, 2=No border → VICE modes: 0, 1, 3
    static const NSUInteger viceModes[] = {0, 1, 3};
    NSUInteger idx = (NSUInteger)MIN(sender.indexOfSelectedItem, 2);
    NSUInteger viceMode = viceModes[idx];
    _representedSession.emulator.borderMode = viceMode;
    [_representedSession setGameSetting:@(viceMode) forKey:VICEGameSettingBorderMode];
}

- (void)_screenshotButtonClicked:(id)sender {
    (void)sender;
    VICEWindowController *wc =
        (VICEWindowController *)_representedSession.windowControllers.firstObject;
    [wc takeScreenshot:sender];
}

// ---------------------------------------------------------------------------
// NSDraggingDestination for drives pane
// ---------------------------------------------------------------------------

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    if (_selectedTab != VICEInspectorTabDrives) return NSDragOperationNone;
    return NSDragOperationCopy;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    if (_selectedTab != VICEInspectorTabDrives) return NO;
    NSPasteboard *pb = sender.draggingPasteboard;
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]] options:@{}];
    BOOL any = NO;
    for (NSURL *url in urls) {
        VICEDisk *disk = [VICEDisk diskWithURL:url];
        if (!disk) continue;
        [_representedSession mountDisk:disk error:nil];
        any = YES;
    }
    return any;
}

// ---------------------------------------------------------------------------
// Blank disk creation
// ---------------------------------------------------------------------------

- (void)_createBlankDisk:(id)sender
{
    (void)sender;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText     = @"Create Blank Disk";
    alert.informativeText =
        @"A formatted 1541 disk will be stored in your C64 Games library "
        @"and mounted on Drive 8.";
    [alert addButtonWithTitle:@"Create"];
    [alert addButtonWithTitle:@"Cancel"];

    // Accessory view: name field + autostart checkbox
    NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 260, 56)];

    NSTextField *nameField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 32, 260, 24)];
    nameField.stringValue       = @"My Programs";
    nameField.placeholderString = @"Disk name";
    [accessory addSubview:nameField];

    NSButton *autostartCheckbox =
        [NSButton checkboxWithTitle:@"LOAD\"*\",8,1 automatically on launch"
                            target:nil
                            action:nil];
    autostartCheckbox.frame = NSMakeRect(2, 4, 260, 22);
    autostartCheckbox.state = NSControlStateValueOff;  // default OFF for blank disks
    [accessory addSubview:autostartCheckbox];

    alert.accessoryView = accessory;

    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse resp) {
        if (resp != NSAlertFirstButtonReturn) return;
        NSString *name = [nameField.stringValue
                          stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (name.length == 0) name = @"My Programs";
        BOOL shouldAutostart = (autostartCheckbox.state == NSControlStateValueOn);

        NSError *err = nil;
        NSURL *diskURL = [self _createBlankGameboxWithDiskName:name
                                                   autostartDisk:shouldAutostart
                                                           error:&err];
        if (!diskURL) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSAlert alertWithError:err ?: [NSError errorWithDomain:NSCocoaErrorDomain
                    code:NSFileWriteUnknownError
                    userInfo:@{NSLocalizedDescriptionKey: @"Could not create disk."}]]
                 runModal];
            });
            return;
        }

        VICEDisk *disk = [VICEDisk diskWithURL:diskURL];
        if (disk && self.representedSession) {
            // Mount silently — never auto-type LOAD on a blank disk
            [self.representedSession mountDisk:disk autoRun:NO error:nil];
        }
    }];
}

- (nullable NSURL *)_createBlankGameboxWithDiskName:(NSString *)name
                                        autostartDisk:(BOOL)shouldAutostart
                                               error:(NSError **)outError
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *home     = [NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES];
    NSURL *gamesDir = [home URLByAppendingPathComponent:@"C64 Games" isDirectory:YES];
    [fm createDirectoryAtURL:gamesDir withIntermediateDirectories:YES attributes:nil error:nil];

    // Find a unique gamebox name
    NSString *boxName = [name stringByAppendingPathExtension:@"vixer"];
    NSURL    *boxURL  = [gamesDir URLByAppendingPathComponent:boxName isDirectory:YES];
    NSUInteger n = 2;
    while ([fm fileExistsAtPath:boxURL.path]) {
        boxName = [[NSString stringWithFormat:@"%@ %lu", name, (unsigned long)n++]
                   stringByAppendingPathExtension:@"vixer"];
        boxURL = [gamesDir URLByAppendingPathComponent:boxName isDirectory:YES];
    }

    // Create gamebox bundle
    VICEGamebox *box = [VICEGamebox gameboxWithURL:boxURL];
    if (!box) {
        if (outError)
            *outError = [NSError errorWithDomain:NSCocoaErrorDomain
                                            code:NSFileWriteUnknownError
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                   @"Could not create gamebox."}];
        return nil;
    }
    box.gameName       = name;
    box.gameIdentifier = [[NSUUID UUID] UUIDString];
    box.autostartDisk  = shouldAutostart;
    [box saveGameInfo:nil];

    // Create Disks/ sub-folder
    NSURL *disksDir = [boxURL URLByAppendingPathComponent:VICEGameboxDisksFolderName
                                               isDirectory:YES];
    [fm createDirectoryAtURL:disksDir withIntermediateDirectories:YES attributes:nil error:nil];

    // Sanitise filename: replace / and : characters
    NSString *safe = [name stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
    safe = [safe stringByReplacingOccurrencesOfString:@":" withString:@"-"];
    NSURL *diskURL = [disksDir URLByAppendingPathComponent:
                      [safe stringByAppendingPathExtension:@"d64"]];

    NSData *d64 = [self _blankD64DataWithName:name];
    if (![d64 writeToURL:diskURL options:NSDataWritingAtomic error:outError]) {
        return nil;
    }
    return diskURL;
}

/// Produce a properly formatted blank 1541 D64 disk image (174,848 bytes).
- (NSData *)_blankD64DataWithName:(NSString *)name
{
    const NSUInteger kTotalSize = 174848;
    const NSUInteger kDirTrack  = 18;    // 1541 directory track

    NSMutableData *data = [NSMutableData dataWithLength:kTotalSize];
    uint8_t *buf = (uint8_t *)data.mutableBytes;

    // ── BAM sector: track 18, sector 0 ──────────────────────────────────────
    NSUInteger bamOff = d64TrackOffset(kDirTrack);
    uint8_t *bam = buf + bamOff;

    bam[0x00] = 0x12;  // directory is on track 18
    bam[0x01] = 0x01;  // first directory sector
    bam[0x02] = 0x41;  // disk format 'A'
    bam[0x03] = 0x00;

    // BAM entries: 4 bytes per track, tracks 1-35 (offsets 0x04–0x8F)
    for (NSUInteger t = 1; t <= 35; t++) {
        NSUInteger sectors = d64SectorsPerTrack(t);
        NSUInteger off     = bamOff + 4 + (t - 1) * 4;

        uint8_t  freeCount = (uint8_t)sectors;
        uint32_t bitmap    = 0;
        for (NSUInteger s = 0; s < sectors; s++) bitmap |= (1u << s);

        if (t == kDirTrack) {
            bitmap    &= ~(1u << 0);  // sector 0 = BAM, in use
            bitmap    &= ~(1u << 1);  // sector 1 = first dir block, in use
            freeCount -= 2;
        }

        buf[off + 0] = freeCount;
        buf[off + 1] = (bitmap >>  0) & 0xFF;
        buf[off + 2] = (bitmap >>  8) & 0xFF;
        buf[off + 3] = (bitmap >> 16) & 0xFF;
    }

    // Disk name — PETSCII uppercase, up to 16 bytes, padded with 0xA0
    memset(bam + 0x90, 0xA0, 16);
    NSString *petName = [name uppercaseString];
    const char *cName = petName.UTF8String;
    NSUInteger nameLen = cName ? MIN(strlen(cName), 16) : 0;
    for (NSUInteger i = 0; i < nameLen; i++) {
        uint8_t c = (uint8_t)cName[i];
        bam[0x90 + i] = (c >= 0x20 && c < 0x7F) ? c : 0x20;
    }

    // Disk ID, DOS version
    bam[0xA0] = 0xA0;  bam[0xA1] = 0xA0;
    bam[0xA2] = 0x41;  // ID byte 1 'A'
    bam[0xA3] = 0x41;  // ID byte 2 'A'
    bam[0xA4] = 0xA0;
    bam[0xA5] = 0x32;  // '2'
    bam[0xA6] = 0x41;  // 'A'
    memset(bam + 0xA7, 0xA0, 256 - 0xA7);

    // ── First directory sector: track 18, sector 1 ────────────────────────
    NSUInteger dirOff  = bamOff + 256;  // next sector on directory track
    buf[dirOff + 0x00] = 0x00;   // no next dir sector
    buf[dirOff + 0x01] = 0xFF;   // end-of-chain marker
    // Remaining 254 bytes stay zero = empty directory entries

    return [data copy];
}

@end
