/**
 * VICEEmulator.mm
 *
 * ObjC++ implementation of the VICE emulator singleton.
 * Manages the VICE background thread, routes frame callbacks to the
 * delegate, and provides a thread-safe API over the VICE C core.
 */

#import "VICEEmulator.h"
#import "VICEEmulatorDelegate.h"
#import "VICEDisk.h"

// VICE C headers — included inside an ObjC++ translation unit
extern "C" {
#import "vice.h"
#import "main.h"
#import "machine.h"
#import "mainlock.h"
#import "resources.h"
#import "attach.h"
#import "tape.h"
#import "autostart.h"
#import "cartridge.h"
#import "keyboard.h"
#import "joystick.h"
#import "vsync.h"
#import "snapshot.h"
#import "interrupt.h"
#import "log.h"
#import "kbdbuf.h"

// Vixer arch layer
#import "videoarch.h"
#import "VICEInputQueue.h"
#import "kbd.h"
#import "ui.h"

// Vixer UI callbacks (defined in arch/ui.c)
void vixer_ui_set_drive_status_callback(void (*cb)(int, int *));
void vixer_ui_set_status_text_callback(void (*cb)(const char *));
void vixer_ui_set_jam_callback(int (*cb)(const char *));
}

#include <pthread.h>

// -------------------------------------------------------------------------
// Error domain
// -------------------------------------------------------------------------

NSErrorDomain const VICEEmulatorErrorDomain = @"com.vixer.emulator";

typedef NS_ENUM(NSInteger, VICEEmulatorErrorCode) {
    VICEEmulatorErrorAttachFailed   = 1001,
    VICEEmulatorErrorSnapshotFailed = 1002,
    VICEEmulatorErrorAlreadyRunning = 1003,
};


// -------------------------------------------------------------------------
// Internal state
// -------------------------------------------------------------------------

@interface VICEEmulator ()
@property (nonatomic, assign) BOOL running;
- (void)_didCreateCanvas:(video_canvas_t *)canvas;
@end

// C trampoline — VICE requires a plain function pointer, not a block
static void _maincpuExitTrap(uint16_t addr, void *data) { main_exit(); }

// Declared in arch/main.c — wraps main_program() with setjmp so that
// main_exit() can longjmp out of maincpu_mainloop cleanly.
extern "C" int vice_run_main(int argc, char **argv);

@implementation VICEEmulator {
    dispatch_queue_t _emulatorQueue;      // serial queue that runs the VICE thread
    video_canvas_t  *_canvas;             // set once VICE calls video_canvas_create
    BOOL             _stopping;
    BOOL             _paused;
    BOOL             _warpUntilInput;     // YES while waiting for first user input to end warp
    BOOL             _sidFilterEnabled;
    NSUInteger       _sidSamplingMethod;
    BOOL             _reuEnabled;
    NSUInteger       _reuSize;
    NSUInteger       _borderMode;
}

// -------------------------------------------------------------------------
// Singleton storage — mirrors BXEmulator._currentEmulator
// -------------------------------------------------------------------------

static VICEEmulator *_currentEmulator = nil;

+ (nullable VICEEmulator *)currentEmulator
{
    return _currentEmulator;
}


// -------------------------------------------------------------------------
// Frame-ready C callback — called from inside VICE on the VICE thread
// -------------------------------------------------------------------------

static void frameReadyCallback(void *context,
                                const uint8_t *rgbaBytes,
                                unsigned int width,
                                unsigned int height)
{
    VICEEmulator *em = (__bridge VICEEmulator *)context;
    id<VICEEmulatorDelegate> delegate = em.delegate;
    if (delegate) {
        [delegate emulator:em
             didRenderFrame:rgbaBytes
                      width:width
                     height:height];
    }
}


// -------------------------------------------------------------------------
// UI arch hook callbacks — registered in -start
// -------------------------------------------------------------------------

