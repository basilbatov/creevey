#import "TestSupport.h"
#import "DYSlideshowOverlays.h"

@interface SlideshowWindow (TestPresentation)
- (NSApplicationPresentationOptions)slideshowPresentationOptions;
@end

@interface DYFilmstrip (ImageIO)
+ (NSImage *)imageIOThumbnailAtURL:(NSURL *)url cache:(NSURLCache *)cache;
@end

@interface CountingCache : NSURLCache
@property NSUInteger writes;
@property NSURLRequest *lastKey;
@end

@implementation CountingCache
- (void)storeCachedResponse:(NSCachedURLResponse *)response forRequest:(NSURLRequest *)request {
	_writes++;
	_lastKey = request;
	[super storeCachedResponse:response forRequest:request];
}
@end

static void CheckThumbnailCache(NSString *file) {
	// Use a private cache so the test never touches the viewer's photo cache.
	CountingCache *cache = [[CountingCache alloc] initWithMemoryCapacity:1024*1024 diskCapacity:0 directoryURL:nil];
	NSFileManager *fm = NSFileManager.defaultManager;
	NSURL *url = [fm.temporaryDirectory URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".tiff"]];
	@try {
		NSCAssert([fm copyItemAtPath:file toPath:url.path error:nil], @"Copy test photo");
		NSImage *first = [DYFilmstrip imageIOThumbnailAtURL:url cache:cache];
		NSCAssert(first && cache.writes == 1, @"First read creates one preview");
		NSURLRequest *key = cache.lastKey;
		NSCAssert(![key.URL.absoluteString containsString:url.lastPathComponent], @"No photo name in cache index");
		NSImage *again = [DYFilmstrip imageIOThumbnailAtURL:url cache:cache];
		NSCAssert(NSEqualSizes(first.size, again.size) && cache.writes == 1, @"Reuse encoded preview");
		NSCAssert([fm setAttributes:@{NSFileModificationDate:[NSDate dateWithTimeIntervalSince1970:1]}
			ofItemAtPath:url.path error:nil], @"Change photo modification date");
		NSCAssert([DYFilmstrip imageIOThumbnailAtURL:url cache:cache] && cache.writes == 2 &&
			![key isEqual:cache.lastKey], @"Editing a photo invalidates its cached preview");
		[fm removeItemAtURL:url error:nil];
		NSCAssert(![DYFilmstrip imageIOThumbnailAtURL:url cache:cache], @"A deleted photo cannot be loaded from cache");
	} @finally {
		[fm removeItemAtURL:url error:nil];
	}
}

static void Scroll(NSScrollView *scroll, CGScrollEventUnit units, int vertical, int horizontal) {
	CGEventRef event = CGEventCreateScrollWheelEvent(NULL, units, 2, vertical, horizontal);
	[scroll scrollWheel:[NSEvent eventWithCGEvent:event]];
	CFRelease(event);
}

static void ClickThumbnail(SlideshowWindow *window, NSCollectionView *strip, NSUInteger index) {
	NSIndexPath *path = [NSIndexPath indexPathForItem:index inSection:0];
	NSRect target = [strip itemAtIndexPath:path].view.frame;
	NSPoint click = [strip convertPoint:NSMakePoint(NSMidX(target), NSMidY(target)) toView:nil];
	NSView *hit = [window.contentView hitTest:click];
	NSCAssert([hit isDescendantOf:strip], @"Expected a thumbnail, got %@", hit);
	CGFloat before = NSMinX(strip.visibleRect);
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseDown, click)];
	[window sendEvent:Mouse(window, NSEventTypeLeftMouseUp, click)];
	NSCAssert(window.currentIndex == index && [strip itemAtIndexPath:path].selected, @"Click selects the photo");
	NSCAssert(NSMinX(strip.visibleRect) == before, @"Click moved the strip from %g to %g", before, NSMinX(strip.visibleRect));
	NSCAssert([[strip indexPathForItemAtPoint:[strip convertPoint:click fromView:nil]] isEqual:path], @"Photo stays under pointer");
}

