/**
 * VICEGamebox.h
 *
 * NSBundle subclass representing a .vixer package — the Vixer equivalent
 * of BOXER's .boxer gamebox.
 *
 * Package structure:
 *
 *   MyGame.vixer/
 *     Game Info.plist        ← launchers, identifier, metadata
 *     Disks/                 ← bundled disk images (.d64 etc.)
 *     Tapes/                 ← bundled tape images (.tap etc.)
 *     Cartridges/            ← bundled cartridge images (.crt)
 *     Snapshots/             ← auto-save / named snapshots (.vsf)
 *     Documentation/         ← manuals, scans, etc.
 *     cover.png              ← optional cover art
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// File / folder names within the bundle
extern NSString * const VICEGameboxGameInfoFileName;      ///< "Game Info.plist"
extern NSString * const VICEGameboxDisksFolderName;       ///< "Disks"
extern NSString * const VICEGameboxTapesFolderName;       ///< "Tapes"
extern NSString * const VICEGameboxCartridgesFolderName;  ///< "Cartridges"
extern NSString * const VICEGameboxProgramsFolderName;    ///< "Programs"
extern NSString * const VICEGameboxSnapshotsFolderName;   ///< "Snapshots"
extern NSString * const VICEGameboxDocumentationFolderName; ///< "Documentation"
extern NSString * const VICEGameboxCoverArtFileName;      ///< "cover.png"

// Game Info.plist keys
extern NSString * const VICEGameInfoNameKey;              ///< "gameName"
extern NSString * const VICEGameInfoIdentifierKey;        ///< "gameIdentifier"
extern NSString * const VICEGameInfoLaunchersKey;         ///< "launchers"
extern NSString * const VICEGameInfoAutostartDiskKey;     ///< "autostartDisk"

// Per-launcher dictionary keys
extern NSString * const VICELauncherTitleKey;             ///< "title"
extern NSString * const VICELauncherDiskRelativePathKey;  ///< "diskPath"
extern NSString * const VICELauncherCartridgeRelativePathKey; ///< "cartridgePath"
extern NSString * const VICELauncherProgramRelativePathKey;   ///< "programPath"
extern NSString * const VICELauncherProgramNameKey;       ///< "programName"
extern NSString * const VICELauncherIsDefaultKey;         ///< "isDefault"


@class VICEDisk;

@interface VICEGamebox : NSBundle

// -------------------------------------------------------------------------
// Factory

/**
 * Open an existing .vixer bundle at the given URL, or create one if it
 * does not yet exist.  Returns nil if the URL is not a valid directory.
 */
+ (nullable instancetype)gameboxWithURL:(NSURL *)url;

// -------------------------------------------------------------------------
// Identity

/**
 * Whether LOAD"*",8,1 + RUN should be typed automatically when this
 * gamebox is opened.  YES (the default) for games; NO for blank disks
 * or BASIC workspaces where the user wants a clean prompt.
 */
@property (nonatomic) BOOL autostartDisk;

/** The game's display name. */
@property (nonatomic, copy, nullable) NSString *gameName;

/** A stable, unique identifier for this game (e.g. a UUID or HVSC tag). */
@property (nonatomic, copy, nullable) NSString *gameIdentifier;

// -------------------------------------------------------------------------
// Launchers

/**
 * An ordered array of launcher dictionaries.  Each has keys:
 *   VICELauncherTitleKey, VICELauncherDiskRelativePathKey,
 *   VICELauncherProgramNameKey, VICELauncherIsDefaultKey.
 */
@property (nonatomic, copy, nullable) NSArray<NSDictionary *> *launchers;

/** The launcher dict marked isDefault, or the first launcher if none is. */
@property (nonatomic, readonly, nullable) NSDictionary *defaultLauncher;

// -------------------------------------------------------------------------
// Bundled content

/** URLs of all disk images inside Disks/. */
@property (nonatomic, readonly) NSArray<NSURL *> *bundledDiskURLs;

/** URLs of all tape images inside Tapes/. */
@property (nonatomic, readonly) NSArray<NSURL *> *bundledTapeURLs;

/** URLs of all cartridge images inside Cartridges/. */
@property (nonatomic, readonly) NSArray<NSURL *> *bundledCartridgeURLs;

/** URL of the cover art image, or nil if none exists. */
@property (nonatomic, readonly, nullable) NSURL *coverArtURL;

/** URL of the Snapshots directory (created lazily). */
@property (nonatomic, readonly) NSURL *snapshotsFolderURL;

/** URLs of all documentation files inside Documentation/. */
@property (nonatomic, readonly) NSArray<NSURL *> *documentationURLs;

// -------------------------------------------------------------------------
// Persistence

/** Persist gameName, gameIdentifier, and launchers to Game Info.plist. */
- (BOOL)saveGameInfo:(NSError *_Nullable *_Nullable)outError;

@end

NS_ASSUME_NONNULL_END
