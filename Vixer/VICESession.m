/**
 * VICESession.m
 */

#import "VICESession.h"
#import "VICEEmulator.h"
#import "VICEGamebox.h"
#import "VICEDisk.h"
#import "VICEWindowController.h"
#import "VICEInspectorController.h"
#import "VICEAppController+VICESupportFiles.h"
#import "VICEAppController.h"
#import "VICELibraryController.h"

// User-default keys (also defined in VICEPreferencesController.m)
static NSString * const VICEPrefsUseNTSCKey          = @"VICEPrefsUseNTSC";
static NSString * const VICEPrefsSIDModelKey         = @"VICEPrefsSIDModel";
static NSString * const VICEPrefsExtraSIDCountKey    = @"VICEPrefsExtraSIDCount";
static NSString * const VICEPrefsSID2ModelKey        = @"VICEPrefsSID2Model";
static NSString * const VICEPrefsSID2AddressKey      = @"VICEPrefsSID2Address";
static NSString * const VICEPrefsSID3ModelKey        = @"VICEPrefsSID3Model";
static NSString * const VICEPrefsSID3AddressKey      = @"VICEPrefsSID3Address";
static NSString * const VICEPrefsTrueDriveKey        = @"VICEPrefsTrueDriveEmulation";
static NSString * const VICEPrefsWarpOnStartupKey    = @"VICEPrefsWarpOnStartup";

static NSString * const VICESessionSettingsDefaultsPrefix = @"com.vixer.gameSettings.";

// -------------------------------------------------------------------------
// Per-gamebox setting key definitions
// -------------------------------------------------------------------------

NSString * const VICEGameSettingCPUSpeed           = @"cpuSpeed";
NSString * const VICEGameSettingTVStandard         = @"tvStandard";
NSString * const VICEGameSettingSID1Model          = @"sid1Model";
NSString * const VICEGameSettingExtraSIDCount      = @"extraSIDCount";
NSString * const VICEGameSettingSID2Model          = @"sid2Model";
NSString * const VICEGameSettingSID2Address        = @"sid2Address";
NSString * const VICEGameSettingSID3Model          = @"sid3Model";
NSString * const VICEGameSettingSID3Address        = @"sid3Address";
NSString * const VICEGameSettingTrueDriveEmulation = @"trueDriveEmulation";
NSString * const VICEGameSettingWarpOnStartup      = @"warpOnStartup";
NSString * const VICEGameSettingSIDFilter          = @"sidFilter";
NSString * const VICEGameSettingSIDSampling        = @"sidSampling";
NSString * const VICEGameSettingREUEnabled         = @"reuEnabled";
NSString * const VICEGameSettingREUSizeKB          = @"reuSizeKB";
NSString * const VICEGameSettingRenderingStyle     = @"renderingStyle";
NSString * const VICEGameSettingBorderMode         = @"borderMode";
NSString * const VICEGameSettingGamepadPort        = @"gamepadPort";
NSString * const VICEGameSettingMouseJoystick      = @"mouseJoystick";
NSString * const VICEGameSettingMousePort          = @"mousePort";
NSString * const VICEGameSettingAutoFire           = @"autoFire";
NSString * const VICEGameSettingAutoFireRate       = @"autoFireRate";

// -------------------------------------------------------------------------
// Private interface
// -------------------------------------------------------------------------

@interface VICESession ()
@property (nonatomic, readwrite) VICEEmulator   *emulator;
@property (nonatomic, readwrite, nullable) VICEGamebox *gamebox;
@property (nonatomic, readwrite, getter=isRunning) BOOL running;
@property (nonatomic) NSMutableDictionary<NSNumber *, VICEDisk *> *mountedDisksInternal;
// Additional bundled disks (beyond the autostart disk) to mount on drives 9–11 at startup.
@property (nonatomic) NSArray<NSURL *> *additionalDiskURLs;
@end


// -------------------------------------------------------------------------
// Implementation
// -------------------------------------------------------------------------

@implementation VICESession

- (instancetype)init
{
    self = [super init];
    if (self) {
        _emulator = [[VICEEmulator alloc] init];
        _emulator.delegate = self;
        _mountedDisksInternal = [NSMutableDictionary dictionary];
    }
    return self;
}