static void driveStatusCallback(int state, int *ledColors)
{
    VICEEmulator *em = _currentEmulator;
    if (!em) return;
    id<VICEEmulatorDelegate> delegate = em.delegate;
    if ([delegate respondsToSelector:@selector(emulator:didChangeDriveState:ledColors:)]) {
        NSMutableArray<NSNumber *> *colors = nil;
        if (ledColors) {
            colors = [NSMutableArray array];
            for (int i = 0; i < 4; ++i) {
                [colors addObject:@(ledColors[i])];
            }
        }
        [delegate emulator:em
       didChangeDriveState:(VICEDriveEnableState)state
                ledColors:colors];
    }
}

static void statusTextCallback(const char *text)
{
    VICEEmulator *em = _currentEmulator;
    if (!em) return;
    id<VICEEmulatorDelegate> delegate = em.delegate;
    if ([delegate respondsToSelector:@selector(emulator:didUpdateStatusText:)]) {
        [delegate emulator:em didUpdateStatusText:@(text)];
    }
}

static int jamCallback(const char *msg)
{
    VICEEmulator *em = _currentEmulator;
    if (!em) return 0; // UI_JAM_RESET_CPU

    id<VICEEmulatorDelegate> delegate = em.delegate;
    if ([delegate respondsToSelector:@selector(emulatorShouldPowerCycleAfterJAM:jamMessage:)]) {
        BOOL powerCycle = [delegate emulatorShouldPowerCycleAfterJAM:em
                                                          jamMessage:@(msg)];
        return powerCycle ? 1 : 0; // 1 = UI_JAM_POWER_CYCLE, 0 = UI_JAM_RESET_CPU
    }
    return 0;
}


// -------------------------------------------------------------------------
// Lifecycle
// -------------------------------------------------------------------------

- (instancetype)init
{
    self = [super init];
    if (self) {
        _emulatorQueue        = dispatch_queue_create("com.vixer.emulator.vice", DISPATCH_QUEUE_SERIAL);
        _useNTSC              = NO;
        _sidModel             = 0;   // MOS 6581
        _emulationSpeed       = 100; // normal speed
        _extraSIDCount        = 0;   // mono
        _sid2Model            = 0;   // MOS 6581
        _sid3Model            = 0;   // MOS 6581
        _sid2Address          = 0xDE00;
        _sid3Address          = 0xDF00;
        _trueDriveEmulation   = YES;
        _warpEnabled          = NO;
        _sidFilterEnabled     = YES;
        _sidSamplingMethod    = 2;   // resampling (best quality)
        _reuEnabled           = NO;
        _reuSize              = 512; // 512 KB
        _borderMode           = 0;   // normal
    }
    return self;
}

