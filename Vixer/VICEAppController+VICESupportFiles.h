/**
 * VICEAppController+VICESupportFiles.h
 *
 * VICEAppController category that manages the Vixer Application Support
 * directory and the installed C64 ROM files within it.
 * Mirrors BOXER's BXBaseAppController+BXSupportFiles.
 *
 * Storage path:
 *   ~/Library/Application Support/Vixer/C64 ROMs/kernal
 *   ~/Library/Application Support/Vixer/C64 ROMs/basic
 *   ~/Library/Application Support/Vixer/C64 ROMs/chargen
 *
 * All three URL properties are KVO-observable.  When any ROM changes,
 * VICEPreferencesController observes and updates its dropzone states.
 */

#import "VICEAppController.h"
#import "VICEROMType.h"

NS_ASSUME_NONNULL_BEGIN

/** Posted on the main thread whenever any C64 ROM is installed or removed. */
extern NSNotificationName const VICEROMsDidChangeNotification;

@interface VICEAppController (VICESupportFiles)

// -------------------------------------------------------------------------
// ROM directory

/**
 * Returns the URL of ~/Library/Application Support/Vixer/C64 ROMs/,
 * creating the directory if \p create is YES.
 */
- (nullable NSURL *)C64ROMDirectoryURLCreatingIfMissing:(BOOL)create
                                                  error:(NSError *_Nullable *_Nullable)outError;

// -------------------------------------------------------------------------
// Individual ROM URLs (nil if not yet installed) — KVO-observable

@property (readonly, nullable) NSURL *kernalROMURL;
@property (readonly, nullable) NSURL *basicROMURL;
@property (readonly, nullable) NSURL *chargenROMURL;

/** Returns YES when all three required ROMs are installed. */
@property (readonly) BOOL allC64ROMsInstalled;

// -------------------------------------------------------------------------
// Import

/**
 * Validates and copies the ROM file at \p url into the C64 ROMs directory.
 * The type is identified automatically by VICEROMTypeForURL().
 *
 * \param url      Source file.
 * \param outError Filled on failure.
 * \returns The identified VICEROMType on success, VICEROMTypeUnknown on failure.
 */
- (VICEROMType)importC64ROMAtURL:(NSURL *)url
                           error:(NSError *_Nullable *_Nullable)outError;

/**
 * Convenience: walk all dropped URLs (recursing one level into folders),
 * identify and import each recognised ROM file.
 *
 * \returns YES if at least one ROM was successfully imported.
 */
- (BOOL)importC64ROMsFromURLs:(NSArray<NSURL *> *)urls
                        error:(NSError *_Nullable *_Nullable)outError;

// -------------------------------------------------------------------------
// Open in Finder

/** Reveal the C64 ROMs directory in the Finder. */
- (IBAction)showC64ROMsInFinder:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