// -------------------------------------------------------------------------
// NSDocument overrides
// -------------------------------------------------------------------------

/**
 * Called when the document is opened from a file URL  (either a .vixer
 * gamebox or a bare disk/tape/cartridge image).
 */
- (BOOL)readFromURL:(NSURL *)url
             ofType:(NSString *)typeName
              error:(NSError **)outError
{
    // .vixer package → gamebox
    if ([url.pathExtension.lowercaseString isEqualToString:@"vixer"]) {
        _gamebox = [VICEGamebox gameboxWithURL:url];
        if (!_gamebox) {
            if (outError) *outError = [NSError errorWithDomain:NSCocoaErrorDomain
                                                          code:NSFileReadCorruptFileError
                                                      userInfo:nil];
            return NO;
        }
    } else {
        // Bare file — wrap in a temporary session
        _targetURL = [url copy];
    }
    return YES;
}

- (void)makeWindowControllers
{
    VICEWindowController *wc = [[VICEWindowController alloc] init];
    [self addWindowController:wc];
    [wc wireSession:self];   // connect inputController.session (windowDidLoad never fires)

    // Bind the inspector to this session when it becomes the active document
    [VICEInspectorController sharedController].representedSession = self;

    // A game session window is about to appear — ensure the library/welcome window
    // is not shown on top of it.  This is the reliable hide point regardless of
    // whether application:openFile: fires before or after applicationDidFinishLaunching:.
    VICEAppController *app = (VICEAppController *)[NSDocumentController sharedDocumentController];
    if (app.libraryController.isWindowLoaded) {
        [app.libraryController.window orderOut:nil];
    }

    // Start emulation now that the window infrastructure is ready.
    [self startEmulation];
}

- (void)startEmulation
{
    [self _startEmulation];
}


// -------------------------------------------------------------------------
// Emulation lifecycle
// -------------------------------------------------------------------------

