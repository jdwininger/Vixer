/**
 * VICEPreferencesController.m
 *
 * Preferences window — programmatically built.  Tab view:
 *
 *   [ROMs]  [Emulator]  [Audio]
 *
 * ROMs tab:
 *   • Three VICEROMDropzone widgets (KERNAL · BASIC · CHARGEN)
 *   • Subtitle + help panel (shown when any ROM is missing)
 *   • "Show in Finder…" button
 *   The entire ROM panel is a VICEROMPanelView (NSDraggingDestination)
 *   that forwards drag events to this controller as its dragDelegate.
 *
 * Emulator tab:
 *   • TV Standard popup (PAL / NTSC)
 *   • SID Chip popup (MOS 6581 / MOS 8580)
 *   • True Drive Emulation checkbox
 *   • Warp on Startup checkbox
 *   Settings are stored in NSUserDefaults and read by VICESession when
 *   a new session starts.
 *
 * Audio tab: stub — future use.
 */

#import "VICEPreferencesController.h"
#import "VICEROMDropzone.h"
#import "VICEROMPanelView.h"
#import "VICEROMType.h"
#import "VICEAppController+VICESupportFiles.h"

// -------------------------------------------------------------------------
// UserDefaults keys (also used by VICESession._startEmulation)
// -------------------------------------------------------------------------
NSString * const VICEPrefsUseNTSCKey             = @"VICEPrefsUseNTSC";
NSString * const VICEPrefsSIDModelKey            = @"VICEPrefsSIDModel";
NSString * const VICEPrefsExtraSIDCountKey       = @"VICEPrefsExtraSIDCount";
NSString * const VICEPrefsSID2ModelKey           = @"VICEPrefsSID2Model";
NSString * const VICEPrefsSID2AddressKey         = @"VICEPrefsSID2Address";
NSString * const VICEPrefsSID3ModelKey           = @"VICEPrefsSID3Model";
NSString * const VICEPrefsSID3AddressKey         = @"VICEPrefsSID3Address";
NSString * const VICEPrefsTrueDriveKey           = @"VICEPrefsTrueDriveEmulation";
NSString * const VICEPrefsWarpOnStartupKey       = @"VICEPrefsWarpOnStartup";

// -------------------------------------------------------------------------
// Tab indices
// -------------------------------------------------------------------------
static NSInteger kROMTabIndex      = 0;
static NSInteger kEmulatorTabIndex = 1;
static NSInteger kAudioTabIndex    = 2;

static const CGFloat kDropzoneWidth  = 140.0;
static const CGFloat kDropzoneHeight = 130.0;
static const CGFloat kDropzoneGap    = 16.0;
static const CGFloat kWindowWidth    = 520.0;
static const CGFloat kWindowHeight   = 500.0;

// -------------------------------------------------------------------------
// Private interface
// -------------------------------------------------------------------------

@interface VICEPreferencesController ()

// Tab view
@property (nonatomic, strong) NSTabView *tabView;

// ROM tab widgets
@property (nonatomic, strong) VICEROMDropzone  *kernalDropzone;
@property (nonatomic, strong) VICEROMDropzone  *basicDropzone;
@property (nonatomic, strong) VICEROMDropzone  *chargenDropzone;
@property (nonatomic, strong) NSView           *missingROMHelp;
@property (nonatomic, strong) VICEROMPanelView *romTabView;

// Emulator tab widgets
@property (nonatomic, strong) NSPopUpButton *tvStandardPopup;
@property (nonatomic, strong) NSPopUpButton *sidChipPopup;      // SID 1 model
@property (nonatomic, strong) NSButton      *stereoSIDCheckbox;
@property (nonatomic, strong) NSPopUpButton *sid2ModelPopup;
@property (nonatomic, strong) NSPopUpButton *sid2AddressPopup;
@property (nonatomic, strong) NSButton      *tripleSIDCheckbox;
@property (nonatomic, strong) NSPopUpButton *sid3ModelPopup;
@property (nonatomic, strong) NSPopUpButton *sid3AddressPopup;
@property (nonatomic, strong) NSButton      *trueDriveCheckbox;
@property (nonatomic, strong) NSButton      *warpCheckbox;

@end


// -------------------------------------------------------------------------
// Implementation
// -------------------------------------------------------------------------

@implementation VICEPreferencesController

// -------------------------------------------------------------------------
// Singleton
// -------------------------------------------------------------------------

static VICEPreferencesController *_sharedController = nil;

+ (instancetype)sharedController
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{ _sharedController = [[self alloc] init]; });
    return _sharedController;
}

+ (void)openPreferences
{
    VICEPreferencesController *c = [self sharedController];
    [c showWindow:nil];
    [c.window makeKeyAndOrderFront:nil];
}

