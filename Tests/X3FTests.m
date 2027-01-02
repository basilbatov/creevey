#import "TestSupport.h"
#import "X3FFixture.h"
#import "CreeveyController.h"
#import "CreeveyMainWindowController.h"
#import "DYExiftags.h"
#import "DYImageCache.h"
#import "DYImageSource.h"
#import "DYSlideshowOverlays.h"

@interface DYFilmstrip (ImageIO)
+ (NSImage *)imageIOThumbnailAtURL:(NSURL *)url cache:(NSURLCache *)cache;
@end

void TestViewer(SlideshowWindow *window, DYImageView *view, NSArray<NSString *> *files) {
	[window endSlideshow];
	NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
	NSFileManager *fm = NSFileManager.defaultManager;
	NSCAssert([fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:NULL], @"Create directory");
	NSString *path = [dir stringByAppendingPathComponent:@"portrait.X3F"];
	NSURL *url = [NSURL fileURLWithPath:path];
	@try {
		NSData *photo = X3FFixture(8);
		NSCAssert([photo writeToURL:url atomically:YES], @"Write X3F");
		CreeveyController *controller = [[CreeveyController alloc] init];
		NSCAssert([controller shouldShowFile:url], @"Include Sigma files in folder lists");
		DYImageCache *browser = controller.thumbsCache;
		browser.boundingSize = NSMakeSize(160, 160);
		NSCAssert([browser cacheFile:path fullSize:DYImageQualityLow], @"Browser thumbnail");
		DYImageInfo *info = [browser infoForKey:path];
		NSCAssert(info.image.size.width == 160 && info->pixelSize.width == 2400 &&
			info->exifOrientation == 8, @"Select the large preview and preserve rotation");
		[browser endAccess:path];
		NSString *tags = [DYExiftags tagsForFile:path moreTags:NO];
		NSCAssert([tags containsString:@"SIGMA DP3 Merrill"] && [tags containsString:@"1/250s"], @"Camera and shutter");
		NSCAssert(ComparatorForSortOrder(3)(path, files[0]) == NSOrderedAscending, @"Sort on embedded capture time");
		NSImage *strip = [DYFilmstrip imageIOThumbnailAtURL:url cache:nil];
		NSCAssert(strip.size.height == 200 && strip.size.width == 150, @"Portrait filmstrip thumbnail");
		window.autoRotate = YES;
		[window setFilenames:@[path] basePath:dir comparator:nil sortOrder:1];
		[window startSlideshowAtIndex:0];
		WaitFor(^BOOL{ return view.image && view.rotation != 0; }, @"Rotated X3F slide");
		[window sendEvent:Mouse(window, NSEventTypeLeftMouseDown, NSMakePoint(320, 240))];
		WaitFor(^BOOL{ return NSEqualSizes(view.image.size, NSMakeSize(2400,1800)); }, @"Full-size Sigma loupe");
		[window sendEvent:Mouse(window, NSEventTypeLeftMouseUp, NSMakePoint(320, 240))];
		[window endSlideshow];
		NSCAssert([[NSData dataWithContentsOfURL:url] isEqual:photo], @"Original unchanged");

		NSURL *bad = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"broken.x3f"]];
		for (NSNumber *offset in @[@0, @(photo.length - 4), @(photo.length - 32)]) {
			NSMutableData *broken = photo.mutableCopy;
			memset((uint8_t *)broken.mutableBytes + offset.unsignedIntegerValue, 0xff, 4);
			NSCAssert([broken writeToURL:bad atomically:YES] && !DYCreateImageSourceWithURL(bad, NULL),
			          @"Reject invalid signature, directory pointer or count");
		}
	} @finally {
		[fm removeItemAtPath:dir error:NULL];
	}
}