void TestViewer(SlideshowWindow *window, DYImageView *view, NSArray<NSString *> *files) {
	DYSlideshowOverlays *overlays = [window valueForKey:@"overlays"];
	NSCAssert(window.slideshowPresentationOptions == NSApplicationPresentationDefault, @"Windowed mode retains the menu bar");
	NSCache *memory = [overlays valueForKeyPath:@"strip.cache"];
	WaitFor(^BOOL{ return [memory objectForKey:files[11]] != nil; }, @"Prepare neighboring DNG before hover");
	NSImage *prepared = [memory objectForKey:files[11]];
	NSCAssert(!overlays.panelOpen, @"Preparing thumbnails leaves the panel closed");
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
	NSCAssert([strip itemAtIndexPath:rawIndex].imageView.image == prepared, @"Use the prepared thumbnail");
	Key(window, NSRightArrowFunctionKey);
	NSIndexPath *next = [NSIndexPath indexPathForItem:10 inSection:0];
	WaitFor(^BOOL{ return [strip itemAtIndexPath:next].selected; }, @"selection change");
	NSCAssert(fabs(NSMidX([strip itemAtIndexPath:next].view.frame) - NSMidX(strip.visibleRect)) < 2, @"Centered selection");
	[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.25]];
	ClickThumbnail(window, strip, 8);
	ClickThumbnail(window, strip, 12);
	ClickThumbnail(window, strip, 9);
	NSCAssert(!view.zoomMode, @"Clicking a thumbnail does not zoom");
	NSScrollView *scroll = strip.enclosingScrollView;
	for (int i = 0; i < 3; ++i) Scroll(scroll, kCGScrollEventUnitLine, 200, 0);
	NSCAssert(NSMinX(scroll.contentView.bounds) == 0, @"Mouse wheel stops at the first thumbnail");
	for (int i = 0; i < 3; ++i) Scroll(scroll, kCGScrollEventUnitPixel, 0, -8000);
	NSCAssert(fabs(NSMaxX(scroll.contentView.bounds) - NSMaxX(strip.frame)) < 1, @"Trackpad stops at last thumbnail");
	WaitFor(^BOOL{
		for (NSIndexPath *path in strip.indexPathsForVisibleItems) {
			NSImage *shown = [strip itemAtIndexPath:path].imageView.image;
			if (!shown || shown != [memory objectForKey:files[path.item]]) return NO;
		}
		return strip.visibleItems.count > 0;
	}, @"Recycled items display the correct previews after rapid scrolling");
	ClickThumbnail(window, strip, 18);
	ClickThumbnail(window, strip, 17);
	Key(window, NSRightArrowFunctionKey);
	NSIndexPath *afterClick = [NSIndexPath indexPathForItem:18 inSection:0];
	NSCAssert([strip itemAtIndexPath:afterClick].selected, @"Arrow key after pointer selection");
	Key(window, NSLeftArrowFunctionKey);
	Key(window, NSLeftArrowFunctionKey);
	NSIndexPath *previous = [NSIndexPath indexPathForItem:16 inSection:0];
	NSCAssert(fabs(NSMidX([strip itemAtIndexPath:previous].view.frame) - NSMidX(strip.visibleRect)) < 2, @"Arrow keys resume centering");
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
	[window endSlideshow];
	window.fullscreenMode = NO;
	[window setFilenames:[files subarrayWithRange:NSMakeRange(0, 2)] basePath:files[0].stringByDeletingLastPathComponent comparator:nil sortOrder:1];
	[window startSlideshowAtIndex:1];
	[overlays mouseEntered:Mouse(window, NSEventTypeMouseMoved, NSMakePoint(100, NSHeight(overlays.bounds) - 1))];
	WaitFor(^BOOL{ return [strip itemAtIndexPath:[NSIndexPath indexPathForItem:1 inSection:0]].selected; }, @"short strip");
	for (int sign = -1; sign <= 1; sign += 2) {
		Scroll(scroll, kCGScrollEventUnitPixel, 0, sign * 500);
		NSCAssert(NSMinX(scroll.contentView.bounds) == 0, @"A strip narrower than the window stays still");
	}
	CheckThumbnailCache(files[0]);
}