- (void)start
{
    NSAssert([NSThread isMainThread], @"-start must be called from the main thread");
    NSAssert(_currentEmulator == nil, @"Only one VICEEmulator may run at a time");

    _currentEmulator = self;
    _stopping        = NO;
    _running         = NO;

    // Register the UI arch hooks before VICE thead starts
    vixer_ui_set_drive_status_callback(driveStatusCallback);
    vixer_ui_set_status_text_callback(statusTextCallback);
    vixer_ui_set_jam_callback(jamCallback);

    // Build argv for VICE
    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObject:@"x64sc"];

    if (self.useNTSC) {
        [args addObject:@"-ntsc"];
    }

    // SID chip model (0 = MOS 6581, 1 = MOS 8580)
    [args addObjectsFromArray:@[@"-sidmodel",
                                [NSString stringWithFormat:@"%lu", (unsigned long)_sidModel]]];

    // Extra SID chips for stereo / triple sound
    if (_extraSIDCount > 0) {
        [args addObjectsFromArray:@[@"-sidextra",
                                    [NSString stringWithFormat:@"%lu", (unsigned long)_extraSIDCount]]];
        [args addObjectsFromArray:@[@"-sid2address",
                                    [NSString stringWithFormat:@"0x%04lX", (unsigned long)_sid2Address]]];
        if (_extraSIDCount >= 2) {
            [args addObjectsFromArray:@[@"-sid3address",
                                        [NSString stringWithFormat:@"0x%04lX", (unsigned long)_sid3Address]]];
        }
    }

    // CPU speed (100 = normal; 0 = warp / unlimited)
    [args addObjectsFromArray:@[@"-speed",
                                [NSString stringWithFormat:@"%ld", (long)_emulationSpeed]]];

    // Disable TDE for drive 8 and enable VDrive KERNAL traps.
    //
    // device_uses_serial_traps() in VICE's serial-trap.c returns 0 (trap
    // bypassed) when serial_truedrive[unit] is set — which happens whenever
    // Drive8TrueEmulation=1.  With TDE on AND traps on, the raw IEC bus is
    // used and the 1541 must be fully booted, which races C64 startup.
    //
    // Disabling TDE here ensures the VDrive path handles all LOAD/SAVE
    // operations during autostart.  The user pref is propagated via
    // trueDriveEmulation property but kept OFF for the initial load sequence.
    [args addObject:@"+drive8truedrive"];   // TDE=0: serial_truedrive[8]=0
    [args addObject:@"-trapdevice8"];        // traps=1: VDrive intercepts KERNAL I/O

    // Disable autostart warp so the emulator does not run in turbo mode
    // while loading.  VICE defaults AutostartWarp=1 which enables warp
    // during every autostart; setting it to 0 here means the emulator
    // runs at normal C64 speed from the first frame.
    [args addObject:@"+autostart-warp"];    // AutostartWarp=0: no turbo during load

    // Use direct RAM injection for .prg/.p00 files.
    // The VICE default (mode 2) creates a temp disk image at AutostartPrgDiskImage
    // which is NULL, causing autostart_prg to fail silently for PRG files.
    // Mode 1 (INJECT) loads the PRG directly into C64 RAM — no disk path needed.
    [args addObjectsFromArray:@[@"-autostartprgmode", @"1"]];

    if (self.dataDirectoryURL) {
        [args addObject:@"-directory"];
        [args addObject:self.dataDirectoryURL.path];
    }
    if (self.configurationURL) {
        [args addObject:@"-config"];
        [args addObject:self.configurationURL.path];
    }

    // Disk/program to autostart — processed by initcmdline_check_attach()
    // after machine_init(), so drive contexts are valid.
    if (self.autostartURL) {
        [args addObjectsFromArray:@[@"-autostart", self.autostartURL.path]];
    } else if (self.attachDiskURL) {
        // Attach to drive 8 without running LOAD+RUN (user saves BASIC programs etc.)
        [args addObjectsFromArray:@[@"-8", self.attachDiskURL.path]];
    }

    NSArray<NSString *> *argsCopy = [args copy];

    dispatch_async(_emulatorQueue, ^{
        [self _runVICEWithArgs:argsCopy];
    });
}

