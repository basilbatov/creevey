@import QuickLookThumbnailing;
#import "../DYCHDKRaw.h"
#import "../DYImageSource.h"

@interface DYRawThumbnailProvider : QLThumbnailProvider
@end

@implementation DYRawThumbnailProvider

static CGImageRef CreateThumbnail(NSURL *url, NSUInteger pixels) {
	// Quick Look grants access only to the requested file.
	DYCHDKRaw *raw = [DYCHDKRaw rawAtPath:url.path lookForCompanion:NO];
	if (raw) return [raw createThumbnail:pixels applyOrientation:YES];

	// Use Sigma’s full-size JPEG for Retina requests, not its tiny EXIF thumbnail.
	CGImageSourceRef source = DYCreateImageSourceWithURL(url, NULL);
	if (!source) return NULL;
	CFStringRef mode = [url.pathExtension.lowercaseString isEqualToString:@"x3f"] ?
		kCGImageSourceCreateThumbnailFromImageAlways : kCGImageSourceCreateThumbnailFromImageIfAbsent;
	NSDictionary *options = @{
		(__bridge NSString *)mode: @YES,
		(id)kCGImageSourceCreateThumbnailWithTransform: @YES,
		(id)kCGImageSourceThumbnailMaxPixelSize: @(pixels)
	};
	CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
	CFRelease(source);
	return image;
}

- (void)provideThumbnailForFileRequest:(QLFileThumbnailRequest *)request
                    completionHandler:(void (^)(QLThumbnailReply *, NSError *))handler {
	CGSize max = request.maximumSize;
	NSUInteger pixels = MIN(2048, ceil(MAX(max.width, max.height) * request.scale));
	CGImageRef image = CreateThumbnail(request.fileURL, pixels);
	if (!image) {
		handler(nil, [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil]);
		return;
	}

	CGFloat width = CGImageGetWidth(image), height = CGImageGetHeight(image);
	CGFloat fit = MIN(max.width / width, max.height / height);
	CGSize size = CGSizeMake(width * fit, height * fit);
	CGSize canvas = CGSizeMake(MAX(size.width, request.minimumSize.width),
	                           MAX(size.height, request.minimumSize.height));
	// Quick Look may invoke the drawing block after this method returns.
	id contents = CFBridgingRelease(image);
	handler([QLThumbnailReply replyWithContextSize:canvas drawingBlock:^BOOL(CGContextRef context) {
		// Quick Look supplies a pixel-sized bitmap even when the request is in points.
		CGRect bounds = CGContextGetClipBoundingBox(context);
		CGFloat scale = MIN(bounds.size.width / width, bounds.size.height / height);
		CGRect rect = CGRectInset(bounds, (bounds.size.width - width * scale) / 2,
		                         (bounds.size.height - height * scale) / 2);
		CGContextDrawImage(context, rect, (__bridge CGImageRef)contents);
		return YES;
	}], nil);
}
@end
