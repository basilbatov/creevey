#import "TestSupport.h"
#import "CreeveyController.h"
#import "CreeveyMainWindowController.h"
#import "DYCHDKRaw.h"
#import "DYExiftags.h"
#import "DYImageCache.h"
#import "DYSlideshowOverlays.h"

@interface DYFilmstrip (ImageIO)
+ (NSImage *)imageIOThumbnailAtURL:(NSURL *)url cache:(NSURLCache *)cache;
@end

// Four repeating samples (a,b,a,b) in one Canon 12-bit packing group.
static void Pack(uint8_t *p, int a, int b) {
	p[0] = p[5] = (a << 4) | (b >> 8);
	p[1] = p[2] = a >> 4;
	p[3] = p[4] = b;
}

static NSData *SensorDump(void) {
	NSMutableData *data = [NSMutableData dataWithLength:4080 * 3048 * 3 / 2];
	uint8_t *p = data.mutableBytes;
	for (int y = 0; y < 3048; y++) {
		for (int x = 0; x < 4080; x += 4, p += 6) {
			if (x < 48 || x >= 4048 || y < 32 || y >= 3032) Pack(p, 127, 127);
			else if (y % 2 == 0) Pack(p, x < 2048 ? 1650 : 200, 550);
			else Pack(p, 550, x < 2048 ? 200 : 1650);
		}
	}
	return data;
}

static void CheckColors(NSImage *image) {
	// A successful ImageIO call alone doesn't guarantee valid Bayer pixels.
	CGImageRef ref = [image CGImageForProposedRect:NULL context:nil hints:nil];
	uint8_t rgb[4][4] = {};
	CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CGContextRef context = CGBitmapContextCreate(rgb, 4, 1, 8, sizeof(rgb), space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
	CGContextDrawImage(context, CGRectMake(0, 0, 4, 1), ref);
	CGContextRelease(context);
	CGColorSpaceRelease(space);
	NSCAssert(rgb[0][0] > rgb[0][2] + 60 && rgb[3][2] > rgb[3][0] + 60, @"Expected red left, blue right");
}

static void WriteCompanion(NSString *path) {
	// A black JPEG makes it obvious if the slideshow substitutes the preview.
	CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
	CGContextRef ctx = CGBitmapContextCreate(NULL, 4000, 3000, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
	CGImageRef image = CGBitmapContextCreateImage(ctx);
	CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], CFSTR("public.jpeg"), 1, NULL);
	NSDictionary *props = @{@"Orientation": @8, @"{TIFF}": @{@"Make": @"Canon", @"Model": @"Canon DIGITAL IXUS 100 IS"},
		@"{Exif}": @{@"ExposureTime": @(1.0/250), @"DateTimeOriginal": @"2020:03:01 12:00:00"}};
	CGImageDestinationAddImage(dest, image, (__bridge CFDictionaryRef)props);
	NSCAssert(CGImageDestinationFinalize(dest), @"Write JPEG");
	CFRelease(dest);
	CGImageRelease(image);
	CGContextRelease(ctx);
	CGColorSpaceRelease(space);
}