- (void)_runVICEWithArgs:(NSArray<NSString *> *)args
{
    int argc = (int)args.count;
    char **argv = (char **)malloc((argc + 1) * sizeof(char *));
    for (int i = 0; i < argc; ++i) {
        argv[i] = strdup(args[i].UTF8String);
    }
    argv[argc] = NULL;

    // Establish this dispatch-queue thread as THE VICE thread and acquire
    // the mainlock.  This must happen before any VICE code runs so that:
    //   - mainlock_is_vice_thread() returns true for this thread
    //   - mainlock_yield / mainlock_yield_and_sleep actually sleep
    //   - ui_pause_loop_iteration() releases the lock during pause so the
    //     UI thread can call togglePause() without spinning
    // Without this call s_vice_thread_id stays 0, mainlock_is_vice_thread()
    // always returns false, and pause_loop spins infinitely at 100% CPU.
    mainlock_set_vice_thread();

    // Tell macOS to treat this thread as the VICE thread
    extern void vice_macos_set_vice_thread_priority(int);
    vice_macos_set_vice_thread_priority(0);

    // Register the frame-ready callback on our canvas once VICE creates it.
    // We do this by storing ourselves so videoarch's video_canvas_create can
    // reach us.  (In practice, video_canvas_create is called during machine_init
    // before the main loop starts, so we must set this before main_program.)
    // We patch the canvas after it's created via the notification path.

    // Inform the delegate that we're about to start.
    // self.running is set to YES first so that any mainlock_obtain() call
    // made from the delegate's dispatch_async (e.g. enableWarpUntilInput)
    // finds _running == YES and issues vsync_set_warp_mode() correctly.
    self.running = YES;
    id<VICEEmulatorDelegate> delegate = self.delegate;
    if (delegate) {
        [delegate emulatorDidStart:self];
    }



    // Block until VICE exits.
    // vice_run_main() wraps main_program() in a setjmp; main_exit() longjmps
    // back here so maincpu_mainloop is fully abandoned before we tear down.
    vice_run_main(argc, argv);

    // Now safe to tear down CIA/VIC-II — CPU loop has fully exited.
    machine_shutdown();

    // Release the mainlock before doing any ObjC work. The VICE thread is
    // done; leaving the lock held would deadlock any future mainlock_obtain()
    // call from the UI thread (e.g. if another session opens).
    mainlock_yield_begin();

    // Cleanup
    for (int i = 0; i < argc; ++i) {
        free(argv[i]);
    }
    free(argv);

    self.running     = NO;
    _currentEmulator = nil;

    if (delegate) {
        [delegate emulatorDidExit:self];
    }
}

- (void)stop
{
    if (!_running) return;
    _stopping = YES;

    // Schedule a maincpu trap that calls main_exit().
    // Do NOT trigger machine_trigger_reset here — the reset is processed
    // asynchronously inside maincpu_mainloop and can race with the exit
    // trap, causing ciacore_reset to dereference a freed CIA context.
    mainlock_obtain();

    // Silence audio immediately.  There is a brief window between scheduling
    // the exit trap and the longjmp in main_exit() during which VICE is still
    // emulating.  Setting SoundVolume=0 ensures the user hears nothing while
    // CoreAudio winds down, so the window close feels instantaneous.
    resources_set_int("SoundVolume", 0);

    interrupt_maincpu_trigger_trap(_maincpuExitTrap, NULL);
    mainlock_release();
}


// -------------------------------------------------------------------------
// Machine control
// -------------------------------------------------------------------------

- (void)muteAudio
{
    if (!_running) return;
    mainlock_obtain();
    resources_set_int("SoundVolume", 0);
    mainlock_release();
}

- (void)hardReset
{
    mainlock_obtain();
    resources_set_int("SoundVolume", 100);  // Restore audio muted by a previous close
    machine_trigger_reset(MACHINE_RESET_MODE_POWER_CYCLE);
    mainlock_release();
}

- (void)softReset
{
    mainlock_obtain();
    machine_trigger_reset(MACHINE_RESET_MODE_RESET_CPU);
    mainlock_release();
}

- (void)enableWarpUntilInput
{
    _warpUntilInput = YES;
    self.warpEnabled = YES;  // calls vsync_set_warp_mode(1) if running
}

- (void)disableWarpUntilInput
{
    if (!_warpUntilInput) return;
    _warpUntilInput = NO;
    self.warpEnabled = NO;
}

- (BOOL)isWarpUntilInputEnabled { return _warpUntilInput; }

- (BOOL)togglePause
{
    mainlock_obtain();
    if (_paused) {
        ui_pause_disable();
        vsync_set_warp_mode(0);
        _paused = NO;
    } else {
        ui_pause_enable();
        _paused = YES;
    }
    mainlock_release();
    return _paused;
}