- (void)_startEmulation
{
    // Apply NSUserDefaults preferences to the emulator before starting.
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

    // VICE expects -directory to point to a parent that contains a "C64/"
    // subfolder (it searches <directory>/C64/kernal, etc.).  The bundled
    // Resources/ROM/C64/ directory has ROMs + palettes + all data files.
    NSURL *romsURL = [[NSBundle mainBundle].resourceURL URLByAppendingPathComponent:@"ROM" isDirectory:YES];

    // Per-game configuration if available
    if (_gamebox) {
        NSURL *config = [_gamebox.bundleURL URLByAppendingPathComponent:@"vice.cfg"];
        if ([[NSFileManager defaultManager] fileExistsAtPath:config.path]) {
            _emulator.configurationURL = config;
        }
    }

    // Set the autostart image (or attach-only image) so VICE handles
    // disk attachment after machine_init() — safe from drive-not-ready crashes.
    if (_gamebox) {
        NSDictionary *launcher = _gamebox.defaultLauncher;
        NSString *diskRelPath  = launcher[VICELauncherDiskRelativePathKey];
        NSString *crtRelPath   = launcher[VICELauncherCartridgeRelativePathKey];
        NSString *prgRelPath   = launcher[VICELauncherProgramRelativePathKey];
        NSURL *diskURL;
        if (prgRelPath) {
            // .prg / .p00 — VICE autostart_autodetect handles these natively.
            NSURL *prgURL = [_gamebox.bundleURL URLByAppendingPathComponent:prgRelPath];
            _emulator.autostartURL = prgURL;
            [self _trackAutostartURL:prgURL forUnit:VICEDriveUnit8];
            goto doneSettingAutostart;
        } else if (diskRelPath) {
            diskURL = [_gamebox.bundleURL URLByAppendingPathComponent:diskRelPath];
        } else if (crtRelPath) {
            // Cartridges always autostart regardless of autostartDisk
            _emulator.autostartURL = [_gamebox.bundleURL URLByAppendingPathComponent:crtRelPath];
            [self _trackAutostartURL:_emulator.autostartURL forUnit:VICEDriveUnit8];
            goto doneSettingAutostart;
        } else {
            diskURL = _gamebox.bundledDiskURLs.firstObject;
            if (!diskURL) {
                // Cartridge fallback
                NSURL *crtURL = _gamebox.bundledCartridgeURLs.firstObject;
                if (crtURL) {
                    _emulator.autostartURL = crtURL;
                    [self _trackAutostartURL:crtURL forUnit:VICEDriveUnit8];
                }
                goto doneSettingAutostart;
            }
        }
        if (diskURL) {
            if (_gamebox.autostartDisk) {
                _emulator.autostartURL = diskURL;
                [self _trackAutostartURL:diskURL forUnit:VICEDriveUnit8];
            } else {
                // User wants a BASIC prompt with the disk ready in drive 8.
                _emulator.attachDiskURL = diskURL;
                [self _trackAutostartURL:diskURL forUnit:VICEDriveUnit8];
            }
        }
        doneSettingAutostart:;
    } else if (_targetURL) {
        _emulator.autostartURL = _targetURL;
        [self _trackAutostartURL:_targetURL forUnit:VICEDriveUnit8];
    }

    // Collect additional bundled disks (all disks except the primary drive-8 disk)
    // so they can be pre-mounted in drives 9–11 for easy swapping.
    self.additionalDiskURLs = nil;
    if (_gamebox) {
        NSArray<NSURL *> *allDisks = _gamebox.bundledDiskURLs;
        NSURL *primaryURL = _emulator.autostartURL ?: _emulator.attachDiskURL;
        if (allDisks.count > 1 && primaryURL) {
            NSMutableArray<NSURL *> *extra = [NSMutableArray array];
            for (NSURL *u in allDisks) {
                if (![u.path isEqualToString:primaryURL.path])
                    [extra addObject:u];
            }
            if (extra.count) self.additionalDiskURLs = [extra copy];
        }
    }

    VICEEmulator *existing = [VICEEmulator currentEmulator];
    if (existing) {
        // VICE cannot be restarted in-process once machine_shutdown() has been
        // called.  Reuse the running instance: swap the delegate so this session
        // receives frame callbacks, then power-cycle to load the new content.
        // Capture the autostart URL before we discard the placeholder emulator.
        NSURL *pendingAutostart = _emulator.autostartURL;
        NSURL *pendingAttach    = _emulator.attachDiskURL;
        _emulator = existing;
        _emulator.delegate = self;
        _emulator.useNTSC            = [self _boolSettingForGameboxKey:VICEGameSettingTVStandard
                                                              globalKey:VICEPrefsUseNTSCKey
                                                           defaultValue:NO];
        _emulator.sidModel           = (NSUInteger)[self _intSettingForGameboxKey:VICEGameSettingSID1Model
                                                                         globalKey:VICEPrefsSIDModelKey
                                                                      defaultValue:0];
        _emulator.extraSIDCount      = (NSUInteger)[self _intSettingForGameboxKey:VICEGameSettingExtraSIDCount
                                                                         globalKey:VICEPrefsExtraSIDCountKey
                                                                      defaultValue:0];
        if (_emulator.extraSIDCount >= 1) {
            _emulator.sid2Model   = (NSUInteger)[self _intSettingForGameboxKey:VICEGameSettingSID2Model
                                                                       globalKey:VICEPrefsSID2ModelKey
                                                                    defaultValue:0];
            _emulator.sid2Address = (NSUInteger)[self _intSettingForGameboxKey:VICEGameSettingSID2Address
                                                                       globalKey:VICEPrefsSID2AddressKey
                                                                    defaultValue:0xDE00];
        }
        if (_emulator.extraSIDCount >= 2) {
            _emulator.sid3Model   = (NSUInteger)[self _intSettingForGameboxKey:VICEGameSettingSID3Model
                                                                       globalKey:VICEPrefsSID3ModelKey
                                                                    defaultValue:0];
            _emulator.sid3Address = (NSUInteger)[self _intSettingForGameboxKey:VICEGameSettingSID3Address
                                                                       globalKey:VICEPrefsSID3AddressKey
                                                                    defaultValue:0xDF00];
        }
        _emulator.trueDriveEmulation = [self _boolSettingForGameboxKey:VICEGameSettingTrueDriveEmulation
                                                              globalKey:VICEPrefsTrueDriveKey
                                                           defaultValue:NO];
        // CPU speed (0 = unlimited; store percent, 0 means use VICE default)
        NSInteger savedSpeed = [self _intSettingForGameboxKey:VICEGameSettingCPUSpeed
                                                    globalKey:nil
                                                 defaultValue:0];
        if (savedSpeed > 0) _emulator.emulationSpeed = savedSpeed;
        // Border mode
        NSInteger savedBorderMode = [self _intSettingForGameboxKey:VICEGameSettingBorderMode
                                                         globalKey:nil
                                                      defaultValue:-1];
        if (savedBorderMode >= 0) _emulator.borderMode = (NSUInteger)savedBorderMode;
        // SID filter & sampling
        id sidFilterVal = [self gameSettingForKey:VICEGameSettingSIDFilter];
        if (sidFilterVal) _emulator.sidFilterEnabled = [sidFilterVal boolValue];
        id sidSamplingVal = [self gameSettingForKey:VICEGameSettingSIDSampling];
        if (sidSamplingVal) _emulator.sidSamplingMethod = (NSUInteger)[sidSamplingVal integerValue];
        // REU
        BOOL reuOn = [self _boolSettingForGameboxKey:VICEGameSettingREUEnabled
                                           globalKey:nil
                                        defaultValue:NO];
        _emulator.reuEnabled = reuOn;
        if (reuOn) {
            NSInteger reuKB = [self _intSettingForGameboxKey:VICEGameSettingREUSizeKB
                                                   globalKey:nil
                                                defaultValue:512];
            _emulator.reuSize = (NSUInteger)reuKB;
        }
        // Always start a new game at normal speed.  If the preference says
        // warp-on-startup we still want to start clean; the user can enable
        // warp manually.  More importantly, if the previous session left warp
        // on (via a toolbar toggle) we must not inherit that state here.
        _emulator.warpEnabled        = NO;
        _emulator.dataDirectoryURL   = romsURL;

        // If the previous session was paused, unpause now.  While VICE is in
        // its pause loop, machine traps (reset / autostart) are never processed,
        // so the new game would silently fail to load without this.
        if (_emulator.isPaused) {
            [_emulator togglePause];
        }

        // Always detach any cartridge from the previous session so it doesn't
        // hijack the next boot via the cartridge port reset vector.
        [_emulator detachCartridge];

        if (pendingAutostart) {
            // autostart_autodetect() → autostart_disk() → reboot_for_autostart()
            // sets autostart_ignore_reset=1 and calls machine_trigger_reset()
            // itself. That single reset preserves the autostart state so VICE's
            // own state machine issues LOAD + RUN at the correct time after boot.
            // Do NOT call hardReset() here — a second reset would clear
            // autostart_ignore_reset and wipe the pending autostart.
            [self _trackAutostartURL:pendingAutostart forUnit:VICEDriveUnit8];
            [_emulator autostartURL:pendingAutostart error:nil];
            // Only run at warp during boot/load if the user has enabled the pref.
            if ([defaults boolForKey:VICEPrefsWarpOnStartupKey]) {
                [_emulator enableWarpUntilInput];
            }
        } else if (pendingAttach) {
            // Disk-only mount — reset to BASIC prompt, disk ready in drive 8.
            [_emulator hardReset];
            VICEDisk *attachDisk = [VICEDisk diskWithURL:pendingAttach];
            if (attachDisk) {
                [_emulator attachDisk:attachDisk toUnit:VICEDriveUnit8 error:nil];
                [self willChangeValueForKey:@"mountedDisks"];
                _mountedDisksInternal[@(VICEDriveUnit8)] = attachDisk;
                [self didChangeValueForKey:@"mountedDisks"];
            }
        } else {
            // No content to load — just reset for a fresh BASIC prompt.
            [_emulator hardReset];
        }

        // Pre-mount additional bundled disks (disks 2, 3, 4) in drives 9–11
        // so the user can swap them via the inspector when the game requests it.
        NSUInteger extraUnit = VICEDriveUnit9;
        for (NSURL *url in self.additionalDiskURLs) {
            if (extraUnit > VICEDriveUnit11) break;
            VICEDisk *d = [VICEDisk diskWithURL:url];
            if (d) {
                d.preferredUnit = extraUnit;
                [self mountDisk:d autoRun:NO error:nil];
            }
            extraUnit++;
        }
        return;
    }

    // First launch — start VICE for the first time.
    _emulator.useNTSC            = [self _boolSettingForGameboxKey:VICEGameSettingTVStandard
                                                          globalKey:VICEPrefsUseNTSCKey
                                                       defaultValue:NO];
    _emulator.sidModel           = (NSUInteger)[self _intSettingForGameboxKey:VICEGameSettingSID1Model
                                                                     globalKey:VICEPrefsSIDModelKey
                                                                  defaultValue:0];
    _emulator.extraSIDCount      = (NSUInteger)[self _intSettingForGameboxKey:VICEGameSettingExtraSIDCount
                                                                     globalKey:VICEPrefsExtraSIDCountKey
                                                                  defaultValue:0];
    if (_emulator.extraSIDCount >= 1) {
        _emulator.sid2Model   = (NSUInteger)[self _intSettingForGameboxKey:VICEGameSettingSID2Model
                                                                   globalKey:VICEPrefsSID2ModelKey
                                                                defaultValue:0];
        _emulator.sid2Address = (NSUInteger)[self _intSettingForGameboxKey:VICEGameSettingSID2Address
                                                                   globalKey:VICEPrefsSID2AddressKey
                                                                defaultValue:0xDE00];
    }
    if (_emulator.extraSIDCount >= 2) {
        _emulator.sid3Model   = (NSUInteger)[self _intSettingForGameboxKey:VICEGameSettingSID3Model
                                                                   globalKey:VICEPrefsSID3ModelKey
                                                                defaultValue:0];
        _emulator.sid3Address = (NSUInteger)[self _intSettingForGameboxKey:VICEGameSettingSID3Address
                                                                   globalKey:VICEPrefsSID3AddressKey
                                                                defaultValue:0xDF00];
    }
    _emulator.trueDriveEmulation = [self _boolSettingForGameboxKey:VICEGameSettingTrueDriveEmulation
                                                          globalKey:VICEPrefsTrueDriveKey
                                                       defaultValue:NO];
    _emulator.warpEnabled        = [self _boolSettingForGameboxKey:VICEGameSettingWarpOnStartup
                                                          globalKey:VICEPrefsWarpOnStartupKey
                                                       defaultValue:NO];
    // CPU speed
    NSInteger savedSpeedFirst = [self _intSettingForGameboxKey:VICEGameSettingCPUSpeed
                                                     globalKey:nil
                                                  defaultValue:0];
    if (savedSpeedFirst > 0) _emulator.emulationSpeed = savedSpeedFirst;
    // Border mode
    NSInteger savedBorderFirst = [self _intSettingForGameboxKey:VICEGameSettingBorderMode
                                                      globalKey:nil
                                                   defaultValue:-1];
    if (savedBorderFirst >= 0) _emulator.borderMode = (NSUInteger)savedBorderFirst;
    // SID filter & sampling
    id sidFilterFirst = [self gameSettingForKey:VICEGameSettingSIDFilter];
    if (sidFilterFirst) _emulator.sidFilterEnabled = [sidFilterFirst boolValue];
    id sidSamplingFirst = [self gameSettingForKey:VICEGameSettingSIDSampling];
    if (sidSamplingFirst) _emulator.sidSamplingMethod = (NSUInteger)[sidSamplingFirst integerValue];
    // REU
    BOOL reuFirst = [self _boolSettingForGameboxKey:VICEGameSettingREUEnabled globalKey:nil defaultValue:NO];
    _emulator.reuEnabled = reuFirst;
    if (reuFirst) {
        NSInteger reuKBFirst = [self _intSettingForGameboxKey:VICEGameSettingREUSizeKB
                                                    globalKey:nil
                                                 defaultValue:512];
        _emulator.reuSize = (NSUInteger)reuKBFirst;
    }
    _emulator.dataDirectoryURL   = romsURL;

    [_emulator start];
}