+ (void)openPreferencesOnROMTab
{
    VICEPreferencesController *c = [self sharedController];
    [c showWindow:nil];
    [c.window makeKeyAndOrderFront:nil];
    [c.tabView selectTabViewItemAtIndex:kROMTabIndex];
}

// -------------------------------------------------------------------------
// Lifecycle
// -------------------------------------------------------------------------

- (instancetype)init
{
    NSRect contentRect = NSMakeRect(0, 0, kWindowWidth, kWindowHeight);
    NSWindow *win = [[NSWindow alloc]
                     initWithContentRect:contentRect
                               styleMask:NSWindowStyleMaskTitled
                                       | NSWindowStyleMaskClosable
                                       | NSWindowStyleMaskMiniaturizable
                               backing:NSBackingStoreBuffered
                                 defer:NO];
    win.title              = @"Vixer Preferences";
    win.releasedWhenClosed = NO;

    self = [super initWithWindow:win];
    if (!self) return nil;

    [self _registerDefaults];
    [self _buildContent];
    [self _observeROMChanges];
    [self syncROMState];
    [self _syncEmulatorState];

    return self;
}

+ (void)registerDefaults
{
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{
        VICEPrefsUseNTSCKey:       @NO,
        VICEPrefsSIDModelKey:        @0,
        VICEPrefsExtraSIDCountKey:  @0,
        VICEPrefsSID2ModelKey:      @0,
        VICEPrefsSID2AddressKey:    @(0xDE00),
        VICEPrefsSID3ModelKey:      @0,
        VICEPrefsSID3AddressKey:    @(0xDF00),
        VICEPrefsTrueDriveKey:      @YES,
        VICEPrefsWarpOnStartupKey:  @NO,
    }];
}

- (void)_registerDefaults
{
    [VICEPreferencesController registerDefaults];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    VICEAppController *app = (VICEAppController *)[NSApp delegate];
    [app removeObserver:self forKeyPath:@"kernalROMURL"];
    [app removeObserver:self forKeyPath:@"basicROMURL"];
    [app removeObserver:self forKeyPath:@"chargenROMURL"];
}

// -------------------------------------------------------------------------
// UI construction
// -------------------------------------------------------------------------

- (void)_buildContent
{
    NSView *content = self.window.contentView;

    _tabView = [[NSTabView alloc] initWithFrame:NSInsetRect(content.bounds, 12, 12)];
    _tabView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [content addSubview:_tabView];

    // -- ROMs tab --
    NSTabViewItem *romItem = [[NSTabViewItem alloc] initWithIdentifier:@"roms"];
    romItem.label = @"ROMs";
    _romTabView = [self _buildROMTabView];
    romItem.view = _romTabView;
    [_tabView addTabViewItem:romItem];

    // -- Emulator tab --
    NSTabViewItem *emulatorItem = [[NSTabViewItem alloc] initWithIdentifier:@"emulator"];
    emulatorItem.label = @"Emulator";
    emulatorItem.view  = [self _buildEmulatorTabView];
    [_tabView addTabViewItem:emulatorItem];

    // -- Audio tab (stub) --
    NSTabViewItem *audioItem = [[NSTabViewItem alloc] initWithIdentifier:@"audio"];
    audioItem.label = @"Audio";
    NSView *audioView = [[NSView alloc] initWithFrame:NSZeroRect];
    NSTextField *audioLabel = [NSTextField labelWithString:@"Audio settings coming soon."];
    audioLabel.frame = NSMakeRect(16, 16, 300, 24);
    [audioView addSubview:audioLabel];
    audioItem.view = audioView;
    [_tabView addTabViewItem:audioItem];
}

