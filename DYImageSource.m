#import "DYImageSource.h"
#include <fcntl.h>
#include <libkern/OSByteOrder.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
	int fd;
	off_t start, length;
} X3FPreview;

// X3F ends with a little-endian pointer to the SECd section directory.
// Sigma Merrill files contain both a tiny thumbnail and a camera-rendered
// full-size JPEG. Use the largest JPEG, independent of directory order.
static BOOL FindPreview(X3FPreview *preview) {
	int fd = preview->fd;
	struct stat st;
	uint8_t header[12];
	if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size < 20 ||
		pread(fd, header, 4, 0) != 4 || memcmp(header, "FOVb", 4) ||
		pread(fd, header, 4, st.st_size - 4) != 4) return NO;

	off_t directory = OSReadLittleInt32(header, 0);
	if (directory < 4 || directory > st.st_size - 16 ||
		pread(fd, header, sizeof(header), directory) != sizeof(header) || memcmp(header, "SECd", 4)) return NO;
	uint32_t count = OSReadLittleInt32(header, 8);
	if (count > 1024 || count > (st.st_size - directory - 16) / 12) return NO;

	uint64_t bestArea = 0;
	for (uint32_t i = 0; i < count; i++) {
		uint8_t entry[12], image[31]; // 28-byte SECi header plus the JPEG signature
		if (pread(fd, entry, sizeof(entry), directory + 12 + i * 12) != sizeof(entry)) return NO;
		if (memcmp(entry + 8, "IMA2", 4) && memcmp(entry + 8, "IMAG", 4)) continue;
		off_t offset = OSReadLittleInt32(entry, 0), length = OSReadLittleInt32(entry, 4);
		if (offset < 4 || length < sizeof(image) || offset + length > directory ||
			pread(fd, image, sizeof(image), offset) != sizeof(image)) continue;
		if (memcmp(image, "SECi", 4) || OSReadLittleInt32(image, 8) != 2 ||
			OSReadLittleInt32(image, 12) != 18 || memcmp(image + 28, "\xff\xd8\xff", 3)) continue;
		uint64_t area = (uint64_t)OSReadLittleInt32(image, 16) * OSReadLittleInt32(image, 20);
		if (area > bestArea) {
			bestArea = area;
			preview->start = offset + 28;
			preview->length = length - 28;
		}
	}
	return bestArea > 0;
}

// Restrict ImageIO to this section. Metadata and thumbnail reads need not
// copy a 50 MB sensor file, and concurrent reads don't share a seek position.
static size_t ReadPreview(void *info, void *buffer, off_t position, size_t count) {
	X3FPreview *preview = info;
	if (position < 0 || position >= preview->length) return 0;
	count = MIN(count, (size_t)(preview->length - position));
	ssize_t bytes = pread(preview->fd, buffer, count, preview->start + position);
	return bytes > 0 ? (size_t)bytes : 0;
}

static void ClosePreview(void *info) {
	X3FPreview *preview = info;
	if (preview->fd >= 0) close(preview->fd);
	free(preview);
}

CGImageSourceRef DYCreateImageSourceWithURL(NSURL *url, CFDictionaryRef options) {
	if (![url.pathExtension.lowercaseString isEqualToString:@"x3f"])
		return CGImageSourceCreateWithURL((__bridge CFURLRef)url, options);
	if (!url.isFileURL || !url.fileSystemRepresentation) return NULL;
	X3FPreview *preview = calloc(1, sizeof(*preview));
	if (!preview) return NULL;
	preview->fd = open(url.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
	if (preview->fd < 0 || !FindPreview(preview)) {
		ClosePreview(preview);
		return NULL;
	}
	static const CGDataProviderDirectCallbacks callbacks = {
		.getBytesAtPosition = ReadPreview, .releaseInfo = ClosePreview
	};
	CGDataProviderRef provider = CGDataProviderCreateDirect(preview, preview->length, &callbacks);
	if (!provider) {
		ClosePreview(preview);
		return NULL;
	}
	CGImageSourceRef source = CGImageSourceCreateWithDataProvider(provider, options);
	CGDataProviderRelease(provider);
	return source;
}