- (void)close
{
    // Detach the delegate so VICE frame callbacks stop routing here,
    // but do NOT stop the emulator — VICE cannot be restarted in-process
    // once machine_shutdown() has been called.  A new session will reuse it.
    if ([VICEEmulator currentEmulator]) {
        // Silence audio so the outgoing game's music doesn't keep playing
        // while the emulator sits idle between sessions.
        [_emulator muteAudio];
        _emulator.delegate = nil;
    }

    // Detach inspector if it was showing our session
    VICEInspectorController *inspector = [VICEInspectorController sharedController];
    if (inspector.representedSession == self) {
        inspector.representedSession = nil;
    }

    [super close];
}

// -------------------------------------------------------------------------
// Drive management
// -------------------------------------------------------------------------

- (NSDictionary<NSNumber *, VICEDisk *> *)mountedDisks
{
    return [_mountedDisksInternal copy];
}

- (BOOL)mountDisk:(VICEDisk *)disk error:(NSError **)outError
{
    return [self mountDisk:disk autoRun:YES error:outError];
}

- (BOOL)mountDisk:(VICEDisk *)disk autoRun:(BOOL)autoRun error:(NSError **)outError
{
    NSUInteger unit = disk.preferredUnit;

    // Auto-assign if occupied
    if (_mountedDisksInternal[@(unit)]) {
        for (NSUInteger u = VICEDriveUnit8; u <= VICEDriveUnit11; ++u) {
            if (!_mountedDisksInternal[@(u)]) {
                unit = u;
                break;
            }
        }
    }

    BOOL ok = [_emulator attachDisk:disk toUnit:unit error:outError];
    if (ok) {
        [self willChangeValueForKey:@"mountedDisks"];
        _mountedDisksInternal[@(unit)] = disk;
        [self didChangeValueForKey:@"mountedDisks"];

        // Auto-type LOAD"*",unit,1 + RUN when the user mounts a disk while
        // the emulator is already running (i.e. not the initial gamebox launch).
        if (autoRun && self.running) {
            [_emulator feedLoadAndRunForUnit:unit];
        }
    }
    return ok;
}

