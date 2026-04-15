/**
 * VICEROMType.m
 */

#import "VICEROMType.h"
#import <CommonCrypto/CommonDigest.h>

const NSUInteger VICEROMSizeKernal  = 8192;
const NSUInteger VICEROMSizeBasic   = 8192;
const NSUInteger VICEROMSizeChargen = 4096;

NSString * const VICEROMFilenameKernal  = @"kernal";
NSString * const VICEROMFilenameBasic   = @"basic";
NSString * const VICEROMFilenameChargen = @"chargen";

NSErrorDomain const VICEROMErrorDomain  = @"com.vixer.rom";

// -------------------------------------------------------------------------

NSString * VICEROMTypeName(VICEROMType type)
{
    switch (type) {
        case VICEROMTypeKernal:  return @"KERNAL";
        case VICEROMTypeBasic:   return @"BASIC";
        case VICEROMTypeChargen: return @"CHARGEN";
        default:                 return @"Unknown";
    }
}

NSString * VICEROMFilename(VICEROMType type)
{
    switch (type) {
        case VICEROMTypeKernal:  return VICEROMFilenameKernal;
        case VICEROMTypeBasic:   return VICEROMFilenameBasic;
        case VICEROMTypeChargen: return VICEROMFilenameChargen;
        default:                 return nil;
    }
}

NSUInteger VICEROMExpectedSize(VICEROMType type)
{
    switch (type) {
        case VICEROMTypeKernal:  return VICEROMSizeKernal;
        case VICEROMTypeBasic:   return VICEROMSizeBasic;
        case VICEROMTypeChargen: return VICEROMSizeChargen;
        default:                 return 0;
    }
}

// -------------------------------------------------------------------------
// MD5 identification
// -------------------------------------------------------------------------

/**
 * Known MD5 hashes for every C64 ROM variant shipped with VICE 3.x.
 * Keyed by lowercase hex MD5 string; value is the VICEROMType.
 */
static NSDictionary<NSString *, NSNumber *> *_knownROMHashes(void)
{
    static NSDictionary *hashes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        hashes = @{
            // KERNAL variants
            @"187b8c713b51931e070872bd390b472a": @(VICEROMTypeKernal),  // 251104-04
            @"ddee89b0fed19572da5245ea68ff11b5": @(VICEROMTypeKernal),  // 390852-01
            @"1ae0ea224f2b291dafa2c20b990bb7d4": @(VICEROMTypeKernal),  // 901227-01
            @"7360b296d64e18b88f6cf52289fd99a1": @(VICEROMTypeKernal),  // 901227-02
            @"39065497630802346bce17963f13c092": @(VICEROMTypeKernal),  // 901227-03 (standard)
            @"da92801e3a03b005b746a4dd0b639c7c": @(VICEROMTypeKernal),  // 901246-01
            @"479553fd53346ec84054f0b1c6237397": @(VICEROMTypeKernal),  // 906145-02
            // BASIC variants
            @"57af4ae21d4b705c2991d98ed5c1f7b8": @(VICEROMTypeBasic),   // 901226-01 (standard)
            // CHARGEN variants
            @"12a4202f5331d45af846af6c58fba946": @(VICEROMTypeChargen), // 901225-01 (standard)
            @"cf32a93c0a693ed359a4f483ef6db53d": @(VICEROMTypeChargen), // 906143-02
        };
    });
    return hashes;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static NSString *_md5HexForURL(NSURL *url)
{
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (!data) return nil;
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    CC_MD5(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_MD5_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return [hex copy];
}
#pragma clang diagnostic pop

// -------------------------------------------------------------------------
// Identification heuristics
// -------------------------------------------------------------------------

/**
 * Heuristic step 1: filename-based hint.
 * Returns the most likely type based on the file's base name, or
 * VICEROMTypeUnknown if no hint found.
 */
static VICEROMType _romTypeFromFilename(NSString *name)
{
    NSString *lower = name.lowercaseString;

    // Specific substring matches — ordered from most-specific to least
    if ([lower containsString:@"chargen"] || [lower containsString:@"char"])
        return VICEROMTypeChargen;
    if ([lower containsString:@"kernal"] || [lower containsString:@"kernel"])
        return VICEROMTypeKernal;
    if ([lower containsString:@"basic"])
        return VICEROMTypeBasic;

    return VICEROMTypeUnknown;
}

/**
 * Heuristic step 2: size-based disambiguation.
 * 4096 → chargen; 8192 → ambiguous (kernal or basic, prefer kernal).
 */
static VICEROMType _romTypeFromSize(NSUInteger size)
{
    if (size == VICEROMSizeChargen) return VICEROMTypeChargen;
    if (size == VICEROMSizeKernal)  return VICEROMTypeKernal;  // same as basic size
    return VICEROMTypeUnknown;
}

VICEROMType VICEROMTypeForURL(NSURL *url, NSError **outError)
{
    // Read file size
    NSError *err = nil;
    NSDictionary *attrs = [[NSFileManager defaultManager]
                           attributesOfItemAtPath:url.path error:&err];
    if (!attrs) {
        if (outError) *outError = err;
        return VICEROMTypeUnknown;
    }

    NSUInteger size = (NSUInteger)[attrs fileSize];

    // Validate: must be one of the three known ROM sizes
    if (size != VICEROMSizeKernal && size != VICEROMSizeChargen) {
        if (outError) {
            *outError = [NSError errorWithDomain:VICEROMErrorDomain
                                            code:VICEROMErrorSizeMismatch
                                        userInfo:@{
                NSLocalizedDescriptionKey:
                    [NSString stringWithFormat:
                     @"“%@” doesn’t look like a C64 ROM — unexpected size (%lu bytes).",
                     url.lastPathComponent, (unsigned long)size],
                NSLocalizedRecoverySuggestionErrorKey:
                    @"C64 ROM files are 8 192 bytes (KERNAL / BASIC) "
                    @"or 4 096 bytes (CHARGEN)."
            }];
        }
        return VICEROMTypeUnknown;
    }

    // If size is unambiguous (4096 → chargen)
    if (size == VICEROMSizeChargen) {
        return VICEROMTypeChargen;
    }

    // Try MD5 identification — handles any filename and validates the content
    NSString *md5 = _md5HexForURL(url);
    if (md5) {
        NSNumber *match = _knownROMHashes()[md5];
        if (match) {
            return (VICEROMType)match.integerValue;
        }
    }

    // Fall back to filename hint to distinguish KERNAL from BASIC
    NSString *base = url.lastPathComponent.stringByDeletingPathExtension;
    VICEROMType byName = _romTypeFromFilename(base);

    if (byName == VICEROMTypeKernal || byName == VICEROMTypeBasic) {
        return byName;
    }

    // Last resort: unknown 8 192-byte file with no filename hint
    if (outError) {
        *outError = [NSError errorWithDomain:VICEROMErrorDomain
                                        code:VICEROMErrorUnrecognised
                                    userInfo:@{
            NSLocalizedDescriptionKey:
                [NSString stringWithFormat:
                 @"\u201c%@\u201d wasn\u2019t recognised as a C64 ROM.",
                 url.lastPathComponent],
            NSLocalizedRecoverySuggestionErrorKey:
                @"The file is the right size but its contents don\u2019t match "
                @"any known C64 KERNAL or BASIC ROM. "
                @"Make sure you\u2019re using unmodified ROM dumps."
        }];
    }
    return VICEROMTypeUnknown;
}
