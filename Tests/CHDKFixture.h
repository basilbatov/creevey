@import Cocoa;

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
