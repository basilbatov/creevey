#import "DYCHDKRaw.h"
#include <sys/stat.h>

// DIGITAL IXUS 100 IS / PowerShot SD780 IS. Sensor geometry, CFA and
// color matrix from https://github.com/pelrun/CHDK/blob/master/platform/ixus100_sd780/platform_camera.h
// Center the output in the active rectangle (40,24)–(4056,3040).
enum {
	SensorWidth = 4080, SensorHeight = 3048, SensorStride = SensorWidth * 3 / 2,
	Width = 4000, Height = 3000, Left = 48, Top = 32, Stride = Width * 3 / 2,
	Black = 127, White = 4095, BorderSamples = 64
};

// A file length alone is ambiguous. Check the optically masked first row
// for 12-bit black samples in Canon's word order, without reading the photo.
static BOOL HasBlackBorder(const uint8_t *bytes) {
	if (!memcmp(bytes, "II", 2) || !memcmp(bytes, "MM", 2)) return NO;
	int blackSamples = 0;
	for (int i = 0; i < BorderSamples; i++) {
		int value = bytes[6*i+1] << 4 | bytes[6*i] >> 4;
		if (abs(value - Black) < 80) blackSamples++;
	}
	return blackSamples >= BorderSamples * 3 / 4;
}

// Supply ImageIO with a single-strip little-endian DNG in memory. The
// packed 12-bit samples stay lossless and never need a temporary file.
typedef struct {
	uint16_t tag, type;
	uint32_t count, value;
} TIFFEntry;

typedef struct __attribute__((packed)) {
	uint16_t order, magic;
	uint32_t directory;
	uint16_t count;
	TIFFEntry entries[24];
	uint32_t next;
	char make[6], model[26];
	int32_t matrix[9][2];
	uint32_t neutral[3][2];
} DNGHeader;

static const DNGHeader Header = {
	.order = 0x4949, .magic = 42, .directory = offsetof(DNGHeader, count),
	.count = sizeof(Header.entries) / sizeof(TIFFEntry),
	.entries = {
		{254, 4, 1, 0}, {256, 4, 1, Width}, {257, 4, 1, Height},
		{258, 3, 1, 12}, {259, 3, 1, 1}, {262, 3, 1, 32803}, // uncompressed CFA
		{271, 2, sizeof(Header.make), offsetof(DNGHeader, make)},
		{272, 2, sizeof(Header.model), offsetof(DNGHeader, model)},
		{273, 4, 1, sizeof(DNGHeader)}, {274, 3, 1, 1}, // strip offset, orientation
		{277, 3, 1, 1}, {278, 4, 1, Height}, {279, 4, 1, Stride * Height}, {284, 3, 1, 1},
		{33421, 3, 2, 0x00020002}, {33422, 1, 4, 0x02010100}, // 2×2 RGGB
		{50706, 1, 4, 0x0401}, {50707, 1, 4, 0x0101}, // DNG 1.4
		{50708, 2, sizeof(Header.model), offsetof(DNGHeader, model)},
		{50714, 3, 1, Black}, {50717, 4, 1, White},
		{50721, 10, 9, offsetof(DNGHeader, matrix)}, // ColorMatrix1
		{50728, 5, 3, offsetof(DNGHeader, neutral)}, // AsShotNeutral
		{50778, 3, 1, 17} // Standard Light A
	},
	.make = "Canon", .model = "Canon DIGITAL IXUS 100 IS",
	.matrix = {
		{661840,1000000}, {-185671,1000000}, {-97110,1000000},
		{-83661,1000000}, {578860,1000000}, {32308,1000000},
		{-8681,1000000}, {70356,1000000}, {207341,1000000}
	},
	.neutral = {{1000,1700}, {1,1}, {1000,1700}}
};

// CHDK dumps have no white balance. Estimate it from a sparse grid of
// unclipped Bayer cells. Limit the influence of strongly colored subjects.
static void EstimateWhiteBalance(DNGHeader *header, const uint8_t *pixels) {
	double red = 0, green = 0, blue = 0;
	for (int y = 0; y < Height; y += 24) {
		for (int x = 0; x < Width; x += 24) {
			const uint8_t *p = pixels + y * Stride + x * 3 / 2;
			const uint8_t *q = p + Stride;
			int r = p[0] << 4 | p[1] >> 4, g1 = (p[1] & 15) << 8 | p[2];
			int g2 = q[0] << 4 | q[1] >> 4, b = (q[1] & 15) << 8 | q[2];
			if (MIN(MIN(r,b), MIN(g1,g2)) < Black + 32 || MAX(MAX(r,b), MAX(g1,g2)) > White - 64) continue;
			red += r - Black;
			green += (g1 + g2 - 2 * Black) * 0.5;
			blue += b - Black;
		}
	}
	if (green > 0) {
		header->neutral[0][1] = MIN(2200, MAX(1100, 1000 * green / red));
		header->neutral[2][1] = MIN(2900, MAX(1200, 1000 * green / blue));
	}
}

@implementation DYCHDKRaw {
	NSString *_path;
	CGImageSourceRef _jpegSource;
}

