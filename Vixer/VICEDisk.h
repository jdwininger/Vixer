/**
 * VICEDisk.h
 *
 * Value object representing a disk image file that can be attached to
 * a VICE drive unit.  Mirrors BOXER's BXDrive.
 *
 * Supported image types: .d64  .d71  .d81  .d80  .d82  .g64  .g71
 *                        .nib  .x64  .p64  .d1m  .d2m
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/** Drive unit numbers used by VICE (8–11). */
typedef NS_ENUM(NSUInteger, VICEDriveUnit) {
    VICEDriveUnit8  = 8,
    VICEDriveUnit9  = 9,
    VICEDriveUnit10 = 10,
    VICEDriveUnit11 = 11,
};

/** Disk density / format, inferred from the file extension. */
typedef NS_ENUM(NSUInteger, VICEDiskFormat) {
    VICEDiskFormatUnknown = 0,
    VICEDiskFormat1541,     ///< .d64  .g64  .nib  .x64
    VICEDiskFormat1571,     ///< .d71  .g71
    VICEDiskFormat1581,     ///< .d81
    VICEDiskFormat8050,     ///< .d80
    VICEDiskFormat8250,     ///< .d82
    VICEDiskFormatP64,      ///< .p64 (magnetic-flux)
};


@interface VICEDisk : NSObject <NSCopying>

/** Create a disk object for the given image file. */
+ (nullable instancetype)diskWithURL:(NSURL *)url;
- (nullable instancetype)initWithURL:(NSURL *)url;

// -------------------------------------------------------------------------
// Identity

/** Absolute URL of the disk image file. */
@property (nonatomic, copy, readonly) NSURL *imageURL;

/** Display name — the file name without extension. */
@property (nonatomic, copy, readonly) NSString *displayName;

/** Detected disk format. */
@property (nonatomic, readonly) VICEDiskFormat diskFormat;

// -------------------------------------------------------------------------
// Configuration

/**
 * Preferred drive unit (8–11).  If NSNotFound, VICESession assigns the
 * next available unit automatically.
 */
@property (nonatomic) VICEDriveUnit preferredUnit;

/** If YES the image should be attached read-only. */
@property (nonatomic, getter=isReadOnly) BOOL readOnly;

/** Label read from the disk image BAM, if available (may be nil). */
@property (nonatomic, copy, nullable) NSString *volumeLabel;

// -------------------------------------------------------------------------
// Helpers

/** Returns YES if the file at imageURL exists and has a recognised extension. */
@property (nonatomic, readonly, getter=isValid) BOOL valid;

/** Returns the set of path extensions recognised as disk images. */
+ (NSSet<NSString *> *)supportedPathExtensions;

@end

NS_ASSUME_NONNULL_END