- (VICEROMPanelView *)_buildROMTabView
{
    VICEROMPanelView *panel = [[VICEROMPanelView alloc] initWithFrame:NSZeroRect];
    panel.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    panel.dragDelegate = self;

    // -- Three dropzone widgets in a horizontal stack --
    VICEROMType types[3] = { VICEROMTypeKernal, VICEROMTypeBasic, VICEROMTypeChargen };
    NSMutableArray<VICEROMDropzone *> *dropzones = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        VICEROMDropzone *dz = [[VICEROMDropzone alloc] initWithFrame:NSZeroRect];
        dz.translatesAutoresizingMaskIntoConstraints = NO;
        dz.romType = types[i];
        [dz setTarget:self];
        [dz setAction:@selector(_dropzoneClicked:)];
        [self _addContextMenuToDropzone:dz];
        [dropzones addObject:dz];
    }
    _kernalDropzone  = dropzones[0];
    _basicDropzone   = dropzones[1];
    _chargenDropzone = dropzones[2];

    NSStackView *dzStack = [NSStackView stackViewWithViews:dropzones];
    dzStack.translatesAutoresizingMaskIntoConstraints = NO;
    dzStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    dzStack.spacing = kDropzoneGap;
    [panel addSubview:dzStack];

    for (VICEROMDropzone *dz in dropzones) {
        [NSLayoutConstraint activateConstraints:@[
            [dz.widthAnchor  constraintEqualToConstant:kDropzoneWidth],
            [dz.heightAnchor constraintEqualToConstant:kDropzoneHeight],
        ]];
    }

    // -- Subtitle --
    NSTextField *subtitle = [NSTextField labelWithString:
        @"Drag C64 ROM files onto the targets above, or right-click to choose."];
    subtitle.translatesAutoresizingMaskIntoConstraints = NO;
    subtitle.alignment = NSTextAlignmentCenter;
    subtitle.textColor = [NSColor secondaryLabelColor];
    subtitle.font      = [NSFont systemFontOfSize:11.0];
    [panel addSubview:subtitle];

    // -- Missing-ROM help panel (includes "Show in Finder" button) --
    CGFloat helpWidth = kWindowWidth - 52.0;
    _missingROMHelp = [self _buildMissingROMHelpViewWithWidth:helpWidth];
    _missingROMHelp.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:_missingROMHelp];

    // -- Auto Layout constraints --
    [NSLayoutConstraint activateConstraints:@[
        // Dropzone stack: horizontally centered, 20pt from top
        [dzStack.centerXAnchor constraintEqualToAnchor:panel.centerXAnchor],
        [dzStack.topAnchor     constraintEqualToAnchor:panel.topAnchor constant:20.0],

        // Subtitle: 12pt below the dropzone row, full width with 16pt margins
        [subtitle.topAnchor     constraintEqualToAnchor:dzStack.bottomAnchor constant:12.0],
        [subtitle.leadingAnchor  constraintEqualToAnchor:panel.leadingAnchor  constant:16.0],
        [subtitle.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-16.0],

        // Help panel: 10pt below subtitle, 16pt side margins, fixed height
        [_missingROMHelp.topAnchor      constraintEqualToAnchor:subtitle.bottomAnchor constant:10.0],
        [_missingROMHelp.leadingAnchor  constraintEqualToAnchor:panel.leadingAnchor   constant:16.0],
        [_missingROMHelp.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor  constant:-16.0],
        [_missingROMHelp.heightAnchor   constraintEqualToConstant:96.0],
    ]];

    // Register the panel as the drag destination
    [panel registerForDraggedTypes:@[NSPasteboardTypeFileURL]];

    return panel;
}

- (NSView *)_buildMissingROMHelpViewWithWidth:(CGFloat)width
{
    NSView *help = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, 96)];
    help.wantsLayer = YES;
    help.layer.backgroundColor =
        [NSColor colorWithSRGBRed:0.97 green:0.87 blue:0.30 alpha:0.12].CGColor;
    help.layer.cornerRadius = 6.0;
    help.layer.borderColor  =
        [NSColor colorWithSRGBRed:0.97 green:0.80 blue:0.20 alpha:0.40].CGColor;
    help.layer.borderWidth  = 1.0;

    NSTextField *title = [NSTextField labelWithString:@"ROMs required"];
    title.font             = [NSFont boldSystemFontOfSize:12.0];
    title.frame            = NSMakeRect(12, 70, width - 24, 18);
    title.autoresizingMask = NSViewWidthSizable;
    [help addSubview:title];

    NSTextField *body = [NSTextField wrappingLabelWithString:
        @"Vixer needs three ROM files from a real Commodore 64 to emulate the machine. "
        @"Drag them anywhere onto this tab, or right-click a dropzone to choose a file."];
    body.font             = [NSFont systemFontOfSize:11.0];
    body.frame            = NSMakeRect(12, 38, width - 24, 28);
    body.autoresizingMask = NSViewWidthSizable;
    [help addSubview:body];

    NSButton *finderBtn = [NSButton buttonWithTitle:@"Show in Finder\u2026"
                                             target:self
                                             action:@selector(_showInFinder:)];
    finderBtn.bezelStyle = NSBezelStyleRounded;
    [finderBtn sizeToFit];
    CGFloat btnW = MAX(finderBtn.frame.size.width, 140.0);
    finderBtn.frame            = NSMakeRect(width - btnW - 8, 10, btnW, 22);
    finderBtn.autoresizingMask = NSViewMinXMargin;
    [help addSubview:finderBtn];

    return help;
}

// -------------------------------------------------------------------------
// Emulator settings tab
// -------------------------------------------------------------------------

