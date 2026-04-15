/**
 * VICEROMPanelView.h
 *
 * NSView subclass used as the ROM tab panel in VICEPreferencesController.
 *
 * Background: NSDraggingDestination methods must be implemented on the
 * NSView that calls registerForDraggedTypes:, not on its owning window
 * controller.  This class forwards every drag event to its dragDelegate
 * (the preferences controller), keeping that logic consolidated there.
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@protocol VICEROMPanelViewDragDelegate <NSObject>
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender;
- (void)draggingExited:(nullable id<NSDraggingInfo>)sender;
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender;
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender;
@end

@interface VICEROMPanelView : NSView <NSDraggingDestination>

/// Set to the owning VICEPreferencesController.
@property (nonatomic, weak, nullable) id<VICEROMPanelViewDragDelegate> dragDelegate;

@end

NS_ASSUME_NONNULL_END