- (void)unmountDiskFromUnit:(NSUInteger)unit
{
    [_emulator detachDiskFromUnit:unit];
    [self willChangeValueForKey:@"mountedDisks"];
    [_mountedDisksInternal removeObjectForKey:@(unit)];
    [self didChangeValueForKey:@"mountedDisks"];
}

// -------------------------------------------------------------------------
// Game settings
// -------------------------------------------------------------------------

- (NSString *)_settingsKey
{
    NSString *ident = _gamebox.gameIdentifier ?: self.fileURL.path ?: @"default";
    return [VICESessionSettingsDefaultsPrefix stringByAppendingString:ident];
}

- (void)setGameSetting:(id)value forKey:(NSString *)key
{
    NSString *topKey = [self _settingsKey];
    NSMutableDictionary *d = [[[NSUserDefaults standardUserDefaults]
                                dictionaryForKey:topKey] mutableCopy]
                             ?: [NSMutableDictionary dictionary];
    d[key] = value;
    [[NSUserDefaults standardUserDefaults] setObject:d forKey:topKey];
}

- (nullable id)gameSettingForKey:(NSString *)key
{
    NSDictionary *d = [[NSUserDefaults standardUserDefaults]
                       dictionaryForKey:[self _settingsKey]];
    return d[key];
}