- (NSView *)_buildEmulatorTabView
{
    NSView *panel = [[NSView alloc] initWithFrame:NSZeroRect];

    CGFloat margin      = 20.0;
    CGFloat checkIndent = 18.0;
    CGFloat subIndent   = 36.0;  // indent for SID 2/3 sub-rows

    // ── Form rows: TV Standard + SID 1 via NSGridView ───────────────────────

    NSTextField *tvLabel = [NSTextField labelWithString:@"TV Standard:"];
    tvLabel.translatesAutoresizingMaskIntoConstraints = NO;
    tvLabel.alignment = NSTextAlignmentRight;
    tvLabel.font = [NSFont systemFontOfSize:13.0];

    _tvStandardPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _tvStandardPopup.translatesAutoresizingMaskIntoConstraints = NO;
    [_tvStandardPopup addItemWithTitle:@"PAL (Europe)"];
    [_tvStandardPopup addItemWithTitle:@"NTSC (USA/Japan)"];
    [_tvStandardPopup setTarget:self];
    [_tvStandardPopup setAction:@selector(_emulatorSettingChanged:)];

    NSTextField *sid1Label = [NSTextField labelWithString:@"SID 1 Chip:"];
    sid1Label.translatesAutoresizingMaskIntoConstraints = NO;
    sid1Label.alignment = NSTextAlignmentRight;
    sid1Label.font = [NSFont systemFontOfSize:13.0];

    _sidChipPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _sidChipPopup.translatesAutoresizingMaskIntoConstraints = NO;
    [_sidChipPopup addItemWithTitle:@"MOS 6581 (original)"];
    [_sidChipPopup addItemWithTitle:@"MOS 8580 (later revision)"];
    [_sidChipPopup setTarget:self];
    [_sidChipPopup setAction:@selector(_emulatorSettingChanged:)];

    NSGridView *formGrid = [NSGridView gridViewWithViews:@[
        @[tvLabel, _tvStandardPopup],
        @[sid1Label, _sidChipPopup],
    ]];
    formGrid.translatesAutoresizingMaskIntoConstraints = NO;
    formGrid.columnSpacing = 8.0;
    formGrid.rowSpacing = 10.0;
    [formGrid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    [formGrid columnAtIndex:1].xPlacement = NSGridCellPlacementLeading;
    [panel addSubview:formGrid];

    // ── SID section header ────────────────────────────────────────────────

    NSTextField *sidHeader = [NSTextField labelWithString:@"ADDITIONAL SID CHIPS"];
    sidHeader.translatesAutoresizingMaskIntoConstraints = NO;
    sidHeader.font      = [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightSemibold];
    sidHeader.textColor = [NSColor colorWithWhite:0.45 alpha:1.0];
    [panel addSubview:sidHeader];

    // ── Second SID (Stereo) ───────────────────────────────────────────────

    _stereoSIDCheckbox = [NSButton checkboxWithTitle:@"Second SID (Stereo)"
                                              target:self
                                              action:@selector(_emulatorSettingChanged:)];
    _stereoSIDCheckbox.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:_stereoSIDCheckbox];

    // SID 2 sub-row: label + model + address
    NSTextField *sid2ModelLabel = [NSTextField labelWithString:@"Model:"];
    sid2ModelLabel.translatesAutoresizingMaskIntoConstraints = NO;
    sid2ModelLabel.alignment = NSTextAlignmentRight;
    sid2ModelLabel.font = [NSFont systemFontOfSize:12.0];
    [panel addSubview:sid2ModelLabel];

    _sid2ModelPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _sid2ModelPopup.translatesAutoresizingMaskIntoConstraints = NO;
    [_sid2ModelPopup addItemWithTitle:@"MOS 6581 (original)"];
    [_sid2ModelPopup addItemWithTitle:@"MOS 8580 (later revision)"];
    [_sid2ModelPopup setTarget:self];
    [_sid2ModelPopup setAction:@selector(_emulatorSettingChanged:)];
    [_sid2ModelPopup setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [panel addSubview:_sid2ModelPopup];

    NSTextField *sid2AddrLabel = [NSTextField labelWithString:@"Address:"];
    sid2AddrLabel.translatesAutoresizingMaskIntoConstraints = NO;
    sid2AddrLabel.alignment = NSTextAlignmentRight;
    sid2AddrLabel.font = [NSFont systemFontOfSize:12.0];
    [panel addSubview:sid2AddrLabel];

    _sid2AddressPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _sid2AddressPopup.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSString *addr in @[@"$D420", @"$D500", @"$DE00", @"$DF00"])
        [_sid2AddressPopup addItemWithTitle:addr];
    [_sid2AddressPopup selectItemAtIndex:2];
    [_sid2AddressPopup setTarget:self];
    [_sid2AddressPopup setAction:@selector(_emulatorSettingChanged:)];
    [panel addSubview:_sid2AddressPopup];

    // SID 2 sub-row stack
    NSStackView *sid2Row = [NSStackView stackViewWithViews:@[sid2ModelLabel, _sid2ModelPopup, sid2AddrLabel, _sid2AddressPopup]];
    sid2Row.translatesAutoresizingMaskIntoConstraints = NO;
    sid2Row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    sid2Row.spacing = 6.0;
    [panel addSubview:sid2Row];

    // ── Third SID (Triple) ────────────────────────────────────────────────

    _tripleSIDCheckbox = [NSButton checkboxWithTitle:@"Third SID (Triple)"
                                              target:self
                                              action:@selector(_emulatorSettingChanged:)];
    _tripleSIDCheckbox.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:_tripleSIDCheckbox];

    NSTextField *sid3ModelLabel = [NSTextField labelWithString:@"Model:"];
    sid3ModelLabel.translatesAutoresizingMaskIntoConstraints = NO;
    sid3ModelLabel.alignment = NSTextAlignmentRight;
    sid3ModelLabel.font = [NSFont systemFontOfSize:12.0];
    [panel addSubview:sid3ModelLabel];

    _sid3ModelPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _sid3ModelPopup.translatesAutoresizingMaskIntoConstraints = NO;
    [_sid3ModelPopup addItemWithTitle:@"MOS 6581 (original)"];
    [_sid3ModelPopup addItemWithTitle:@"MOS 8580 (later revision)"];
    [_sid3ModelPopup setTarget:self];
    [_sid3ModelPopup setAction:@selector(_emulatorSettingChanged:)];
    [_sid3ModelPopup setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [panel addSubview:_sid3ModelPopup];

    NSTextField *sid3AddrLabel = [NSTextField labelWithString:@"Address:"];
    sid3AddrLabel.translatesAutoresizingMaskIntoConstraints = NO;
    sid3AddrLabel.alignment = NSTextAlignmentRight;
    sid3AddrLabel.font = [NSFont systemFontOfSize:12.0];
    [panel addSubview:sid3AddrLabel];

    _sid3AddressPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _sid3AddressPopup.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSString *addr in @[@"$D440", @"$DF00", @"$DE00"])
        [_sid3AddressPopup addItemWithTitle:addr];
    [_sid3AddressPopup selectItemAtIndex:1];
    [_sid3AddressPopup setTarget:self];
    [_sid3AddressPopup setAction:@selector(_emulatorSettingChanged:)];
    [panel addSubview:_sid3AddressPopup];

    NSStackView *sid3Row = [NSStackView stackViewWithViews:@[sid3ModelLabel, _sid3ModelPopup, sid3AddrLabel, _sid3AddressPopup]];
    sid3Row.translatesAutoresizingMaskIntoConstraints = NO;
    sid3Row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    sid3Row.spacing = 6.0;
    [panel addSubview:sid3Row];

    // ── True Drive Emulation ──────────────────────────────────────────────

    _trueDriveCheckbox = [NSButton checkboxWithTitle:@"True Drive Emulation"
                                              target:self
                                              action:@selector(_emulatorSettingChanged:)];
    _trueDriveCheckbox.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:_trueDriveCheckbox];

    NSTextField *trueDriveNote = [NSTextField wrappingLabelWithString:
        @"Required for some copy-protected games \u2014 slightly slower."];
    trueDriveNote.translatesAutoresizingMaskIntoConstraints = NO;
    trueDriveNote.font = [NSFont systemFontOfSize:11.0];
    trueDriveNote.textColor = [NSColor secondaryLabelColor];
    [panel addSubview:trueDriveNote];

    // ── Warp Speed on Startup ─────────────────────────────────────────────

    _warpCheckbox = [NSButton checkboxWithTitle:@"Warp Speed on Startup"
                                         target:self
                                         action:@selector(_emulatorSettingChanged:)];
    _warpCheckbox.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:_warpCheckbox];

    NSTextField *warpNote = [NSTextField wrappingLabelWithString:
        @"Runs as fast as possible until you turn it off \u2014 useful for loading."];
    warpNote.translatesAutoresizingMaskIntoConstraints = NO;
    warpNote.font = [NSFont systemFontOfSize:11.0];
    warpNote.textColor = [NSColor secondaryLabelColor];
    [panel addSubview:warpNote];

    // ── Footer ────────────────────────────────────────────────────────────

    NSTextField *restartNote = [NSTextField wrappingLabelWithString:
        @"Changes take effect the next time a game is opened."];
    restartNote.translatesAutoresizingMaskIntoConstraints = NO;
    restartNote.font = [NSFont systemFontOfSize:11.0];
    restartNote.textColor = [NSColor tertiaryLabelColor];
    [panel addSubview:restartNote];

    // ── Auto Layout ───────────────────────────────────────────────────────

    [NSLayoutConstraint activateConstraints:@[
        // Form grid: centred, near top
        [formGrid.centerXAnchor constraintEqualToAnchor:panel.centerXAnchor],
        [formGrid.topAnchor     constraintEqualToAnchor:panel.topAnchor constant:20.0],

        // SID section header: 12pt below grid, left-aligned with grid
        [sidHeader.topAnchor     constraintEqualToAnchor:formGrid.bottomAnchor constant:12.0],
        [sidHeader.leadingAnchor constraintEqualToAnchor:formGrid.leadingAnchor],

        // Stereo checkbox: 6pt below header
        [_stereoSIDCheckbox.topAnchor     constraintEqualToAnchor:sidHeader.bottomAnchor constant:6.0],
        [_stereoSIDCheckbox.leadingAnchor constraintEqualToAnchor:formGrid.leadingAnchor],

        // SID 2 sub-row: indented under stereo checkbox, clamped to right margin
        [sid2Row.topAnchor      constraintEqualToAnchor:_stereoSIDCheckbox.bottomAnchor constant:5.0],
        [sid2Row.leadingAnchor  constraintEqualToAnchor:_stereoSIDCheckbox.leadingAnchor constant:subIndent],
        [sid2Row.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-margin],
        [_sid2AddressPopup.widthAnchor constraintEqualToConstant:72.0],

        // Triple SID checkbox: 8pt below SID 2 row
        [_tripleSIDCheckbox.topAnchor     constraintEqualToAnchor:sid2Row.bottomAnchor constant:8.0],
        [_tripleSIDCheckbox.leadingAnchor constraintEqualToAnchor:formGrid.leadingAnchor],

        // SID 3 sub-row: indented under triple checkbox, clamped to right margin
        [sid3Row.topAnchor      constraintEqualToAnchor:_tripleSIDCheckbox.bottomAnchor constant:5.0],
        [sid3Row.leadingAnchor  constraintEqualToAnchor:_tripleSIDCheckbox.leadingAnchor constant:subIndent],
        [sid3Row.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-margin],
        [_sid3AddressPopup.widthAnchor constraintEqualToConstant:72.0],

        // True Drive checkbox: 14pt below SID 3 row
        [_trueDriveCheckbox.topAnchor     constraintEqualToAnchor:sid3Row.bottomAnchor constant:14.0],
        [_trueDriveCheckbox.leadingAnchor constraintEqualToAnchor:formGrid.leadingAnchor],

        [trueDriveNote.topAnchor      constraintEqualToAnchor:_trueDriveCheckbox.bottomAnchor constant:2.0],
        [trueDriveNote.leadingAnchor  constraintEqualToAnchor:_trueDriveCheckbox.leadingAnchor constant:checkIndent],
        [trueDriveNote.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-margin],

        // Warp checkbox
        [_warpCheckbox.topAnchor     constraintEqualToAnchor:trueDriveNote.bottomAnchor constant:14.0],
        [_warpCheckbox.leadingAnchor constraintEqualToAnchor:formGrid.leadingAnchor],

        [warpNote.topAnchor      constraintEqualToAnchor:_warpCheckbox.bottomAnchor constant:2.0],
        [warpNote.leadingAnchor  constraintEqualToAnchor:_warpCheckbox.leadingAnchor constant:checkIndent],
        [warpNote.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-margin],

        // Footer
        [restartNote.bottomAnchor   constraintEqualToAnchor:panel.bottomAnchor constant:-12.0],
        [restartNote.leadingAnchor  constraintEqualToAnchor:panel.leadingAnchor constant:margin],
        [restartNote.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-margin],
    ]];

    [self _updateSIDControlStates];
    return panel;
}

