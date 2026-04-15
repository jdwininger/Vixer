/**
 * main.m — Vixer application entry point.
 *
 * VICEAppController is an NSDocumentController subclass (not NSApplication),
 * so we wire it up as the delegate manually instead of using NSApplicationMain
 * with NSPrincipalClass.
 */

#import <Cocoa/Cocoa.h>
#import "VICEAppController.h"

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        // Instantiating VICEAppController first registers it as the
        // shared NSDocumentController before the app object exists.
        VICEAppController *appController = [[VICEAppController alloc] init];
        NSApplication *app = [NSApplication sharedApplication];
        app.delegate = appController;
        [app run];
    }
    return 0;
}