- (BOOL)isPaused { return _paused; }

- (void)setWarpEnabled:(BOOL)warpEnabled
{
    _warpEnabled = warpEnabled;
    if (_running) {
        mainlock_obtain();
        vsync_set_warp_mode(warpEnabled ? 1 : 0);
        mainlock_release();
    }
}

- (void)setEmulationSpeed:(NSInteger)emulationSpeed
{
    _emulationSpeed = emulationSpeed;
    if (_running) {
        mainlock_obtain();
        resources_set_int("Speed", (int)emulationSpeed);
        mainlock_release();
    }
}

- (void)setExtraSIDCount:(NSUInteger)extraSIDCount
{
    _extraSIDCount = extraSIDCount;
    if (_running) {
        mainlock_obtain();
        resources_set_int("SidStereo", (int)extraSIDCount);
        mainlock_release();
    }
}

- (void)setSid2Model:(NSUInteger)sid2Model
{
    _sid2Model = sid2Model;
    // SidModel resource controls all SIDs in VICE 3.x; per-chip model not available.
    // Store for use at next hard reset if a per-SID model resource is added.
}

- (void)setSid3Model:(NSUInteger)sid3Model
{
    _sid3Model = sid3Model;
}

- (void)setSid2Address:(NSUInteger)sid2Address
{
    _sid2Address = sid2Address;
    if (_running) {
        mainlock_obtain();
        resources_set_int("Sid2AddressStart", (int)sid2Address);
        mainlock_release();
    }
}

- (void)setSid3Address:(NSUInteger)sid3Address
{
    _sid3Address = sid3Address;
    if (_running) {
        mainlock_obtain();
        resources_set_int("Sid3AddressStart", (int)sid3Address);
        mainlock_release();
    }
}

- (void)setSidFilterEnabled:(BOOL)sidFilterEnabled
{
    _sidFilterEnabled = sidFilterEnabled;
    if (_running) {
        mainlock_obtain();
        resources_set_int("SidFilters", sidFilterEnabled ? 1 : 0);
        mainlock_release();
    }
}

- (void)setSidSamplingMethod:(NSUInteger)sidSamplingMethod
{
    _sidSamplingMethod = sidSamplingMethod;
    if (_running) {
        mainlock_obtain();
        resources_set_int("SidResidSampling", (int)sidSamplingMethod);
        mainlock_release();
    }
}

- (void)setReuEnabled:(BOOL)reuEnabled
{
    _reuEnabled = reuEnabled;
    if (_running) {
        mainlock_obtain();
        resources_set_int("REUCartridgeEnabled", reuEnabled ? 1 : 0);
        mainlock_release();
    }
}

- (void)setReuSize:(NSUInteger)reuSize
{
    _reuSize = reuSize;
    if (_running) {
        mainlock_obtain();
        resources_set_int("REUsize", (int)reuSize);
        mainlock_release();
    }
}

- (void)setBorderMode:(NSUInteger)borderMode
{
    _borderMode = borderMode;
    if (_running) {
        mainlock_obtain();
        resources_set_int("VICIIBorderMode", (int)borderMode);
        mainlock_release();
    }
}


// -------------------------------------------------------------------------
// Canvas hookup — called by the video arch after canvas creation
// -------------------------------------------------------------------------

/**
 * C bridge called by video.c's video_canvas_create once the canvas is ready.
 * Dispatches to the singleton's ObjC method.  Called from the VICE thread.
 */
extern "C" void vixer_emulator_canvas_created(video_canvas_t *canvas)
{
    [_currentEmulator _didCreateCanvas:canvas];
}

/**
 * Called by video.c's video_canvas_create once the canvas is ready.
 * We set our frame callback here.  This is called from the VICE thread.
 */
- (void)_didCreateCanvas:(video_canvas_t *)canvas
{
    _canvas = canvas;
    canvas->frameCallback   = frameReadyCallback;
    canvas->callbackContext = (__bridge void *)self;
}


