/**
 * VICEROMPanelView.m
 */

#import "VICEROMPanelView.h"

@implementation VICEROMPanelView

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender
{
    id<VICEROMPanelViewDragDelegate> d = _dragDelegate;
    return d ? [d draggingEntered:sender] : NSDragOperationNone;
}

- (void)draggingExited:(nullable id<NSDraggingInfo>)sender
{
    [_dragDelegate draggingExited:sender];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender
{
    return [_dragDelegate prepareForDragOperation:sender];
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender
{
    return [_dragDelegate performDragOperation:sender];
}

@end
