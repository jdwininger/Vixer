/**
 * VICEGamebox.m
 */

#import "VICEGamebox.h"
#import "VICEDisk.h"

// -------------------------------------------------------------------------
// Constants
// -------------------------------------------------------------------------

NSString * const VICEGameboxGameInfoFileName         = @"Game Info.plist";
NSString * const VICEGameboxDisksFolderName          = @"Disks";
NSString * const VICEGameboxTapesFolderName          = @"Tapes";
NSString * const VICEGameboxCartridgesFolderName     = @"Cartridges";
NSString * const VICEGameboxProgramsFolderName       = @"Programs";
NSString * const VICEGameboxSnapshotsFolderName      = @"Snapshots";
NSString * const VICEGameboxDocumentationFolderName  = @"Documentation";
NSString * const VICEGameboxCoverArtFileName         = @"cover.png";

NSString * const VICEGameInfoNameKey           = @"gameName";
NSString * const VICEGameInfoIdentifierKey     = @"gameIdentifier";
NSString * const VICEGameInfoLaunchersKey      = @"launchers";
NSString * const VICEGameInfoAutostartDiskKey  = @"autostartDisk";

NSString * const VICELauncherTitleKey                   = @"title";
NSString * const VICELauncherDiskRelativePathKey        = @"diskPath";
NSString * const VICELauncherCartridgeRelativePathKey   = @"cartridgePath";
NSString * const VICELauncherProgramRelativePathKey     = @"programPath";
NSString * const VICELauncherProgramNameKey             = @"programName";
NSString * const VICELauncherIsDefaultKey               = @"isDefault";


// -------------------------------------------------------------------------
// Implementation
// -------------------------------------------------------------------------

@implementation VICEGamebox {
    NSMutableDictionary *_gameInfo;
}

+ (nullable instancetype)gameboxWithURL:(NSURL *)url
{
    return [[self alloc] initWithURL:url];
}

- (nullable instancetype)initWithURL:(NSURL *)url
{
    // NSBundle requires the path to be an existing directory.
    // Create the directory structure if this is a new gamebox.
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:url.path isDirectory:&isDir]) {
        NSError *err = nil;
        if (![fm createDirectoryAtURL:url
          withIntermediateDirectories:YES
                           attributes:nil
                                error:&err]) {
            return nil;
        }
    }

    // Hide the .vixer extension in Finder so the gamebox displays without it.
    [url setResourceValue:@YES forKey:NSURLHasHiddenExtensionKey error:nil];

    self = [super initWithURL:url];
    if (!self) return nil;

    [self _loadGameInfo];
    return self;
}

- (void)_ensureSubdirectory:(NSString *)name
{
    NSURL *dir = [self.bundleURL URLByAppendingPathComponent:name isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:dir
                             withIntermediateDirectories:YES
                                              attributes:nil
                                                   error:nil];
}

- (void)_loadGameInfo
{
    NSURL *plist = [self.bundleURL URLByAppendingPathComponent:VICEGameboxGameInfoFileName];
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfURL:plist];
    _gameInfo = [NSMutableDictionary dictionaryWithDictionary:dict ?: @{}];
}

// -------------------------------------------------------------------------
// Identity
// -------------------------------------------------------------------------

- (BOOL)autostartDisk {
    NSNumber *v = _gameInfo[VICEGameInfoAutostartDiskKey];
    return v ? v.boolValue : YES;  // default YES for backward compatibility
}
- (void)setAutostartDisk:(BOOL)b {
    _gameInfo[VICEGameInfoAutostartDiskKey] = @(b);
}

- (NSString *)gameName {
    NSString *name = _gameInfo[VICEGameInfoNameKey];
    // Defensively strip any accidental .vixer suffix that might have crept in
    // via an old plist entry or a naming path that didn't strip extensions.
    if ([name.pathExtension.lowercaseString isEqualToString:@"vixer"]) {
        return name.stringByDeletingPathExtension;
    }
    return name;
}
- (void)setGameName:(NSString *)gameName { _gameInfo[VICEGameInfoNameKey] = [gameName copy]; }

