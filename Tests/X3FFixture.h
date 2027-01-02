@import Cocoa;

// Minimal X3F with a small black JPEG and a larger red/blue JPEG with EXIF.
// All integer fields in the container are little endian.
static void X3FWord(NSMutableData *data, uint32_t value) {
	uint32_t word = CFSwapInt32HostToLittle(value);
	[data appendBytes:&word length:4];
}

static NSData *X3FFixture(int orientation) {
	NSMutableData *file = [NSMutableData dataWithLength:256];
	memcpy(file.mutableBytes, "FOVb\0\0\3\0", 8);
	NSMutableData *entries = [NSMutableData data];
	for (int i = 0; i < 2; i++) {
		int width = i ? 2400 : 48, height = i ? 1800 : 36;
		CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
		CGContextRef ctx = CGBitmapContextCreate(NULL, width, height, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
		CGContextSetRGBFillColor(ctx, i, 0, 0, 1);
		CGContextFillRect(ctx, CGRectMake(0, 0, width/2, height));
		CGContextSetRGBFillColor(ctx, 0, 0, i, 1);
		CGContextFillRect(ctx, CGRectMake(width/2, 0, width/2, height));
		CGImageRef image = CGBitmapContextCreateImage(ctx);
		NSMutableData *jpeg = [NSMutableData data];
		CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)jpeg, CFSTR("public.jpeg"), 1, NULL);
		NSDictionary *props = @{@"Orientation": @(orientation), @"{TIFF}": @{@"Model": @"SIGMA DP3 Merrill"},
			@"{Exif}": @{@"ExposureTime": @(1.0/250), @"DateTimeOriginal": @"2015:06:12 09:00:00"}};
		CGImageDestinationAddImage(dest, image, (__bridge CFDictionaryRef)props);
		NSCAssert(CGImageDestinationFinalize(dest), @"Write X3F JPEG");
		CFRelease(dest);
		CGImageRelease(image);
		CGContextRelease(ctx);
		CGColorSpaceRelease(space);

		X3FWord(entries, (uint32_t)file.length);
		X3FWord(entries, (uint32_t)jpeg.length + 28);
		[entries appendBytes:"IMA2" length:4];
		[file appendBytes:"SECi" length:4];
		X3FWord(file, 0x20000);
		X3FWord(file, 2);
		X3FWord(file, 18);
		X3FWord(file, width);
		X3FWord(file, height);
		X3FWord(file, 0);
		[file appendData:jpeg];
	}
	uint32_t directory = (uint32_t)file.length;
	[file appendBytes:"SECd" length:4];
	X3FWord(file, 0x20000);
	X3FWord(file, 2);
	[file appendData:entries];
	X3FWord(file, directory);
	return file;
}