- (void)_updateSIDControlStates
{
    BOOL hasStereo = (_stereoSIDCheckbox.state == NSControlStateValueOn);
    BOOL hasTriple = (_tripleSIDCheckbox.state == NSControlStateValueOn);

    _sid2ModelPopup.enabled    = hasStereo;
    _sid2AddressPopup.enabled  = hasStereo;
    _tripleSIDCheckbox.enabled = hasStereo;

    _sid3ModelPopup.enabled    = hasStereo && hasTriple;
    _sid3AddressPopup.enabled  = hasStereo && hasTriple;
}

- (NSTextField *)_labelWithString:(NSString *)s frame:(NSRect)frame
{
    NSTextField *tf = [NSTextField labelWithString:s];
    tf.frame     = frame;
    tf.alignment = NSTextAlignmentRight;
    tf.font      = [NSFont systemFontOfSize:13.0];
    return tf;
}

// -------------------------------------------------------------------------
// Emulator settings sync
// -------------------------------------------------------------------------

- (void)_syncEmulatorState
{
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [_tvStandardPopup  selectItemAtIndex:[ud boolForKey:VICEPrefsUseNTSCKey] ? 1 : 0];
    [_sidChipPopup     selectItemAtIndex:(NSInteger)[ud integerForKey:VICEPrefsSIDModelKey]];

    NSUInteger extra = (NSUInteger)[ud integerForKey:VICEPrefsExtraSIDCountKey];
    _stereoSIDCheckbox.state = (extra >= 1) ? NSControlStateValueOn : NSControlStateValueOff;
    _tripleSIDCheckbox.state  = (extra >= 2) ? NSControlStateValueOn : NSControlStateValueOff;

    [_sid2ModelPopup selectItemAtIndex:(NSInteger)[ud integerForKey:VICEPrefsSID2ModelKey]];
    [_sid3ModelPopup selectItemAtIndex:(NSInteger)[ud integerForKey:VICEPrefsSID3ModelKey]];

    // Map stored address value to popup index for SID 2
    NSArray *sid2Addrs = @[@(0xD420), @(0xD500), @(0xDE00), @(0xDF00)];
    NSUInteger sid2Addr = (NSUInteger)[ud integerForKey:VICEPrefsSID2AddressKey];
    NSUInteger sid2Idx = [sid2Addrs indexOfObject:@(sid2Addr)];
    [_sid2AddressPopup selectItemAtIndex:(sid2Idx == NSNotFound) ? 2 : (NSInteger)sid2Idx];

    // Map stored address value to popup index for SID 3
    NSArray *sid3Addrs = @[@(0xD440), @(0xDF00), @(0xDE00)];
    NSUInteger sid3Addr = (NSUInteger)[ud integerForKey:VICEPrefsSID3AddressKey];
    NSUInteger sid3Idx = [sid3Addrs indexOfObject:@(sid3Addr)];
    [_sid3AddressPopup selectItemAtIndex:(sid3Idx == NSNotFound) ? 1 : (NSInteger)sid3Idx];

    _trueDriveCheckbox.state = [ud boolForKey:VICEPrefsTrueDriveKey]     ? NSControlStateValueOn : NSControlStateValueOff;
    _warpCheckbox.state      = [ud boolForKey:VICEPrefsWarpOnStartupKey] ? NSControlStateValueOn : NSControlStateValueOff;

    [self _updateSIDControlStates];
}

