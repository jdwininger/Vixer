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
#import <GameController/GameController.h>

// ---------------------------------------------------------------------------
// UserDefaults keys (mirror VICEPreferencesController / VICESession)
// ---------------------------------------------------------------------------
static NSString * const kPrefsUseNTSC      = @"VICEPrefsUseNTSC";
static NSString * const kPrefsSIDModel     = @"VICEPrefsSIDModel";
static NSString * const kPrefsTrueDrive    = @"VICEPrefsTrueDriveEmulation";
static NSString * const kPrefsWarpStartup  = @"VICEPrefsWarpOnStartup";

// ---------------------------------------------------------------------------
// Dimensions
// ---------------------------------------------------------------------------
static const CGFloat kPanelWidth      = 316.0;
static const CGFloat kTabBarHeight    =  76.0;
static const CGFloat kContentHeight   = 430.0;   // tall enough for full chip settings
static const CGFloat kPad             =  16.0;

// ---------------------------------------------------------------------------
// Tab indices
// ---------------------------------------------------------------------------
typedef NS_ENUM(NSInteger, VICEInspectorTab) {
    VICEInspectorTabGamebox  = 0,
    VICEInspectorTabCPU      = 1,
    VICEInspectorTabJoystick = 2,
    VICEInspectorTabDrives   = 3,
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

// --- Joystick pane controls ---
@property (nonatomic, strong) NSPopUpButton    *gamepadPortPopup;
@property (nonatomic, strong) NSTextField      *gamepadStatusLabel;
@property (nonatomic, strong) NSTableView      *gamepadTable;
// --- Joystick test indicators ---
@property (nonatomic, strong) NSTextField      *testCellUp;
@property (nonatomic, strong) NSTextField      *testCellDown;
@property (nonatomic, strong) NSTextField      *testCellLeft;
@property (nonatomic, strong) NSTextField      *testCellRight;
@property (nonatomic, strong) NSTextField      *testCellA;   // A = fire
@property (nonatomic, strong) NSTextField      *testCellB;   // B = joystick up

// --- Drives pane controls ---
@property (nonatomic, strong) NSTableView      *drivesTable;
@property (nonatomic, strong) NSButton         *removeDriveButton;
@property (nonatomic, strong) NSMutableArray<VICEDriveRow *> *driveRows;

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
    // Dark blue appearance matching the import wizard palette
    panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    panel.backgroundColor = [NSColor colorWithSRGBRed:0.264 green:0.229 blue:0.204 alpha:1.0];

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

    // --- Tab bar background ---
    CGFloat tabY = totalHeight - kTabBarHeight;
    NSView *tabBar = [[NSView alloc] initWithFrame:NSMakeRect(0, tabY, kPanelWidth, kTabBarHeight)];
    tabBar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    tabBar.wantsLayer = YES;
    tabBar.layer.backgroundColor = [NSColor colorWithSRGBRed:0.314 green:0.204 blue:0.118 alpha:1.0].CGColor;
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
    _contentContainer.layer.backgroundColor = [NSColor colorWithSRGBRed:0.330 green:0.287 blue:0.257 alpha:1.0].CGColor;
    [root addSubview:_contentContainer];

    // --- Tab cells (custom views so icon size is not overridden by button bezel) ---
    NSArray *titles  = @[@"Gamebox", @"CPU", @"Joystick", @"Drives"];
    NSArray *symbols = @[@"square.stack.3d.up.fill",
                         @"cpu",
                         @"gamecontroller.fill",
                         @"externaldrive.fill"];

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
        imgView.contentTintColor = [NSColor colorWithWhite:0.55 alpha:1.0];
        [cell addSubview:imgView];
        [iconViews addObject:imgView];

        NSTextField *lbl = [NSTextField labelWithString:titles[i]];
        lbl.font      = [NSFont systemFontOfSize:10.0 weight:NSFontWeightMedium];
        lbl.textColor = [NSColor colorWithWhite:0.55 alpha:1.0];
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
    NSColor *activeColor   = [NSColor controlAccentColor];
    NSColor *inactiveColor = [NSColor colorWithWhite:0.55 alpha:1.0];
    for (NSInteger i = 0; i < (NSInteger)_tabCells.count; i++) {
        BOOL sel = (i == (NSInteger)tab);
        _tabIconViews[i].contentTintColor  = sel ? activeColor : inactiveColor;
        _tabLabelViews[i].textColor        = sel ? activeColor : inactiveColor;
    }

    // Swap pane
    NSArray *panes = @[_gameboxPane, _cpuPane, _joystickPane, _drivesPane];
    for (NSView *pane in _contentContainer.subviews) {
        [pane removeFromSuperview];
    }
    NSView *active = panes[tab];
    active.frame = _contentContainer.bounds;
    active.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [_contentContainer addSubview:active];

    // Update window title
    NSArray *titles = @[@"Gamebox Inspector", @"CPU Inspector",
                        @"Joystick Inspector", @"Drives Inspector"];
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
    NSView *pane = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kPanelWidth, kContentHeight)];

    CGFloat y = kContentHeight - kPad;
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
    _cpuSpeedSlider.minValue     = 10;
    _cpuSpeedSlider.maxValue     = 500;
    _cpuSpeedSlider.integerValue = 100;
    _cpuSpeedSlider.numberOfTickMarks = 5;  // 10 / 50 / 100 / 200 / 500 (visual only)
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

    // Initial enabled state for collapsed SID rows
    [self _updateSIDControlStates];

    return pane;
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

    // Table that lists connected GCControllers.
    // Wrapped in a scroll view so it handles 0..N controllers cleanly.
    CGFloat tableH = 120.0;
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
    y -= kPad;

    // "No controllers" placeholder shown when table is empty
    _gamepadStatusLabel = [NSTextField wrappingLabelWithString:
        @"No game controllers detected. Connect a controller to your Mac."];
    _gamepadStatusLabel.alignment = NSTextAlignmentCenter;
    _gamepadStatusLabel.textColor = [NSColor colorWithWhite:0.5 alpha:1.0];
    _gamepadStatusLabel.font      = [NSFont systemFontOfSize:12.0];
    _gamepadStatusLabel.frame     = NSMakeRect(kPad, y - 30, kPanelWidth - kPad * 2, 44);
    _gamepadStatusLabel.hidden    = YES;   // shown/hidden by _refreshJoystickPane
    [pane addSubview:_gamepadStatusLabel];

    // --- Section header: Port assignment ---
    y -= 36;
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
    [_gamepadPortPopup selectItemAtIndex:1];  // Port 2 default (most games use port 2)
    [_gamepadPortPopup setTarget:self];
    [_gamepadPortPopup setAction:@selector(_gamepadPortChanged:)];
    [pane addSubview:_gamepadPortPopup];
    y -= 30;

    NSTextField *kbLabel = [NSTextField labelWithString:@"Keyboard arrows always route to the C64."];
    kbLabel.font      = [NSFont systemFontOfSize:11.0];
    kbLabel.textColor = [NSColor colorWithWhite:0.45 alpha:1.0];
    kbLabel.frame     = NSMakeRect(kPad, y - 2, kPanelWidth - kPad * 2, 16);
    [pane addSubview:kbLabel];

    // ---- Section header: Gamepad test ----
    y -= 28;
    NSTextField *testHeader = [NSTextField labelWithString:@"GAMEPAD TEST"];
    testHeader.font      = [NSFont boldSystemFontOfSize:10.0];
    testHeader.textColor = [NSColor colorWithWhite:0.5 alpha:1.0];
    testHeader.frame     = NSMakeRect(kPad, y, kPanelWidth - kPad * 2, 14);
    [pane addSubview:testHeader];

    // D-pad cross + A/B button indicators. Light up green when input is detected.
    const CGFloat cs = 22.0;              // cell size
    const CGFloat gs = 3.0;              // gap between cells
    const CGFloat cL = kPad;             // left col  x (16)
    const CGFloat cC = kPad + cs + gs;   // centre col x (41)
    const CGFloat cR = kPad + 2.0*(cs + gs); // right col x (66)
    const CGFloat bX = cR + cs + 14.0;  // button col x (102)
    CGFloat rowTop = y - 8.0 - cs;      // Up / B row   y
    CGFloat rowMid = rowTop - gs - cs;  // L/C/R / A row y
    CGFloat rowBot = rowMid - gs - cs;  // Down row      y

    _testCellUp    = [self _makeTestIndicator:@"\u2191" inPane:pane atX:cC y:rowTop size:cs];
    _testCellLeft  = [self _makeTestIndicator:@"\u2190" inPane:pane atX:cL y:rowMid size:cs];
    NSTextField *dot = [self _makeTestIndicator:@"\u00b7" inPane:pane atX:cC y:rowMid size:cs];
    dot.layer.backgroundColor = [NSColor colorWithWhite:0.08 alpha:1.0].CGColor;
    _testCellRight = [self _makeTestIndicator:@"\u2192" inPane:pane atX:cR y:rowMid size:cs];
    _testCellDown  = [self _makeTestIndicator:@"\u2193" inPane:pane atX:cC y:rowBot size:cs];
    _testCellB     = [self _makeTestIndicator:@"B" inPane:pane atX:bX y:rowTop size:cs];
    _testCellA     = [self _makeTestIndicator:@"A" inPane:pane atX:bX y:rowMid size:cs];

    NSTextField *legend = [NSTextField labelWithString:@"B = jump up     A = fire"];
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

    // Bottom bar: + – buttons
    NSView *bottomBar = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kPanelWidth, 36)];
    bottomBar.wantsLayer = YES;
    bottomBar.layer.backgroundColor = [NSColor colorWithSRGBRed:0.314 green:0.204 blue:0.118 alpha:1.0].CGColor;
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
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];

    // CPU speed
    NSInteger spd = em ? em.emulationSpeed : 100;
    _cpuSpeedSlider.integerValue = (spd < 10) ? 10 : (spd > 500) ? 500 : spd;
    _cpuSpeedLabel.stringValue   = [NSString stringWithFormat:@"%ld%%", (long)spd];

    // TV standard
    [_tvStandardPopup selectItemAtIndex:[d boolForKey:kPrefsUseNTSC] ? 1 : 0];

    // SID 1
    [_sid1ModelPopup selectItemAtIndex:(NSInteger)[d integerForKey:kPrefsSIDModel]];

    // Extra SIDs
    NSUInteger extra = em ? em.extraSIDCount : 0;
    _stereoSIDCheckbox.state = (extra >= 1) ? NSControlStateValueOn : NSControlStateValueOff;
    _tripleSIDCheckbox.state  = (extra >= 2) ? NSControlStateValueOn : NSControlStateValueOff;
    if (em) {
        [_sid2ModelPopup   selectItemAtIndex:(NSInteger)em.sid2Model];
        [_sid3ModelPopup   selectItemAtIndex:(NSInteger)em.sid3Model];
        // Map address to popup index
        [_sid2AddressPopup selectItemAtIndex:[self _sid2AddressIndex:em.sid2Address]];
        [_sid3AddressPopup selectItemAtIndex:[self _sid3AddressIndex:em.sid3Address]];
    }

    // Checkboxes
    _trueDriveCheckbox.state = [d boolForKey:kPrefsTrueDrive]
        ? NSControlStateValueOn : NSControlStateValueOff;
    _warpCheckbox.state = [d boolForKey:kPrefsWarpStartup]
        ? NSControlStateValueOn : NSControlStateValueOff;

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
        [_gamepadPortPopup selectItemAtIndex:
            (ic.gamepadJoystickPort == VICEJoystickPort1) ? 0 : 1];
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
    [self _setTestIndicator:_testCellA     active:NO];
    [self _setTestIndicator:_testCellB     active:NO];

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
    NSInteger pct = sender.integerValue;
    _cpuSpeedLabel.stringValue = [NSString stringWithFormat:@"%ld%%", (long)pct];
    _representedSession.emulator.emulationSpeed = pct;
}

