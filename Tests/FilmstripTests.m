#import "TestSupport.h"
#import "DYSlideshowOverlays.h"

@interface SlideshowWindow (TestPresentation)
- (NSApplicationPresentationOptions)slideshowPresentationOptions;
@end

void TestViewer(SlideshowWindow *window, DYImageView *view, NSArray<NSString *> *files) {
	DYSlideshowOverlays *overlays = [window valueForKey:@"overlays"];
	NSCAssert(window.slideshowPresentationOptions == NSApplicationPresentationDefault, @"Windowed mode retains the menu bar");
	Key(window, NSRightArrowFunctionKey);
	NSPoint point = NSMakePoint(400, 240);
	[overlays mouseEntered:Mouse(window, NSEventTypeMouseMoved, NSMakePoint(300, 479))];
	NSCAssert(overlays.panelOpen, @"Top-edge crossing opens the strip");
	NSCollectionView *strip = [overlays valueForKeyPath:@"strip.collection"];
	NSIndexPath *selected = [NSIndexPath indexPathForItem:9 inSection:0];
	WaitFor(^BOOL{ return [strip itemAtIndexPath:selected].imageView.image != nil; }, @"thumbnail");
	NSCAssert([strip itemAtIndexPath:selected].selected, @"Selection");
	NSIndexPath *rawIndex = [NSIndexPath indexPathForItem:11 inSection:0];
	WaitFor(^BOOL{ return [strip itemAtIndexPath:rawIndex].imageView.image != nil; }, @"DNG thumbnail");
	NSCAssert([strip itemAtIndexPath:rawIndex].imageView.image.size.width <= 200, @"Bounded RAW thumbnail");
	Key(window, NSRightArrowFunctionKey);
	NSIndexPath *next = [NSIndexPath indexPathForItem:10 inSection:0];
	WaitFor(^BOOL{ return [strip itemAtIndexPath:next].selected; }, @"selection change");
	NSCAssert(fabs(NSMidX([strip itemAtIndexPath:next].view.frame) - NSMidX(strip.visibleRect)) < 2, @"Centered selection");
	[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.25]];
	NSRect target = [strip itemAtIndexPath:selected].view.frame;
	NSPoint click = [strip convertPoint:NSMakePoint(NSMidX(target), NSMidY(target)) toView:nil];
	NSView *hit = [window.contentView hitTest:click];
	NSCAssert([hit isDescendantOf:strip], @"Expected a thumbnail, got %@", hit);
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseDown, click)];
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseUp, click)];
	NSCAssert(window.currentIndex == 9 && !view.zoomMode, @"Click to navigate, got index %lu", window.currentIndex);
	Key(window, NSRightArrowFunctionKey);
	[overlays mouseExited:Mouse(window, NSEventTypeMouseMoved, point)];
	NSCAssert(!overlays.panelOpen, @"Filmstrip exit");

	[window endSlideshow];
	window.fullscreenMode = YES;
	NSCAssert(window.slideshowPresentationOptions == (NSApplicationPresentationHideDock | NSApplicationPresentationHideMenuBar),
		@"Reserve the full-screen top edge for the filmstrip");
	[window startSlideshowAtIndex:11];
	WaitFor(^BOOL{ return view.image != nil; }, @"full-screen DNG");
	NSCAssert(!view.zoomMode && !view.dragMode, @"Full-screen fit");
	NSView *top = [overlays valueForKey:@"topEdge"];
	NSCAssert(NSHeight(top.frame) == 20 + overlays.topInset && NSMaxY(top.frame) == NSHeight(window.contentView.bounds), @"Top trigger");
	overlays.topInset = 32; // simulate a camera housing even on a desktop display
	CGFloat x = NSMidX(top.frame), y = NSMaxY(top.frame);
	for (int i = 0; i < 10; i++) {
		[window sendEvent:Mouse(window, NSEventTypeMouseMoved, NSMakePoint(x, y - 180))];
		NSCAssert(!overlays.panelOpen, @"Exit after a fast pass");
		[window sendEvent:Mouse(window, NSEventTypeMouseMoved, NSMakePoint(x, i % 2 ? y : y - 46))];
		NSCAssert(overlays.panelOpen, @"Activate on the exact edge or below the notch");
		[window sendEvent:Mouse(window, NSEventTypeMouseMoved, NSMakePoint(x, y - 110))];
		NSCAssert(overlays.panelOpen, @"Keep the strip open during the slide-in");
	}
	WaitFor(^BOOL{ return [strip itemAtIndexPath:rawIndex].selected; }, @"full-screen DNG selection");
}
