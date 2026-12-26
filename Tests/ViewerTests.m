#import "TestSupport.h"
#import "DYImageCache.h"

// A higher-quality decode can replace a preview between visits.
static BOOL Showing(SlideshowWindow *window, DYImageView *view, NSUInteger index) {
	DYImageCache *cache = [window valueForKey:@"imgCache"];
	return window.currentIndex == index && view.image && view.image == [cache infoForKey:window.currentFile].image;
}

void TestViewer(SlideshowWindow *window, DYImageView *view, NSArray<NSString *> *files) {
	WaitFor(^BOOL{ return Showing(window, view, 8); }, @"starting image");
	Key(window, NSRightArrowFunctionKey);
	WaitFor(^BOOL{ return Showing(window, view, 9); }, @"next image");
	Key(window, NSLeftArrowFunctionKey);
	WaitFor(^BOOL{ return Showing(window, view, 8); }, @"previous image");
}
