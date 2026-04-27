/**
 * VICEAppController.m
 */

#import "VICEAppController.h"
#import "VICESession.h"
#import "VICEDisk.h"
#import "VICEGamebox.h"
#import "VICEEmulator.h"
#import "VICEMetalView.h"
#import "VICEWindowController.h"
#import "VICEPreferencesController.h"
#import "VICEAppController+VICESupportFiles.h"
#import "VICELibraryController.h"

// Tags used to identify menu items for validate
static const NSInteger kMenuTagPause    = 101;
static const NSInteger kMenuTagWarp     = 102;
static const NSInteger kMenuTagNormal   = 201;
static const NSInteger kMenuTagSmooth   = 202;
static const NSInteger kMenuTagCRT      = 203;

@implementation VICEAppController {
    VICELibraryController *_libraryController;
    BOOL _receivedFileAtLaunch;  // set before applicationDidFinishLaunching if Finder opened a file
}

// -------------------------------------------------------------------------
// Library
// -------------------------------------------------------------------------

- (VICELibraryController *)libraryController {
    if (!_libraryController) {
        _libraryController = [[VICELibraryController alloc] init];
    }
    return _libraryController;
}

- (IBAction)showGameLibrary:(nullable id)sender {
    [self.libraryController showLibrary];
}

// -------------------------------------------------------------------------
// NSApplicationDelegate
// -------------------------------------------------------------------------

- (void)applicationWillFinishLaunching:(NSNotification *)notification
{
    // Register preference defaults before any session is created so that
    // boolForKey: returns the intended values even if prefs were never opened.
    [VICEPreferencesController registerDefaults];
    [self _buildMainMenu];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
    // First-launch ROM check — must have ROMs before the library is useful
    if (!self.allC64ROMsInstalled) {
        [VICEPreferencesController openPreferencesOnROMTab];
        return;
    }

    // Retroactively hide the .vixer extension on any existing gameboxes so
    // they display cleanly regardless of when they were created.
    [self _hideExtensionOnExistingGameboxes];

    // If Finder opened a file, application:openFile: or application:openURLs: will
    // have set _receivedFileAtLaunch before this point — skip the welcome window.
    if (!_receivedFileAtLaunch) {
        [self.libraryController showLibrary];
    }
}

- (void)_hideExtensionOnExistingGameboxes
{
    NSURL *gamesFolder = [[[NSFileManager defaultManager]
        URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject
        URLByAppendingPathComponent:@"Vixer/Games" isDirectory:YES];
    // Also check ~/C64 Games/ (the default games location used by VICELibraryController)
    NSArray<NSURL *> *folders = @[
        [[NSURL fileURLWithPath:NSHomeDirectory()]
            URLByAppendingPathComponent:@"C64 Games" isDirectory:YES],
        gamesFolder,
    ];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSURL *folder in folders) {
        NSArray<NSURL *> *contents = [fm contentsOfDirectoryAtURL:folder
                                       includingPropertiesForKeys:@[NSURLHasHiddenExtensionKey]
                                                          options:0
                                                            error:nil];
        for (NSURL *item in contents) {
            if ([item.pathExtension.lowercaseString isEqualToString:@"vixer"]) {
                [item setResourceValue:@YES forKey:NSURLHasHiddenExtensionKey error:nil];
            }
        }
    }
}

- (void)application:(NSApplication *)sender
openURLs:(NSArray<NSURL *> *)urls {
    _receivedFileAtLaunch = YES;
    // Hide the library window immediately — user is opening a file directly.
    if (_libraryController.isWindowLoaded) [_libraryController.window orderOut:nil];
    for (NSURL *url in urls) {
        [self openDocumentWithContentsOfURL:url
                                    display:YES
                          completionHandler:^(NSDocument *d, BOOL wasOpen, NSError *e) {
            if (e) [NSApp presentError:e];
        }];
    }
}

