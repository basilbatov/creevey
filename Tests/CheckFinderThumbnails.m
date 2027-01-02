// Run separately with the Phoenix Slides Quick Look extension installed.
@import QuickLookThumbnailing;
#import "CHDKFixture.h"
#import "X3FFixture.h"

static BOOL CheckThumbnail(NSURL *url, NSUInteger scale, BOOL fixture) {
	QLThumbnailGenerationRequest *request = [[QLThumbnailGenerationRequest alloc]
		initWithFileAtURL:url size:CGSizeMake(128, 128) scale:scale
		representationTypes:QLThumbnailGenerationRequestRepresentationTypeThumbnail];
	__block BOOL done = NO, success = NO;
	[QLThumbnailGenerator.sharedGenerator generateBestRepresentationForRequest:request
		completionHandler:^(QLThumbnailRepresentation *thumbnail, NSError *error) {
			dispatch_async(dispatch_get_main_queue(), ^{
				CGImageRef image = thumbnail.CGImage;
				if (image && thumbnail.type == QLThumbnailRepresentationTypeThumbnail) {
					size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
					NSLog(@"%@ thumbnail %zu × %zu", url.lastPathComponent, w, h);
					if (fixture) CheckColors([[NSImage alloc] initWithCGImage:image size:NSZeroSize]);
					success = !fixture || (w == 128 * scale && h == 96 * scale);
				} else NSLog(@"Thumbnail failed: %@", error);
				done = YES;
			});
		}];
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:20];
	while (!done && deadline.timeIntervalSinceNow > 0)
		[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
	if (!done) NSLog(@"Thumbnail timed out");
	return success;
}

int main(int argc, const char *argv[]) {
	@autoreleasepool {
		if (argc > 1) return CheckThumbnail([NSURL fileURLWithPath:@(argv[1])], 2, NO) ? 0 : 1;
		// Distinct URLs keep a cached result at one scale from masking bugs at the other.
		for (NSUInteger scale = 1; scale <= 2; scale++) {
			for (NSString *ext in @[@"CRW", @"X3F"]) {
				NSString *name = [NSUUID.UUID.UUIDString stringByAppendingPathExtension:ext];
				NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
				NSData *fixture = [ext isEqualToString:@"X3F"] ? X3FFixture(1) : SensorDump();
				if (![fixture writeToURL:url atomically:YES]) return 1;
				@try {
					if (!CheckThumbnail(url, scale, YES)) return 1;
				} @finally {
					[NSFileManager.defaultManager removeItemAtURL:url error:NULL];
				}
			}
		}
	}
	return 0;
}
