#import "TestSupport.h"
#import "DYImageCache.h"

static void CheckPoint(NSPoint point, NSPoint expected) {
	NSCAssert(fabs(point.x - expected.x) < .001 && fabs(point.y - expected.y) < .001,
		@"Expected %@, got %@", NSStringFromPoint(expected), NSStringFromPoint(point));
}

void TestViewer(SlideshowWindow *window, DYImageView *view, NSArray<NSString *> *files) {
	NSString *a = files[8], *b = files[9];
	NSPoint point = NSMakePoint(400, 240);
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseDown, point)];
	NSCAssert(window.isLoupeZoomActive && view.currentZoom == 1, @"Loupe should snap open");
	CheckPoint(view.normalizedImageCenter, NSMakePoint(.625, .5));
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseDragged, NSMakePoint(360, 255))];
	NSPoint center = view.normalizedImageCenter;
	NSCAssert(center.x > .625 && center.y < .5, @"Drag direction");
	Key(window, NSRightArrowFunctionKey);
	WaitFor(^BOOL{ return [[window valueForKey:@"displayedFile"] isEqual:b]; }, @"next photo");
	NSCAssert(window.isLoupeZoomActive && view.currentZoom == 1, @"Sticky loupe");
	CheckPoint(view.normalizedImageCenter, center);
	Key(window, NSLeftArrowFunctionKey);
	WaitFor(^BOOL{ return [[window valueForKey:@"displayedFile"] isEqual:a]; }, @"previous photo");
	CheckPoint(view.normalizedImageCenter, center);
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseUp, point)];
	NSCAssert(!window.isLoupeZoomActive && !view.zoomMode && !view.dragMode, @"Snap back to fit");

	Key(window, 'r');
	Key(window, 'f');
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseDown, NSMakePoint(20, 200))];
	NSCAssert(!window.isLoupeZoomActive, @"Ignore clicks in the margins");
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseDown, NSMakePoint(365, 240))];
	CheckPoint(view.normalizedImageCenter, NSMakePoint(.625, .5));
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseUp, NSMakePoint(365, 240))];
	NSCAssert(!view.zoomMode && view.imageFlipped && view.rotation != 0, @"Keep orientation on release");

	// Force a downsampled preview on any display. A late full-size callback
	// must honor the latest mouse state, even after the button was released.
	Key(window, '*');
	DYImageCache *cache = [window valueForKey:@"imgCache"];
	cache.boundingSize = NSMakeSize(800, 600);
	[window uncacheImage:a];
	WaitFor(^BOOL{ return view.image.size.width == 800; }, @"downsampled preview");
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseDown, point)];
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseUp, point)];
	WaitFor(^BOOL{ return view.image.size.width == 3200; }, @"late full-size photo");
	NSCAssert(!window.isLoupeZoomActive && !view.zoomMode, @"Release wins over pending decode");
	[window uncacheImage:a];
	WaitFor(^BOOL{ return view.image.size.width == 800; }, @"second preview");
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseDown, point)];
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseDragged, NSMakePoint(360, 256))];
	NSPoint previewCenter = view.normalizedImageCenter;
	WaitFor(^BOOL{ return view.image.size.width == 3200; }, @"full-size photo while panning");
	CheckPoint(view.normalizedImageCenter, previewCenter);
	NSCAssert(view.currentZoom == 1 && window.isLoupeZoomActive, @"Keep loupe during full-size upgrade");
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseUp, point)];

	[window sendEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:point
		modifierFlags:NSEventModifierFlagShift timestamp:0 windowNumber:window.windowNumber
		context:nil eventNumber:0 clickCount:1 pressure:1]];
	NSCAssert(view.currentZoom == 2, @"Shift-click for 2× inspection");
	Key(window, NSRightArrowFunctionKey);
	WaitFor(^BOOL{ return [[window valueForKey:@"displayedFile"] isEqual:b]; }, @"2× comparison");
	NSCAssert(view.currentZoom == 2, @"Keep 2× through navigation");
	CheckPoint(view.normalizedImageCenter, NSMakePoint(.625, .5));
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseUp, point)];
	NSCAssert(!view.zoomMode, @"Return from 2× to fit");
}