- (BOOL)applicationShouldOpenUntitledFile:(NSApplication *)sender
{
    return NO;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender
{
    return NO;
}

- (BOOL)application:(NSApplication *)sender openFile:(NSString *)filename
{
    _receivedFileAtLaunch = YES;
    if (_libraryController.isWindowLoaded) [_libraryController.window orderOut:nil];
    NSURL *url = [NSURL fileURLWithPath:filename];
    [self openDocumentWithContentsOfURL:url display:YES completionHandler:^(NSDocument *doc,
                                                                             BOOL wasOpen,
                                                                             NSError *error) {
        if (error) { [NSApp presentError:error]; }
    }];
    return YES;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender
{
    for (NSDocument *doc in self.documents) {
        if (doc.isDocumentEdited) { return NSTerminateLater; }
    }
    return NSTerminateNow;
}

// -------------------------------------------------------------------------
// NSDocumentController overrides
// -------------------------------------------------------------------------

- (NSString *)defaultType
{
    return @"com.vixer.gamebox";
}

- (nullable Class)documentClassForType:(NSString *)typeName
{
    return [VICESession class];
}

// -------------------------------------------------------------------------
// Current session
// -------------------------------------------------------------------------

- (nullable VICESession *)currentSession
{
    for (NSDocument *doc in self.documents) {
        if ([doc isKindOfClass:[VICESession class]]) {
            VICESession *s = (VICESession *)doc;
            if (s.isRunning) { return s; }
        }
    }
    return nil;
}

// -------------------------------------------------------------------------
// Main menu (programmatic — no XIB)
// -------------------------------------------------------------------------

- (void)_buildMainMenu
{
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    [NSApp setMainMenu:mainMenu];

    // -- Application menu --
    NSMenuItem *appItem = [mainMenu addItemWithTitle:@"Vixer"
                                              action:nil
                                       keyEquivalent:@""];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Vixer"];
    appItem.submenu = appMenu;

    [appMenu addItemWithTitle:@"About Vixer"
                       action:@selector(openAboutPanel:)
                keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *prefItem = [appMenu addItemWithTitle:@"Preferences…"
                                              action:@selector(openPreferences:)
                                       keyEquivalent:@","];
    prefItem.target = self;

    [appMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *servicesItem = [appMenu addItemWithTitle:@"Services"
                                                  action:nil
                                           keyEquivalent:@""];
    NSMenu *servicesMenu = [[NSMenu alloc] initWithTitle:@"Services"];
    servicesItem.submenu = servicesMenu;
    [NSApp setServicesMenu:servicesMenu];

    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Hide Vixer"
                       action:@selector(hide:)
                keyEquivalent:@"h"];
    NSMenuItem *hideOthers = [appMenu addItemWithTitle:@"Hide Others"
                                                action:@selector(hideOtherApplications:)
                                         keyEquivalent:@"h"];
    hideOthers.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    [appMenu addItemWithTitle:@"Show All"
                       action:@selector(unhideAllApplications:)
                keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Quit Vixer"
                       action:@selector(terminate:)
                keyEquivalent:@"q"];

    // -- File menu --
    NSMenuItem *fileItem = [mainMenu addItemWithTitle:@"File" action:nil keyEquivalent:@""];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
    fileItem.submenu = fileMenu;

    [fileMenu addItemWithTitle:@"Open…"
                        action:@selector(openDocument:)
                 keyEquivalent:@"o"];

    NSMenuItem *libraryItem = [fileMenu addItemWithTitle:@"Game Library"
                                                  action:@selector(showGameLibrary:)
                                           keyEquivalent:@"0"];
    libraryItem.target = self;

    [fileMenu addItem:[NSMenuItem separatorItem]];
    [fileMenu addItemWithTitle:@"Close"
                        action:@selector(performClose:)
                 keyEquivalent:@"w"];

    // -- Emulator menu --
    NSMenuItem *emuItem = [mainMenu addItemWithTitle:@"Emulator" action:nil keyEquivalent:@""];
    NSMenu *emuMenu = [[NSMenu alloc] initWithTitle:@"Emulator"];
    emuItem.submenu = emuMenu;

    NSMenuItem *hardResetItem = [emuMenu addItemWithTitle:@"Hard Reset"
                                                   action:@selector(hardReset:)
                                            keyEquivalent:@"r"];
    hardResetItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    hardResetItem.target = self;

    NSMenuItem *softResetItem = [emuMenu addItemWithTitle:@"Soft Reset"
                                                   action:@selector(softReset:)
                                            keyEquivalent:@"r"];
    softResetItem.target = self;

    [emuMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *pauseItem = [emuMenu addItemWithTitle:@"Pause"
                                               action:@selector(togglePause:)
                                        keyEquivalent:@"p"];
    pauseItem.target = self;
    pauseItem.tag = kMenuTagPause;

    NSMenuItem *warpItem = [emuMenu addItemWithTitle:@"Warp Mode"
                                              action:@selector(toggleWarp:)
                                       keyEquivalent:@"w"];
    warpItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    warpItem.target = self;
    warpItem.tag = kMenuTagWarp;

    [emuMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *insertItem = [emuMenu addItemWithTitle:@"Insert Disk…"
                                                action:@selector(insertDisk:)
                                         keyEquivalent:@"d"];
    insertItem.target = self;

    NSMenuItem *ejectItem = [emuMenu addItemWithTitle:@"Eject Disk"
                                               action:@selector(ejectDisk:)
                                        keyEquivalent:@""];
    ejectItem.target = self;

    [emuMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *saveSnapItem = [emuMenu addItemWithTitle:@"Save Snapshot…"
                                                  action:@selector(saveSnapshot:)
                                           keyEquivalent:@"s"];
    saveSnapItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    saveSnapItem.target = self;

    NSMenuItem *loadSnapItem = [emuMenu addItemWithTitle:@"Load Snapshot…"
                                                  action:@selector(loadSnapshot:)
                                           keyEquivalent:@"l"];
    loadSnapItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    loadSnapItem.target = self;

    // -- View menu --
    NSMenuItem *viewItem = [mainMenu addItemWithTitle:@"View" action:nil keyEquivalent:@""];
    NSMenu *viewMenu = [[NSMenu alloc] initWithTitle:@"View"];
    viewItem.submenu = viewMenu;

    NSMenuItem *normalItem = [viewMenu addItemWithTitle:@"Normal Display"
                                                 action:@selector(setRenderingStyleNormal:)
                                          keyEquivalent:@"1"];
    normalItem.target = self;
    normalItem.tag = kMenuTagNormal;

    NSMenuItem *smoothItem = [viewMenu addItemWithTitle:@"Smooth Display"
                                                 action:@selector(setRenderingStyleSmooth:)
                                          keyEquivalent:@"2"];
    smoothItem.target = self;
    smoothItem.tag = kMenuTagSmooth;

    NSMenuItem *crtItem = [viewMenu addItemWithTitle:@"CRT Display"
                                              action:@selector(setRenderingStyleCRT:)
                                       keyEquivalent:@"3"];
    crtItem.target = self;
    crtItem.tag = kMenuTagCRT;

    [viewMenu addItem:[NSMenuItem separatorItem]];
    [viewMenu addItemWithTitle:@"Enter Full Screen"
                        action:@selector(toggleFullScreen:)
                 keyEquivalent:@"f"];
    [[viewMenu itemWithTitle:@"Enter Full Screen"]
     setKeyEquivalentModifierMask:NSEventModifierFlagControl | NSEventModifierFlagCommand];

    // -- Window menu --
    NSMenuItem *windowItem = [mainMenu addItemWithTitle:@"Window" action:nil keyEquivalent:@""];
    NSMenu *windowMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    windowItem.submenu = windowMenu;
    [NSApp setWindowsMenu:windowMenu];

    [windowMenu addItemWithTitle:@"Minimize"
                          action:@selector(performMiniaturize:)
                   keyEquivalent:@"m"];
    [windowMenu addItemWithTitle:@"Zoom"
                          action:@selector(performZoom:)
                   keyEquivalent:@""];
    [windowMenu addItem:[NSMenuItem separatorItem]];
    [windowMenu addItemWithTitle:@"Bring All to Front"
                          action:@selector(arrangeInFront:)
                   keyEquivalent:@""];
}

// -------------------------------------------------------------------------
// Menu validation
// -------------------------------------------------------------------------

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    VICESession *session = self.currentSession;
    VICEEmulator *emu = session.emulator;
    BOOL hasSession = (session != nil);

    SEL action = item.action;

    if (action == @selector(hardReset:)             ||
        action == @selector(softReset:)             ||
        action == @selector(insertDisk:)            ||
        action == @selector(ejectDisk:)             ||
        action == @selector(saveSnapshot:)          ||
        action == @selector(loadSnapshot:)) {
        return hasSession;
    }

    if (action == @selector(togglePause:)) {
        item.title = (emu.isPaused) ? @"Resume" : @"Pause";
        return hasSession;
    }

    if (action == @selector(toggleWarp:)) {
        item.state = (emu.isWarpEnabled) ? NSControlStateValueOn : NSControlStateValueOff;
        return hasSession;
    }

    if (action == @selector(setRenderingStyleNormal:)  ||
        action == @selector(setRenderingStyleSmooth:)  ||
        action == @selector(setRenderingStyleCRT:)) {
        if (!hasSession) { return NO; }
        VICEWindowController *wc = (VICEWindowController *)session.windowControllers.firstObject;
        VICERenderingStyle current = wc.renderingView.renderingStyle;
        if (action == @selector(setRenderingStyleNormal:))
            item.state = (current == VICERenderingStyleNormal) ? NSControlStateValueOn : NSControlStateValueOff;
        else if (action == @selector(setRenderingStyleSmooth:))
            item.state = (current == VICERenderingStyleSmooth) ? NSControlStateValueOn : NSControlStateValueOff;
        else
            item.state = (current == VICERenderingStyleCRT) ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    }

    return [super validateMenuItem:item];
}

// -------------------------------------------------------------------------
// IBActions — preferences / about
// -------------------------------------------------------------------------

- (IBAction)openBasic:(nullable id)sender
{
    NSError *err = nil;
    [[NSDocumentController sharedDocumentController]
        openUntitledDocumentAndDisplay:YES error:&err];
    if (err) [NSApp presentError:err];
}

// -------------------------------------------------------------------------
// Dock menu
// -------------------------------------------------------------------------

- (NSMenu *)applicationDockMenu:(NSApplication *)sender
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];

    NSMenuItem *libraryItem =
        [[NSMenuItem alloc] initWithTitle:@"Welcome Window"
                                   action:@selector(showGameLibrary:)
                            keyEquivalent:@""];
    libraryItem.target = self;
    [menu addItem:libraryItem];

    NSMenuItem *basicItem =
        [[NSMenuItem alloc] initWithTitle:@"Open C64 BASIC"
                                   action:@selector(openBasic:)
                            keyEquivalent:@""];
    basicItem.target = self;
    [menu addItem:basicItem];

    return menu;
}

// -------------------------------------------------------------------------
// IBActions — preferences / about
// -------------------------------------------------------------------------

- (IBAction)openPreferences:(id)sender
{
    [VICEPreferencesController openPreferences];
}

- (IBAction)openAboutPanel:(nullable id)sender
{
    [NSApp orderFrontStandardAboutPanel:sender];
}

// -------------------------------------------------------------------------
// IBActions — emulator control
// -------------------------------------------------------------------------

- (IBAction)hardReset:(id)sender
{
    [self.currentSession.emulator hardReset];
}

- (IBAction)softReset:(id)sender
{
    [self.currentSession.emulator softReset];
}

- (IBAction)togglePause:(id)sender
{
    [self.currentSession.emulator togglePause];
}

- (IBAction)toggleWarp:(id)sender
{
    VICEEmulator *emu = self.currentSession.emulator;
    emu.warpEnabled = !emu.isWarpEnabled;
}

- (IBAction)insertDisk:(id)sender
{
    VICESession *session = self.currentSession;
    if (!session) return;

    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.title = @"Insert Disk";
    panel.allowedContentTypes = @[];  // accept all (VICE handles unknown types)
    panel.allowsOtherFileTypes = YES;
    panel.message = @"Choose a disk image (.d64, .d71, .d81, .g64) to mount in drive 8.";
    [panel beginSheetModalForWindow:session.windowControllers.firstObject.window
                  completionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK) return;
        VICEDisk *disk = [VICEDisk diskWithURL:panel.URL];
        if (disk) {
            NSError *err = nil;
            [session mountDisk:disk error:&err];
            if (err) [NSApp presentError:err];
        }
    }];
}

- (IBAction)ejectDisk:(id)sender
{
    [self.currentSession unmountDiskFromUnit:8];   // unit 8 is most common
}

- (IBAction)saveSnapshot:(id)sender
{
    VICESession *session = self.currentSession;
    if (!session) return;

    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.title = @"Save Snapshot";
    panel.allowedContentTypes = @[];
    panel.allowsOtherFileTypes = YES;
    panel.nameFieldStringValue = @"snapshot.vsf";
    [panel beginSheetModalForWindow:session.windowControllers.firstObject.window
                  completionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK) return;
        NSError *err = nil;
        [session.emulator saveSnapshotToURL:panel.URL error:&err];
        if (err) [NSApp presentError:err];
    }];
}

