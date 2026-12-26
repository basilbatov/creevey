#import "TestSupport.h"

void TestViewer(SlideshowWindow *window, DYImageView *view, NSArray<NSString *> *files) {
	NSCAssert(!view.zoomMode && !view.showActualSize && !view.scalesUp, @"Initial zoom");
	Key(window, '=');
	view.scalesUp = YES;
	view.showActualSize = YES;
	NSCAssert(view.zoomMode, @"Start at actual pixels before reopening");
	[window endSlideshow];
	[window startSlideshowAtIndex:8];
	WaitFor(^BOOL{ return view.image != nil; }, @"reopened photo");
	NSCAssert(!view.zoomMode && !view.showActualSize && !view.scalesUp, @"Reopen at fit");
	Key(window, '+');
	Key(window, '*');
	NSCAssert(!view.zoomMode && !view.dragMode, @"Reset current photo");
}