// -------------------------------------------------------------------------
// Disk / tape / cartridge
// -------------------------------------------------------------------------

- (BOOL)attachDisk:(VICEDisk *)disk
           toUnit:(NSUInteger)unit
            error:(NSError **)outError
{
    mainlock_obtain();
    int result = file_system_attach_disk((unsigned int)unit,
                                         0,
                                         disk.imageURL.fileSystemRepresentation);
    mainlock_release();

    if (result != 0) {
        if (outError) {
            *outError = [NSError errorWithDomain:VICEEmulatorErrorDomain
                                            code:VICEEmulatorErrorAttachFailed
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                   [NSString stringWithFormat:
                                                    @"Failed to attach disk to unit %lu",
                                                    (unsigned long)unit]}];
        }
        return NO;
    }
    return YES;
}

- (void)detachDiskFromUnit:(NSUInteger)unit
{
    mainlock_obtain();
    file_system_detach_disk((unsigned int)unit, 0);
    mainlock_release();
}

- (BOOL)attachTapeAtURL:(NSURL *)url error:(NSError **)outError
{
    mainlock_obtain();
    int result = tape_image_attach(1, url.fileSystemRepresentation);
    mainlock_release();

    if (result != 0) {
        if (outError) {
            *outError = [NSError errorWithDomain:VICEEmulatorErrorDomain
                                            code:VICEEmulatorErrorAttachFailed
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                   @"Failed to attach tape image"}];
        }
        return NO;
    }
    return YES;
}

- (void)detachTape
{
    mainlock_obtain();
    tape_image_detach(1);
    mainlock_release();
}

- (BOOL)attachCartridgeAtURL:(NSURL *)url error:(NSError **)outError
{
    mainlock_obtain();
    int result = cartridge_attach_image(CARTRIDGE_CRT, url.fileSystemRepresentation);
    mainlock_release();

    if (result != 0) {
        if (outError) {
            *outError = [NSError errorWithDomain:VICEEmulatorErrorDomain
                                            code:VICEEmulatorErrorAttachFailed
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                   @"Failed to attach cartridge image"}];
        }
        return NO;
    }
    return YES;
}

- (void)detachCartridge
{
    mainlock_obtain();
    cartridge_detach_image(-1);
    mainlock_release();
}

- (void)feedLoadAndRunForUnit:(NSUInteger)unit
{
    char cmd[32];
    snprintf(cmd, sizeof(cmd), "LOAD\"*\",%lu,1\rRUN\r", (unsigned long)unit);
    mainlock_obtain();
    kbdbuf_feed(cmd);
    mainlock_release();
}

- (BOOL)autostartURL:(NSURL *)url error:(NSError **)outError
{
    mainlock_obtain();

    // Restore audio in case a previous session called muteAudio on close.
    resources_set_int("SoundVolume", 100);

    // Ensure TDE is off and VDrive traps are on before calling autostart.
    // device_uses_serial_traps() bypasses the KERNAL trap when
    // serial_truedrive[8]=1 (set by Drive8TrueEmulation=1), leaving the
    // raw IEC bus path which produces "DEVICE NOT PRESENT" because there is
    // no physical 1541.  Explicitly clear TDE here so traps always fire.
    resources_set_int_sprintf("Drive%dTrueEmulation", 0, 8);
    resources_set_int_sprintf("TrapDevice%d",         1, 8);

    // Disable warp for this autostart too (resource may have been changed
    // at runtime; reset it so the player does not see turbo mode).
    resources_set_int("AutostartWarp", 0);

    // Use direct RAM injection for PRG/P00 files so VICE does not try to
    // create a temporary disk image (AutostartPrgDiskImage is NULL → fail).
    // AUTOSTART_PRG_MODE_INJECT (1) loads the PRG directly into C64 RAM.
    resources_set_int("AutostartPrgMode", 1);

    // For .prg/.p00 files, call autostart_prg() directly instead of going
    // through autostart_autodetect().  The autodetect path tries autostart_tape()
    // first, which crashes (bad pointer in tape_image_detach_internal log_message)
    // when the file is not actually a tape image.  Bypassing the probe avoids
    // the crash and is faster since we already know the file type.
    NSString *ext = url.pathExtension.lowercaseString;
    int result;
    if ([ext isEqualToString:@"prg"] || [ext isEqualToString:@"p00"]) {
        result = autostart_prg(url.fileSystemRepresentation, AUTOSTART_MODE_RUN);
    } else {
        result = autostart_autodetect(url.fileSystemRepresentation,
                                      NULL, 0,
                                      AUTOSTART_MODE_RUN);
    }
    mainlock_release();

    if (result != 0) {
        if (outError) {
            *outError = [NSError errorWithDomain:VICEEmulatorErrorDomain
                                            code:VICEEmulatorErrorAttachFailed
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                   @"Autostart failed for the given file"}];
        }
        return NO;
    }
    return YES;
}