- (IBAction)_emulatorSettingChanged:(id)sender
{
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setBool:(_tvStandardPopup.indexOfSelectedItem == 1)              forKey:VICEPrefsUseNTSCKey];
    [ud setInteger:_sidChipPopup.indexOfSelectedItem                     forKey:VICEPrefsSIDModelKey];
    [ud setBool:(_trueDriveCheckbox.state == NSControlStateValueOn)      forKey:VICEPrefsTrueDriveKey];
    [ud setBool:(_warpCheckbox.state      == NSControlStateValueOn)      forKey:VICEPrefsWarpOnStartupKey];

    // Extra SID count: stereo = 1, triple = 2, mono = 0
    BOOL hasStereo = (_stereoSIDCheckbox.state == NSControlStateValueOn);
    BOOL hasTriple = (_tripleSIDCheckbox.state == NSControlStateValueOn);
    NSUInteger extraCount = hasStereo ? (hasTriple ? 2 : 1) : 0;
    if (!hasStereo) _tripleSIDCheckbox.state = NSControlStateValueOff;  // cascade off
    [ud setInteger:(NSInteger)extraCount forKey:VICEPrefsExtraSIDCountKey];

    [ud setInteger:_sid2ModelPopup.indexOfSelectedItem forKey:VICEPrefsSID2ModelKey];
    [ud setInteger:_sid3ModelPopup.indexOfSelectedItem forKey:VICEPrefsSID3ModelKey];

    NSArray *sid2Addrs = @[@(0xD420), @(0xD500), @(0xDE00), @(0xDF00)];
    NSUInteger s2i = (NSUInteger)_sid2AddressPopup.indexOfSelectedItem;
    if (s2i < sid2Addrs.count) [ud setInteger:[sid2Addrs[s2i] integerValue] forKey:VICEPrefsSID2AddressKey];

    NSArray *sid3Addrs = @[@(0xD440), @(0xDF00), @(0xDE00)];
    NSUInteger s3i = (NSUInteger)_sid3AddressPopup.indexOfSelectedItem;
    if (s3i < sid3Addrs.count) [ud setInteger:[sid3Addrs[s3i] integerValue] forKey:VICEPrefsSID3AddressKey];

    [ud synchronize];
    [self _updateSIDControlStates];
}