// -------------------------------------------------------------------------
// Private helpers — gamebox-overridable settings
// -------------------------------------------------------------------------

/** Read a per-gamebox integer setting, falling back to a global default. */
- (NSInteger)_intSettingForGameboxKey:(NSString *)gKey
                             globalKey:(NSString *)uKey
                          defaultValue:(NSInteger)def
{
    id val = [self gameSettingForKey:gKey];
    if (val) return [val integerValue];
    id global = [[NSUserDefaults standardUserDefaults] objectForKey:uKey];
    return global ? [global integerValue] : def;
}

/** Read a per-gamebox boolean setting, falling back to a global default. */
- (BOOL)_boolSettingForGameboxKey:(NSString *)gKey
                         globalKey:(NSString *)uKey
                      defaultValue:(BOOL)def
{
    id val = [self gameSettingForKey:gKey];
    if (val) return [val boolValue];
    id global = [[NSUserDefaults standardUserDefaults] objectForKey:uKey];
    return global ? [global boolValue] : def;
}

// -------------------------------------------------------------------------
// VICEEmulatorDelegate
// -------------------------------------------------------------------------

- (void)emulatorDidStart:(VICEEmulator *)emulator
{
    // Capture whether there's content to autostart before hitting the main queue.
    BOOL hasAutostart = (emulator.autostartURL != nil);
    NSArray<NSURL *> *extraDisks = self.additionalDiskURLs;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.running = YES;
        // If there's content to load, run in warp until the user presses a key
        // or moves a gamepad — at that point the game is ready and they want
        // normal speed.  VICEInputController cancels the mode on first input.
        if (hasAutostart && [[NSUserDefaults standardUserDefaults] boolForKey:VICEPrefsWarpOnStartupKey]) {
            [emulator enableWarpUntilInput];
        }
        // Pre-mount additional bundled disks (disks 2, 3, 4) into drives 9–11.
        NSUInteger extraUnit = VICEDriveUnit9;
        for (NSURL *url in extraDisks) {
            if (extraUnit > VICEDriveUnit11) break;
            VICEDisk *d = [VICEDisk diskWithURL:url];
            if (d) {
                d.preferredUnit = extraUnit;
                [self mountDisk:d autoRun:NO error:nil];
            }
            extraUnit++;
        }
        self.additionalDiskURLs = nil;
    });
}