void TestViewer(SlideshowWindow *window, DYImageView *view, NSArray<NSString *> *files) {
	[window endSlideshow];
	NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
	NSFileManager *fm = NSFileManager.defaultManager;
	NSCAssert([fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:NULL], @"Create fixture directory");
	NSString *single = [dir stringByAppendingPathComponent:@"alone.crw"];
	NSString *pair = [dir stringByAppendingPathComponent:@"CRW_0123.CRW"];
	NSString *jpeg = [dir stringByAppendingPathComponent:@"IMG_0123.JPG"];
	@try {
		NSData *dump = SensorDump();
		NSCAssert([dump writeToFile:single atomically:YES] && [dump writeToFile:pair atomically:YES], @"Write sensor data");
		NSDate *standaloneDate = [NSDate dateWithTimeIntervalSince1970:1640995200]; // January 2022
		NSCAssert([fm setAttributes:@{NSFileModificationDate: standaloneDate} ofItemAtPath:single error:NULL], @"Set RAW date");
		CreeveyController *controller = [[CreeveyController alloc] init];
		NSCAssert([controller shouldShowFile:[NSURL fileURLWithPath:pair]], @"CRW in folder list");
		DYImageCache *browser = controller.thumbsCache;
		browser.boundingSize = NSMakeSize(160, 160);
		NSCAssert([browser cacheFile:single fullSize:DYImageQualityLow], @"Standalone browser preview");
		DYImageInfo *info = [browser infoForKey:single];
		NSCAssert(info.image.size.width == 160 && info->pixelSize.width == 4000, @"Preview and original sizes");
		CheckColors(info.image);
		[browser endAccess:single];

		WriteCompanion(jpeg);
		NSCAssert([browser cacheFile:pair fullSize:DYImageQualityLow], @"Paired browser preview");
		DYImageInfo *preview = [browser infoForKey:pair];
		NSCAssert(preview->exifOrientation == 8 && preview.image.size.width == 160, @"Browser handles rotation once");
		[browser endAccess:pair];
		NSCAssert([DYExiftags orientationForFile:pair] == 8, @"JPEG orientation");
		NSString *tags = [DYExiftags tagsForFile:pair moreTags:NO];
		NSCAssert([tags containsString:@"Canon DIGITAL IXUS 100 IS"] && [tags containsString:@"1/250s"], @"Companion EXIF");
		NSCAssert(![[DYExiftags tagsForFile:single moreTags:NO] containsString:@"1/250s"], @"Standalone metadata");
		NSCAssert(ComparatorForSortOrder(3)(pair, single) == NSOrderedAscending, @"Sort using the JPEG capture date");
		window.autoRotate = YES;
		[window setFilenames:@[pair, single] basePath:dir comparator:nil sortOrder:1];
		[window startSlideshowAtIndex:0];
		WaitFor(^BOOL{ return view.image && view.rotation != 0; }, @"portrait CHDK slide");
		CheckColors(view.image);
		[window sendEvent:Mouse(window, NSEventTypeLeftMouseDown, NSMakePoint(320, 240))];
		WaitFor(^BOOL{ return NSEqualSizes(view.image.size, NSMakeSize(4000,3000)); }, @"full resolution CHDK loupe");
		CheckColors(view.image);
		[window sendEvent:Mouse(window, NSEventTypeLeftMouseUp, NSMakePoint(320, 240))];
		Key(window, NSRightArrowFunctionKey);
		WaitFor(^BOOL{ return [[window valueForKey:@"displayedFile"] isEqual:single]; }, @"standalone CHDK slide");
		CheckColors(view.image);
		DYSlideshowOverlays *overlays = [window valueForKey:@"overlays"];
		[overlays mouseEntered:Mouse(window, NSEventTypeMouseMoved, NSMakePoint(300, NSHeight(overlays.bounds) - 1))];
		NSCollectionView *strip = [overlays valueForKeyPath:@"strip.collection"];
		NSIndexPath *index = [NSIndexPath indexPathForItem:1 inSection:0];
		WaitFor(^BOOL{ return [strip itemAtIndexPath:index].imageView.image != nil; }, @"standalone filmstrip preview");
		NSImage *thumb = [strip itemAtIndexPath:index].imageView.image;
		NSCAssert(thumb.size.width <= 200, @"Filmstrip thumbnail size");
		CheckColors(thumb);
		NSIndexPath *portrait = [NSIndexPath indexPathForItem:0 inSection:0];
		WaitFor(^BOOL{ return [strip itemAtIndexPath:portrait].imageView.image != nil; }, @"paired filmstrip preview");
		NSSize size = [strip itemAtIndexPath:portrait].imageView.image.size;
		NSCAssert(size.height > size.width && size.height <= 200, @"Rotate the filmstrip preview");
		[window endSlideshow];

		NSURLCache *cache = [[NSURLCache alloc] initWithMemoryCapacity:1024*1024 diskCapacity:0 directoryURL:nil];
		NSURL *url = [NSURL fileURLWithPath:pair];
		NSImage *cached = [DYFilmstrip imageIOThumbnailAtURL:url cache:cache];
		NSCAssert(cached.size.height > cached.size.width && cache.currentMemoryUsage > 0, @"Cache the portrait preview");
		NSCAssert([fm setAttributes:@{NSFileModificationDate: [NSDate dateWithTimeIntervalSince1970:1]} ofItemAtPath:jpeg error:NULL],
			@"Change JPEG date");
		NSCAssert(![DYCHDKRaw rawAtPath:pair].jpegPath, @"Reject mismatched JPEG");
		NSCAssert(ComparatorForSortOrder(3)(pair, single) == NSOrderedDescending, @"Fall back to the RAW modification date");
		NSImage *updated = [DYFilmstrip imageIOThumbnailAtURL:url cache:cache];
		NSCAssert(updated.size.width > updated.size.height, @"Do not reuse a mismatched portrait");
		CheckColors(updated);
		NSCAssert([fm removeItemAtPath:jpeg error:NULL], @"Remove generated companion");
		CheckColors([DYFilmstrip imageIOThumbnailAtURL:url cache:cache]);
		NSString *bad = [dir stringByAppendingPathComponent:@"other.CRW"];
		NSCAssert([fm copyItemAtPath:files[11] toPath:bad error:NULL], @"DNG with a CRW extension");
		NSCAssert(![DYCHDKRaw rawAtPath:bad] && [[DYExiftags tagsForFile:bad moreTags:NO] containsString:@"Example Test RAW"],
			@"Let ImageIO read DNGs saved with a CRW extension");
		NSMutableData *other = [dump mutableCopy];
		memcpy(other.mutableBytes, "II\x1a\0\0\0HEAPCCDR", 14);
		NSCAssert([other writeToFile:bad atomically:YES] && ![DYCHDKRaw rawAtPath:bad], @"Respect native Canon headers");
		memset(other.mutableBytes, 0, 512);
		NSCAssert([other writeToFile:bad atomically:YES] && ![DYCHDKRaw rawAtPath:bad], @"File size alone is insufficient");
		NSCAssert([[dump subdataWithRange:NSMakeRange(0, 1024)] writeToFile:bad atomically:YES] &&
			![DYCHDKRaw rawAtPath:bad], @"Reject truncated sensor dump");
		NSCAssert([[NSData dataWithContentsOfFile:single] isEqual:dump], @"Original unchanged");
	} @finally {
		[fm removeItemAtPath:dir error:NULL];
	}
}