- (IBAction)loadSnapshot:(id)sender
{
    VICESession *session = self.currentSession;
    if (!session) return;

    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.title = @"Load Snapshot";
    panel.allowedContentTypes = @[];
    panel.allowsOtherFileTypes = YES;
    panel.message = @"Choose a VICE snapshot file (.vsf) to load.";
    [panel beginSheetModalForWindow:session.windowControllers.firstObject.window
                  completionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK) return;
        NSError *err = nil;
        [session.emulator loadSnapshotFromURL:panel.URL error:&err];
        if (err) [NSApp presentError:err];
    }];
}

// -------------------------------------------------------------------------
// IBActions — rendering style
// -------------------------------------------------------------------------

- (IBAction)setRenderingStyleNormal:(id)sender
{
    [self _setRenderingStyle:VICERenderingStyleNormal];
}

- (IBAction)setRenderingStyleSmooth:(id)sender
{
    [self _setRenderingStyle:VICERenderingStyleSmooth];
}

- (IBAction)setRenderingStyleCRT:(id)sender
{
    [self _setRenderingStyle:VICERenderingStyleCRT];
}

- (void)_setRenderingStyle:(VICERenderingStyle)style
{
    VICESession *session = self.currentSession;
    if (!session) return;
    VICEWindowController *wc = (VICEWindowController *)session.windowControllers.firstObject;
    wc.renderingView.renderingStyle = style;
}

@end