/**
 * Register a disk URL in the mounted-disks dictionary without calling VICE's
 * file_system_attach_disk.  Used for autostart images that VICE attaches
 * internally via its own autostart state machine; we only need to reflect
 * the disk in the UI (inspector drives pane).
 */
- (void)_trackAutostartURL:(NSURL *)url forUnit:(VICEDriveUnit)unit
{
    if (!url) return;
    VICEDisk *disk = [VICEDisk diskWithURL:url];
    if (!disk) return;
    disk.preferredUnit = unit;
    [self willChangeValueForKey:@"mountedDisks"];
    _mountedDisksInternal[@(unit)] = disk;
    [self didChangeValueForKey:@"mountedDisks"];
}

- (void)_mountGameboxDisks
{
    NSDictionary *launcher = _gamebox.defaultLauncher;
    NSString *relPath = launcher[VICELauncherDiskRelativePathKey];

    if (relPath) {
        NSURL *diskURL = [_gamebox.bundleURL URLByAppendingPathComponent:relPath];
        VICEDisk *disk = [VICEDisk diskWithURL:diskURL];
        if (disk) {
            NSError *err = nil;
            [self mountDisk:disk error:&err];

            // Auto-run if a program name is specified
            NSString *program = launcher[VICELauncherProgramNameKey];
            [_emulator autostartURL:diskURL error:&err];
            (void)program; // autostart_autodetect handles program selection
        }
    } else {
        // Mount all bundled disks in order
        NSArray<NSURL *> *diskURLs = _gamebox.bundledDiskURLs;
        for (NSURL *url in diskURLs) {
            VICEDisk *disk = [VICEDisk diskWithURL:url];
            if (disk) {
                NSError *err = nil;
                [self mountDisk:disk error:&err];
            }
        }
    }
}

- (void)emulatorDidExit:(VICEEmulator *)emulator
{
    dispatch_async(dispatch_get_main_queue(), ^{
        self.running = NO;
    });
}

- (void)emulator:(VICEEmulator *)emulator
   didRenderFrame:(const uint8_t *)bytes
            width:(NSUInteger)width
           height:(NSUInteger)height
{
    // Forward to the window controller's Metal view.
    VICEWindowController *wc = (VICEWindowController *)self.windowControllers.firstObject;
    [wc didRenderFrame:bytes width:width height:height];
}

- (void)emulator:(VICEEmulator *)emulator didUpdateStatusText:(NSString *)text
{
    dispatch_async(dispatch_get_main_queue(), ^{
        VICEWindowController *wc = (VICEWindowController *)self.windowControllers.firstObject;
        [wc displayStatusText:text];
    });
}

- (void)emulator:(VICEEmulator *)emulator
  didChangeDriveState:(VICEDriveEnableState)state
           ledColors:(nullable NSArray<NSNumber *> *)ledColors
{
    dispatch_async(dispatch_get_main_queue(), ^{
        VICEWindowController *wc = (VICEWindowController *)self.windowControllers.firstObject;
        [wc updateDriveState:(NSUInteger)state ledColors:ledColors];
    });
}

@end
