/**
 * VICEDisk.m
 */

#import "VICEDisk.h"

@implementation VICEDisk

// -------------------------------------------------------------------------
// Supported extensions
// -------------------------------------------------------------------------

+ (NSSet<NSString *> *)supportedPathExtensions
{
    static NSSet *s_exts = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        s_exts = [NSSet setWithObjects:
                  @"d64", @"d71", @"d81", @"d80", @"d82",
                  @"g64", @"g71", @"nib", @"x64", @"p64",
                  @"d1m", @"d2m", nil];
    });
    return s_exts;
}

// -------------------------------------------------------------------------
// Factory / init
// -------------------------------------------------------------------------

+ (nullable instancetype)diskWithURL:(NSURL *)url
{
    return [[self alloc] initWithURL:url];
}

- (nullable instancetype)initWithURL:(NSURL *)url
{
    NSParameterAssert(url);
    self = [super init];
    if (self) {
        _imageURL      = [url copy];
        _preferredUnit = VICEDriveUnit8;
        _readOnly      = NO;
        [self _inferFormat];
    }
    return self;
}

- (void)_inferFormat
{
    NSString *ext = _imageURL.pathExtension.lowercaseString;

    NSDictionary<NSString *, NSNumber *> *map = @{
        @"d64": @(VICEDiskFormat1541),
        @"g64": @(VICEDiskFormat1541),
        @"nib": @(VICEDiskFormat1541),
        @"x64": @(VICEDiskFormat1541),
        @"d71": @(VICEDiskFormat1571),
        @"g71": @(VICEDiskFormat1571),
        @"d81": @(VICEDiskFormat1581),
        @"d80": @(VICEDiskFormat8050),
        @"d82": @(VICEDiskFormat8250),
        @"p64": @(VICEDiskFormatP64),
    };

    NSNumber *fmt = map[ext];
    _diskFormat = fmt ? (VICEDiskFormat)fmt.unsignedIntegerValue : VICEDiskFormatUnknown;
}

// -------------------------------------------------------------------------
// Properties
// -------------------------------------------------------------------------

- (NSString *)displayName
{
    return _imageURL.lastPathComponent.stringByDeletingPathExtension;
}

- (BOOL)isValid
{
    NSString *ext = _imageURL.pathExtension.lowercaseString;
    if (![[VICEDisk supportedPathExtensions] containsObject:ext]) {
        return NO;
    }
    return [[NSFileManager defaultManager] fileExistsAtPath:_imageURL.path];
}

// -------------------------------------------------------------------------
// NSCopying
// -------------------------------------------------------------------------

- (id)copyWithZone:(NSZone *)zone
{
    VICEDisk *copy    = [[[self class] allocWithZone:zone] initWithURL:_imageURL];
    copy.preferredUnit = _preferredUnit;
    copy.readOnly      = _readOnly;
    copy.volumeLabel   = _volumeLabel;
    return copy;
}

// -------------------------------------------------------------------------
// Debug
// -------------------------------------------------------------------------

- (NSString *)description
{
    return [NSString stringWithFormat:@"<%@ %@ unit=%lu>",
            self.class, self.displayName, (unsigned long)_preferredUnit];
}

@end