+ (instancetype)rawAtPath:(NSString *)path {
	return [self rawAtPath:path lookForCompanion:YES];
}

+ (instancetype)rawAtPath:(NSString *)path lookForCompanion:(BOOL)lookForCompanion {
	if (![path.pathExtension.lowercaseString isEqualToString:@"crw"]) return nil;
	FILE *file = fopen(path.fileSystemRepresentation, "rb");
	if (!file) return nil;
	struct stat info;
	uint8_t border[BorderSamples * 6];
	BOOL recognized = !fstat(fileno(file), &info) && info.st_size == SensorStride * SensorHeight &&
		fread(border, sizeof(border), 1, file) == 1 && HasBlackBorder(border);
	fclose(file);
	if (!recognized) return nil;

	DYCHDKRaw *raw = [[self alloc] init];
	raw->_path = [path copy];
	if (lookForCompanion) [raw findJPEGForModificationTime:info.st_mtime];
	if (!raw->_properties) {
		raw->_properties = @{(id)kCGImagePropertyPixelWidth: @(Width), (id)kCGImagePropertyPixelHeight: @(Height),
			(id)kCGImagePropertyOrientation: @1};
	}
	return raw;
}

- (void)dealloc {
	if (_jpegSource) CFRelease(_jpegSource);
}

- (NSSize)pixelSize { return NSMakeSize(Width, Height); }

// The camera writes CRW_1234.CRW and IMG_1234.JPG a few seconds apart.
// Don't borrow a preview or EXIF from a reused file number.
- (void)findJPEGForModificationTime:(time_t)rawTime {
	NSString *stem = _path.lastPathComponent.stringByDeletingPathExtension;
	if ([stem.uppercaseString hasPrefix:@"CRW_"])
		stem = [@"IMG_" stringByAppendingString:[stem substringFromIndex:4]];
	NSString *base = [_path.stringByDeletingLastPathComponent stringByAppendingPathComponent:stem];
	for (NSString *ext in @[@"JPG", @"jpg"]) {
		NSString *path = [base stringByAppendingPathExtension:ext];
		struct stat info;
		if (stat(path.fileSystemRepresentation, &info) || fabs(difftime(info.st_mtime, rawTime)) > 10) continue;
		CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
		if (!source) continue;
		NSDictionary *props = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
		if (![(__bridge NSString *)CGImageSourceGetType(source) isEqual:@"public.jpeg"] ||
			[props[(id)kCGImagePropertyPixelWidth] intValue] != Width ||
			[props[(id)kCGImagePropertyPixelHeight] intValue] != Height ||
			![props[(id)kCGImagePropertyTIFFDictionary][(id)kCGImagePropertyTIFFMake] isEqual:@"Canon"]) {
			CFRelease(source);
			continue;
		}
		_jpegSource = source;
		_jpegPath = path;
		_properties = props;
		return;
	}
}

- (CGImageSourceRef)createImageSource {
	NSData *raw = [NSData dataWithContentsOfFile:_path options:NSDataReadingMappedIfSafe error:NULL];
	if (raw.length != SensorStride * SensorHeight || !HasBlackBorder(raw.bytes)) return NULL;
	NSMutableData *data = [NSMutableData dataWithLength:sizeof(Header) + Height * Stride];
	DNGHeader *header = data.mutableBytes;
	*header = Header;
	unsigned orientation = [_properties[(id)kCGImagePropertyOrientation] unsignedIntValue];
	if (orientation >= 2 && orientation <= 8) {
		for (int i = 0; i < header->count; i++)
			if (header->entries[i].tag == 274) header->entries[i].value = orientation;
	}

	// CHDK stores each pair of bytes in reverse order relative to DNG.
	uint8_t *pixels = (uint8_t *)(header + 1);
	for (int y = 0; y < Height; y++) {
		const uint8_t *src = (const uint8_t *)raw.bytes + (y + Top) * SensorStride + Left * 3 / 2;
		uint8_t *dst = pixels + y * Stride;
		for (int x = 0; x < Stride; x += 2) {
			dst[x] = src[x+1];
			dst[x+1] = src[x];
		}
	}
	EstimateWhiteBalance(header, pixels);
	return CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
}

- (CGImageRef)createThumbnail:(NSUInteger)maxLength applyOrientation:(BOOL)rotate {
	// The Canon JPEG's embedded 160-pixel EXIF preview fits the filmstrip.
	CFStringRef mode = maxLength <= 200 ? kCGImageSourceCreateThumbnailFromImageIfAbsent : kCGImageSourceCreateThumbnailFromImageAlways;
	NSDictionary *options = @{
		(__bridge NSString *)mode: @YES,
		(id)kCGImageSourceThumbnailMaxPixelSize: @(maxLength),
		(id)kCGImageSourceCreateThumbnailWithTransform: @(rotate)
	};
	// Only use the companion for small previews. Full views always render the RAW.
	if (_jpegSource) {
		CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(_jpegSource, 0, (__bridge CFDictionaryRef)options);
		if (thumb) return thumb;
	}
	CGImageSourceRef source = [self createImageSource];
	if (!source) return NULL;
	CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
	CFRelease(source);
	return thumb;
}
@end