// -------------------------------------------------------------------------
// Input (queued on the Cocoa side, drained on the VICE thread)
// -------------------------------------------------------------------------

- (void)keyDownWithMacKeyCode:(unsigned short)keyCode modifiers:(NSUInteger)modifierFlags
{
    (void)modifierFlags;
    vixer_enqueue_c64_key(keyCode, 1);
}

- (void)keyUpWithMacKeyCode:(unsigned short)keyCode modifiers:(NSUInteger)modifierFlags
{
    (void)modifierFlags;
    vixer_enqueue_c64_key(keyCode, 0);
}

- (void)setJoystickState:(VICEJoystickState)state forPort:(VICEJoystickPort)port
{
    vixer_enqueue_joy_set((unsigned int)port, (uint16_t)state);
}



// -------------------------------------------------------------------------
// Resources
// -------------------------------------------------------------------------

- (void)setIntResource:(NSString *)name value:(int)value
{
    mainlock_obtain();
    resources_set_int(name.UTF8String, value);
    mainlock_release();
}

- (void)setStringResource:(NSString *)name value:(NSString *)value
{
    mainlock_obtain();
    resources_set_string(name.UTF8String, value.UTF8String);
    mainlock_release();
}

- (int)intResource:(NSString *)name
{
    int value = 0;
    mainlock_obtain();
    resources_get_int(name.UTF8String, &value);
    mainlock_release();
    return value;
}

- (nullable NSString *)stringResource:(NSString *)name
{
    const char *value = NULL;
    mainlock_obtain();
    resources_get_string(name.UTF8String, &value);
    mainlock_release();
    return value ? @(value) : nil;
}


// -------------------------------------------------------------------------
// Snapshots
// -------------------------------------------------------------------------

- (BOOL)saveSnapshotToURL:(NSURL *)url error:(NSError **)outError
{
    mainlock_obtain();
    int result = machine_write_snapshot(url.fileSystemRepresentation, 1, 1, 0);
    mainlock_release();

    if (result != 0) {
        if (outError) {
            *outError = [NSError errorWithDomain:VICEEmulatorErrorDomain
                                            code:VICEEmulatorErrorSnapshotFailed
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                   @"Failed to save snapshot"}];
        }
        return NO;
    }
    return YES;
}

- (BOOL)loadSnapshotFromURL:(NSURL *)url error:(NSError **)outError
{
    mainlock_obtain();
    int result = machine_read_snapshot(url.fileSystemRepresentation, 0);
    mainlock_release();

    if (result != 0) {
        if (outError) {
            *outError = [NSError errorWithDomain:VICEEmulatorErrorDomain
                                            code:VICEEmulatorErrorSnapshotFailed
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                   @"Failed to load snapshot"}];
        }
        return NO;
    }
    return YES;
}

@end
