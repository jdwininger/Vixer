/**
 * VICEAppController+VICESupportFiles.m
 *
 * Manages ~/Library/Application Support/Vixer/C64 ROMs/ and the three
 * required ROM files within it.  The three URL properties are manually
 * KVO-notified around each write so that the preferences window updates
 * its dropzone states automatically.
 */

#import "VICEAppController+VICESupportFiles.h"
#import "VICEROMType.h"

NSNotificationName const VICEROMsDidChangeNotification = @"VICEROMsDidChange";

// -------------------------------------------------------------------------
// Private helpers
// -------------------------------------------------------------------------

static NSString * const kSupportFolderName = @"Vixer";
static NSString * const kROMFolderName     = @"C64 ROMs";

@implementation VICEAppController (VICESupportFiles)

// -------------------------------------------------------------------------
// ROM directory
// -------------------------------------------------------------------------

- (nullable NSURL *)C64ROMDirectoryURLCreatingIfMissing:(BOOL)create
                                                  error:(NSError **)outError
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *appSupport = [fm URLsForDirectory:NSApplicationSupportDirectory
                                   inDomains:NSUserDomainMask].firstObject;
    if (!appSupport) {
        if (outError) {
            *outError = [NSError errorWithDomain:NSCocoaErrorDomain
                                            code:NSFileReadNoSuchFileError
                                        userInfo:@{NSLocalizedDescriptionKey:
                                                   @"Could not locate Application Support directory."}];
        }
        return nil;
    }

    NSURL *romDir = [[appSupport URLByAppendingPathComponent:kSupportFolderName isDirectory:YES]
                                 URLByAppendingPathComponent:kROMFolderName    isDirectory:YES];

    if (create) {
        NSError *err = nil;
        if (![fm createDirectoryAtURL:romDir
          withIntermediateDirectories:YES
                           attributes:nil
                                error:&err]) {
            if (outError) *outError = err;
            return nil;
        }
    }

    return romDir;
}

// -------------------------------------------------------------------------
// KVO-observable ROM URL properties
// -------------------------------------------------------------------------

- (nullable NSURL *)_romURLForFilename:(NSString *)filename
{
    NSURL *dir = [self C64ROMDirectoryURLCreatingIfMissing:NO error:nil];
    if (!dir) return nil;
    NSURL *url = [dir URLByAppendingPathComponent:filename];
    return [[NSFileManager defaultManager] fileExistsAtPath:url.path] ? url : nil;
}

- (nullable NSURL *)kernalROMURL  { return [self _romURLForFilename:VICEROMFilenameKernal]; }
- (nullable NSURL *)basicROMURL   { return [self _romURLForFilename:VICEROMFilenameBasic];  }
- (nullable NSURL *)chargenROMURL { return [self _romURLForFilename:VICEROMFilenameChargen]; }

- (BOOL)allC64ROMsInstalled
{
    return self.kernalROMURL != nil
        && self.basicROMURL  != nil
        && self.chargenROMURL != nil;
}

// -------------------------------------------------------------------------
// Import — single file
// -------------------------------------------------------------------------

- (VICEROMType)importC64ROMAtURL:(NSURL *)url error:(NSError **)outError
{
    // Identify the ROM type
    NSError *identError = nil;
    VICEROMType type = VICEROMTypeForURL(url, &identError);
    if (type == VICEROMTypeUnknown) {
        if (outError) *outError = identError;
        return VICEROMTypeUnknown;
    }

    // Resolve destination
    NSError *dirError = nil;
    NSURL *romDir = [self C64ROMDirectoryURLCreatingIfMissing:YES error:&dirError];
    if (!romDir) {
        if (outError) *outError = dirError;
        return VICEROMTypeUnknown;
    }

    NSString *destFilename = VICEROMFilename(type);
    NSURL *destURL = [romDir URLByAppendingPathComponent:destFilename];

    // KVO notify before the change
    NSString *kvoKey = [self _kvoKeyForROMType:type];
    [self willChangeValueForKey:kvoKey];

    // Trash any existing file silently, then copy
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:destURL.path]) {
        [fm trashItemAtURL:destURL resultingItemURL:nil error:nil];
    }

    NSError *copyError = nil;
    BOOL ok = [fm copyItemAtURL:url toURL:destURL error:&copyError];

    [self didChangeValueForKey:kvoKey];

    if (!ok) {
        if (outError) *outError = copyError;
        return VICEROMTypeUnknown;
    }

    // Post broad notification so other parts of the app can react
    [[NSNotificationCenter defaultCenter] postNotificationName:VICEROMsDidChangeNotification
                                                        object:self];
    return type;
}

// -------------------------------------------------------------------------
// Import — multiple URLs (drag-and-drop entry point)
// -------------------------------------------------------------------------

- (BOOL)importC64ROMsFromURLs:(NSArray<NSURL *> *)urls error:(NSError **)outError
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSURL *> *candidates = [NSMutableArray array];

    // Flatten: recurse one level into folders
    for (NSURL *url in urls) {
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:url.path isDirectory:&isDir] && isDir) {
            NSArray<NSURL *> *children =
                [fm contentsOfDirectoryAtURL:url
                  includingPropertiesForKeys:nil
                                     options:NSDirectoryEnumerationSkipsHiddenFiles
                                       error:nil];
            [candidates addObjectsFromArray:children ?: @[]];
        } else {
            [candidates addObject:url];
        }
    }

    // Attempt to import each candidate
    NSInteger successCount = 0;
    NSMutableArray<NSError *> *errors = [NSMutableArray array];

    for (NSURL *candidate in candidates) {
        NSError *err = nil;
        VICEROMType type = [self importC64ROMAtURL:candidate error:&err];
        if (type != VICEROMTypeUnknown) {
            successCount++;
        } else if (err) {
            [errors addObject:err];
        }
    }

    if (successCount == 0) {
        if (outError && errors.count > 0) {
            *outError = errors.firstObject;
        } else if (outError) {
            *outError = [NSError errorWithDomain:VICEROMErrorDomain
                                            code:VICEROMErrorUnrecognised
                                        userInfo:@{
                NSLocalizedDescriptionKey:
                    @"No recognised C64 ROM files were found in the dropped items.",
                NSLocalizedRecoverySuggestionErrorKey:
                    @"Drag in your KERNAL, BASIC, and CHARGEN ROM files. "
                    @"These are typically named \"kernal\", \"basic\", and \"chargen\" — "
                    @"and are 8 192 or 4 096 bytes in size."
            }];
        }
        return NO;
    }

    return YES;
}

// -------------------------------------------------------------------------
// Helpers
// -------------------------------------------------------------------------

- (NSString *)_kvoKeyForROMType:(VICEROMType)type
{
    switch (type) {
        case VICEROMTypeKernal:  return @"kernalROMURL";
        case VICEROMTypeBasic:   return @"basicROMURL";
        case VICEROMTypeChargen: return @"chargenROMURL";
        default:                 return @"";
    }
}

// -------------------------------------------------------------------------
// Finder reveal
// -------------------------------------------------------------------------

- (IBAction)showC64ROMsInFinder:(nullable id)sender
{
    NSURL *dir = [self C64ROMDirectoryURLCreatingIfMissing:YES error:nil];
    if (dir) {
        [[NSWorkspace sharedWorkspace] openURL:dir];
    }
}

@end