- (void)_tvStandardChanged:(NSPopUpButton *)sender {
    BOOL ntsc = (sender.indexOfSelectedItem == 1);
    [[NSUserDefaults standardUserDefaults] setBool:ntsc forKey:kPrefsUseNTSC];
    _representedSession.emulator.useNTSC = ntsc;
}

- (void)_sid1ModelChanged:(NSPopUpButton *)sender {
    NSInteger idx = sender.indexOfSelectedItem;
    [[NSUserDefaults standardUserDefaults] setInteger:idx forKey:kPrefsSIDModel];
    _representedSession.emulator.sidModel = (NSUInteger)idx;
}

- (void)_stereoSIDToggled:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    // If disabling stereo, also disable triple
    if (!on) {
        _tripleSIDCheckbox.state = NSControlStateValueOff;
        _representedSession.emulator.extraSIDCount = 0;
    } else {
        _representedSession.emulator.extraSIDCount = 1;
    }
    [self _updateSIDControlStates];
}

- (void)_tripleSIDToggled:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    _representedSession.emulator.extraSIDCount = on ? 2 : 1;
    [self _updateSIDControlStates];
}

- (void)_sid2ModelChanged:(NSPopUpButton *)sender {
    _representedSession.emulator.sid2Model = (NSUInteger)sender.indexOfSelectedItem;
}

- (void)_sid3ModelChanged:(NSPopUpButton *)sender {
    _representedSession.emulator.sid3Model = (NSUInteger)sender.indexOfSelectedItem;
}

- (void)_sid2AddressChanged:(NSPopUpButton *)sender {
    NSArray *addrs = @[@(0xD420), @(0xD500), @(0xDE00), @(0xDF00)];
    NSUInteger idx = (NSUInteger)sender.indexOfSelectedItem;
    if (idx < addrs.count)
        _representedSession.emulator.sid2Address = [addrs[idx] unsignedIntegerValue];
}

- (void)_sid3AddressChanged:(NSPopUpButton *)sender {
    NSArray *addrs = @[@(0xD440), @(0xDF00), @(0xDE00)];
    NSUInteger idx = (NSUInteger)sender.indexOfSelectedItem;
    if (idx < addrs.count)
        _representedSession.emulator.sid3Address = [addrs[idx] unsignedIntegerValue];
}

- (void)_trueDriveChanged:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kPrefsTrueDrive];
    _representedSession.emulator.trueDriveEmulation = on;
}

- (void)_warpChanged:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kPrefsWarpStartup];
    _representedSession.emulator.warpEnabled = on;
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
