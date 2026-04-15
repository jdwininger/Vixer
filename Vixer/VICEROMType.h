/**
 * VICEROMType.h
 *
 * Identifies which C64 ROM file a given URL represents.
 * Identification is done by file size and filename hints —
 * no external library required.
 *
 * Required C64 ROMs (VICE expected filenames):
 *   kernal  — 8 192 bytes  (0x2000)
 *   basic   — 8 192 bytes  (0x2000)
 *   chargen — 4 096 bytes  (0x1000)
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, VICEROMType) {
    VICEROMTypeUnknown = 0,
    VICEROMTypeKernal,      ///< 8KB CPU ROM — "kernal", "64kernal", "kernel"
    VICEROMTypeBasic,       ///< 8KB BASIC ROM — "basic", "64basic"
    VICEROMTypeChargen,     ///< 4KB character generator — "chargen", "char"
};

// Expected file sizes
extern const NSUInteger VICEROMSizeKernal;   ///< 8192
extern const NSUInteger VICEROMSizeBasic;    ///< 8192
extern const NSUInteger VICEROMSizeChargen;  ///< 4096

// Canonical filenames VICE expects to find in its data directory
extern NSString * const VICEROMFilenameKernal;   ///< @"kernal"
extern NSString * const VICEROMFilenameBasic;    ///< @"basic"
extern NSString * const VICEROMFilenameChargen;  ///< @"chargen"

// Error domain and codes
extern NSErrorDomain const VICEROMErrorDomain;

typedef NS_ENUM(NSInteger, VICEROMErrorCode) {
    VICEROMErrorFileUnreadable  = 2001,
    VICEROMErrorSizeMismatch    = 2002,
    VICEROMErrorUnrecognised    = 2003,
};

/**
 * Returns the ROM type for the file at \p url, or VICEROMTypeUnknown if
 * the file cannot be identified.  Does NOT validate ROM content — only
 * checks file size and filename heuristics.
 *
 * \param url      Path to the candidate ROM file.
 * \param outError On failure, an NSError describing the problem.
 */
VICEROMType VICEROMTypeForURL(NSURL *url, NSError *_Nullable *_Nullable outError);

/** Human-readable name for display ("KERNAL", "BASIC", "CHARGEN", "Unknown"). */
NSString * VICEROMTypeName(VICEROMType type);

/** The canonical VICE filename for this ROM type ("kernal", "basic", "chargen"). */
NSString * _Nullable VICEROMFilename(VICEROMType type);

/** Expected file size in bytes for this ROM type (returns 0 for Unknown). */
NSUInteger VICEROMExpectedSize(VICEROMType type);

NS_ASSUME_NONNULL_END