// -------------------------------------------------------------------------
// ROM state sync
// -------------------------------------------------------------------------

- (void)syncROMState
{
    VICEAppController *app = (VICEAppController *)[NSApp delegate];
    _kernalDropzone.installed  = (app.kernalROMURL  != nil);
    _basicDropzone.installed   = (app.basicROMURL   != nil);
    _chargenDropzone.installed = (app.chargenROMURL != nil);
    _missingROMHelp.hidden = app.allC64ROMsInstalled;
}

- (void)_observeROMChanges
{
    VICEAppController *app = (VICEAppController *)[NSApp delegate];
    [app addObserver:self forKeyPath:@"kernalROMURL"  options:0 context:NULL];
    [app addObserver:self forKeyPath:@"basicROMURL"   options:0 context:NULL];
    [app addObserver:self forKeyPath:@"chargenROMURL" options:0 context:NULL];
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                       ofObject:(id)object
                         change:(NSDictionary *)change
                        context:(void *)context
{
    dispatch_async(dispatch_get_main_queue(), ^{
        [self syncROMState];
    });
}

// -------------------------------------------------------------------------
// Dropzone actions
// -------------------------------------------------------------------------

- (void)_dropzoneClicked:(VICEROMDropzone *)sender
{
    // Single-click on a dropzone opens a file picker for that ROM type
    [self _openFilePicker:sender];
}

- (void)_addContextMenuToDropzone:(VICEROMDropzone *)dropzone
{
    NSMenu *menu = [[NSMenu alloc] init];
    NSMenuItem *choose = [[NSMenuItem alloc] initWithTitle:@"Choose file…"
                                                    action:@selector(_openFilePicker:)
                                             keyEquivalent:@""];
    choose.target = self;
    [menu addItem:choose];

    NSMenuItem *finder = [[NSMenuItem alloc] initWithTitle:@"Show ROMs in Finder"
                                                    action:@selector(_showInFinder:)
                                             keyEquivalent:@""];
    finder.target = self;
    [menu addItem:finder];

    dropzone.menu = menu;
}

- (void)_openFilePicker:(id)sender
{
    VICEROMDropzone *dz = [sender isKindOfClass:[VICEROMDropzone class]] ? sender : nil;

    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles      = YES;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = YES;
    panel.message = dz
        ? [NSString stringWithFormat:@"Choose your %@ ROM file.", VICEROMTypeName(dz.romType)]
        : @"Choose your C64 ROM files (KERNAL, BASIC, CHARGEN).";

    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK) return;
        NSError *err = nil;
        VICEAppController *app = (VICEAppController *)[NSApp delegate];
        BOOL ok = [app importC64ROMsFromURLs:panel.URLs error:&err];
        if (!ok && err) {
            [self presentError:err modalForWindow:self.window delegate:nil
               didPresentSelector:NULL contextInfo:NULL];
        }
    }];
}

