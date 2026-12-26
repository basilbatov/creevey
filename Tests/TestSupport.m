#import "TestSupport.h"
#import "CreeveyController.h"

void WaitFor(BOOL (^ready)(void), NSString *description) {
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
	while (!ready() && deadline.timeIntervalSinceNow > 0)
		[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
	NSCAssert(ready(), @"Timed out waiting for %@", description);
}

static NSString *Fixture(NSString *name, int width, int height, double seconds) {
	NSURL *url = [NSURL fileURLWithPath:[@"build" stringByAppendingPathComponent:name]];
	CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
	CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
	CGImageRef image = CGBitmapContextCreateImage(context);
	CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.tiff"), 1, NULL);
	NSDictionary *properties = @{
		@"{TIFF}": @{@"Make": @"Example", @"Model": @"Example 50", @"Compression": @5},
		@"{Exif}": @{@"FNumber": @2.8, @"ExposureTime": @(seconds), @"ISOSpeedRatings": @[@400],
			@"FocalLength": @35, @"FocalLenIn35mmFilm": @52, @"ExposureBiasValue": @(-0.7),
			@"LensModel": @"Prime 35", @"MeteringMode": @5, @"WhiteBalance": @0}
	};
	CGImageDestinationAddImage(dest, image, (__bridge CFDictionaryRef)properties);
	BOOL saved = CGImageDestinationFinalize(dest);
	NSCAssert(saved, @"Failed to generate fixture");
	CFRelease(dest);
	CGImageRelease(image);
	CGContextRelease(context);
	CGColorSpaceRelease(space);
	return url.path;
}

// Avoid stealing keyboard focus from the developer while sending local test events.
@interface ViewerTestWindow : SlideshowWindow
@end
@implementation ViewerTestWindow
- (void)makeKeyAndOrderFront:(id)sender { [self orderBack:sender]; }
- (BOOL)isKeyWindow { return YES; }
- (NSPoint)mouseLocationOutsideOfEventStream { return NSMakePoint(-1, -1); }
@end

NSEvent *Mouse(NSWindow *window, NSEventType type, NSPoint location) {
	return [NSEvent mouseEventWithType:type location:location modifierFlags:0 timestamp:0
		windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
}

void Key(NSWindow *window, unichar key) {
	NSString *s = [NSString stringWithCharacters:&key length:1];
	[window keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
		windowNumber:window.windowNumber context:nil characters:s charactersIgnoringModifiers:s isARepeat:NO keyCode:0]];
}

static void TestSlideshow(NSString *a, NSString *b, NSString *raw) {
	[NSUserDefaults.standardUserDefaults registerDefaults:@{@"seenSlideshowIntro": @YES}];
	ViewerTestWindow *window = [[ViewerTestWindow alloc] initWithContentRect:NSMakeRect(-5000, 0, 640, 480)
		styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
	window.alphaValue = 0;
	[window awakeFromNib];
	window.fullscreenMode = NO;
	[window orderBack:nil];
	[window setContentSize:NSMakeSize(640, 480)];
	NSMutableSet *groups[NUM_FNKEY_CATS] = {};
	[window setCats:groups];
	NSMutableArray *files = [NSMutableArray array];
	for (int i = 0; i < 20; i++) [files addObject:i % 2 ? b : a];
	files[11] = raw;
	[window setFilenames:files basePath:a.stringByDeletingLastPathComponent comparator:nil sortOrder:1];
	[window startSlideshowAtIndex:8];
	DYImageView *view = [window valueForKey:@"imgView"];
	WaitFor(^BOOL{ return view.image != nil; }, @"initial fit");
	TestViewer(window, view, files);
	[window endSlideshow];
}

int main(void) {
	@autoreleasepool {
		NSString *a = Fixture(@"ViewerA.tiff", 3200, 2400, 1.0/250);
		NSString *b = Fixture(@"ViewerB.tiff", 4000, 3000, 2.5);
		NSString *raw = [NSURL fileURLWithPath:@"build/ViewerFixture.dng"].path;
		@try {
			[NSApplication sharedApplication];
			TestSlideshow(a, b, raw);
		} @catch (NSException *exception) {
			NSLog(@"%@", exception);
			return 1;
		}
		NSLog(@"%@ passed", NSProcessInfo.processInfo.processName);
	}
	return 0;
}