- (NSString *)gameIdentifier { return _gameInfo[VICEGameInfoIdentifierKey]; }
- (void)setGameIdentifier:(NSString *)gameIdentifier
{
    _gameInfo[VICEGameInfoIdentifierKey] = [gameIdentifier copy];
}

// -------------------------------------------------------------------------
// Launchers
// -------------------------------------------------------------------------

- (NSArray<NSDictionary *> *)launchers
{
    return _gameInfo[VICEGameInfoLaunchersKey];
}

- (void)setLaunchers:(NSArray<NSDictionary *> *)launchers
{
    _gameInfo[VICEGameInfoLaunchersKey] = [launchers copy];
}

- (NSDictionary *)defaultLauncher
{
    for (NSDictionary *l in self.launchers) {
        if ([l[VICELauncherIsDefaultKey] boolValue]) return l;
    }
    return self.launchers.firstObject;
}

// -------------------------------------------------------------------------
// Bundled content
// -------------------------------------------------------------------------

- (NSArray<NSURL *> *)_urlsInSubdirectory:(NSString *)subdirName
                         withExtensions:(NSSet<NSString *> *)extensions
{
    NSURL *dir = [self.bundleURL URLByAppendingPathComponent:subdirName isDirectory:YES];
    NSArray<NSURL *> *contents =
        [[NSFileManager defaultManager] contentsOfDirectoryAtURL:dir
                                      includingPropertiesForKeys:nil
                                                         options:NSDirectoryEnumerationSkipsHiddenFiles
                                                           error:nil];
    if (!contents) return @[];

    if (!extensions) return contents;
    return [contents filteredArrayUsingPredicate:
            [NSPredicate predicateWithBlock:^BOOL(NSURL *url, NSDictionary *_) {
                return [extensions containsObject:url.pathExtension.lowercaseString];
            }]];
}

- (NSArray<NSURL *> *)bundledDiskURLs
{
    return [self _urlsInSubdirectory:VICEGameboxDisksFolderName
                    withExtensions:[VICEDisk supportedPathExtensions]];
}

- (NSArray<NSURL *> *)bundledTapeURLs
{
    return [self _urlsInSubdirectory:VICEGameboxTapesFolderName
                    withExtensions:[NSSet setWithObjects:@"tap", @"t64", nil]];
}

- (NSArray<NSURL *> *)bundledCartridgeURLs
{
    return [self _urlsInSubdirectory:VICEGameboxCartridgesFolderName
                    withExtensions:[NSSet setWithObject:@"crt"]];
}

- (NSURL *)coverArtURL
{
    NSURL *url = [self.bundleURL URLByAppendingPathComponent:VICEGameboxCoverArtFileName];
    return [[NSFileManager defaultManager] fileExistsAtPath:url.path] ? url : nil;
}

- (NSURL *)snapshotsFolderURL
{
    NSURL *dir = [self.bundleURL URLByAppendingPathComponent:VICEGameboxSnapshotsFolderName
                                                 isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:dir
                             withIntermediateDirectories:YES
                                              attributes:nil
                                                   error:nil];
    return dir;
}

- (NSArray<NSURL *> *)documentationURLs
{
    return [self _urlsInSubdirectory:VICEGameboxDocumentationFolderName
                    withExtensions:nil];
}

// -------------------------------------------------------------------------
// Persistence
// -------------------------------------------------------------------------

- (BOOL)saveGameInfo:(NSError **)outError
{
    NSURL *plist = [self.bundleURL URLByAppendingPathComponent:VICEGameboxGameInfoFileName];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:_gameInfo
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:outError];
    if (!data) return NO;
    return [data writeToURL:plist options:NSDataWritingAtomic error:outError];
}

@end