- (IBAction)_showInFinder:(id)sender
{
    VICEAppController *app = (VICEAppController *)[NSApp delegate];
    [app showC64ROMsInFinder:sender];
}

// -------------------------------------------------------------------------
// VICEROMPanelViewDragDelegate  (NSDraggingDestination forwarded from the view)
// -------------------------------------------------------------------------

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender
{
    NSPasteboard *pb = [sender draggingPasteboard];
    BOOL hasFiles = [pb canReadObjectForClasses:@[[NSURL class]]
                                        options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (!hasFiles) return NSDragOperationNone;

    // Identify which ROM(s) are being dragged and highlight the matching slot(s)
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]]
                                               options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    [self _highlightDropzonesForURLs:urls on:YES];
    return NSDragOperationCopy;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender
{
    [self _clearAllHighlights];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender
{
    return YES;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender
{
    [self _clearAllHighlights];

    NSPasteboard *pb = [sender draggingPasteboard];
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]]
                                               options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];

    NSError *err = nil;
    VICEAppController *app = (VICEAppController *)[NSApp delegate];
    BOOL ok = [app importC64ROMsFromURLs:urls error:&err];

    if (!ok && err) {
        [self presentError:err modalForWindow:self.window delegate:nil
           didPresentSelector:NULL contextInfo:NULL];
    }
    return ok;
}

// -------------------------------------------------------------------------
// Highlight helpers
// -------------------------------------------------------------------------

- (void)_highlightDropzonesForURLs:(NSArray<NSURL *> *)urls on:(BOOL)on
{
    // Collect identified types
    NSMutableSet<NSNumber *> *types = [NSMutableSet set];
    for (NSURL *url in urls) {
        VICEROMType t = VICEROMTypeForURL(url, nil);
        if (t != VICEROMTypeUnknown) [types addObject:@(t)];
    }

    // If we couldn't identify any (e.g. only folders dropped), highlight all
    BOOL highlightAll = types.count == 0;

    _kernalDropzone.highlighted  = on && (highlightAll || [types containsObject:@(VICEROMTypeKernal)]);
    _basicDropzone.highlighted   = on && (highlightAll || [types containsObject:@(VICEROMTypeBasic)]);
    _chargenDropzone.highlighted = on && (highlightAll || [types containsObject:@(VICEROMTypeChargen)]);
}

- (void)_clearAllHighlights
{
    _kernalDropzone.highlighted  = NO;
    _basicDropzone.highlighted   = NO;
    _chargenDropzone.highlighted = NO;
}

@end
