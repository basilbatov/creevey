// Synthetic little-endian 16-bit RGGB DNG. ImageIO can read DNG but
// cannot write it, so assemble a minimal TIFF directory and EXIF subdirectory.
#include <stdint.h>
#include <stdio.h>
#include <string.h>

enum { Width = 640, Height = 480, ExifStart = 512, Pixels = 4096 };
enum { Byte = 1, ASCII, Short, Long, Rational, Undefined = 7, SignedRational = 10 };

static uint8_t file[Pixels + Width * Height * 2] = {'I', 'I', 42, 0, 8};
static size_t directory, offset, dataOffset = 1024;

static void beginDirectory(size_t start) {
	directory = start;
	offset = start + 2;
}

// Each directory has fewer than 256 entries. Zero initialization supplies
// the high count byte, next-directory offset, and black sensor samples.
static void entry(uint16_t tag, uint16_t type, uint32_t count, uint32_t value) {
	memcpy(file + offset, &tag, 2);
	memcpy(file + offset + 2, &type, 2);
	memcpy(file + offset + 4, &count, 4);
	memcpy(file + offset + 8, &value, 4);
	offset += 12;
	file[directory]++;
}

static void data(uint16_t tag, uint16_t type, uint32_t count, const void *value, size_t length) {
	entry(tag, type, count, (uint32_t)dataOffset);
	memcpy(file + dataOffset, value, length);
	dataOffset += (length + 3) & ~(size_t)3;
}

static void string(uint16_t tag, const char *s) {
	data(tag, ASCII, (uint32_t)strlen(s) + 1, s, strlen(s) + 1);
}

static void fraction(uint16_t tag, int32_t n, int32_t d) {
	data(tag, n < 0 ? SignedRational : Rational, 1, (int32_t[]){n, d}, 8);
}

int main(void) {
	beginDirectory(8);
	entry(254, Long, 1, 0);
	entry(256, Long, 1, Width);
	entry(257, Long, 1, Height);
	entry(258, Short, 1, 16);
	entry(259, Short, 1, 1);
	entry(262, Short, 1, 32803); // color filter array
	string(271, "Example");
	string(272, "Test RAW");
	entry(273, Long, 1, Pixels);
	entry(274, Short, 1, 1);
	entry(277, Short, 1, 1);
	entry(278, Long, 1, Height);
	entry(279, Long, 1, Width * Height * 2);
	entry(284, Short, 1, 1);
	entry(33421, Short, 2, 0x00020002); // 2 by 2
	entry(33422, Byte, 4, 0x02010100); // RGGB
	entry(34665, Long, 1, ExifStart);
	entry(50706, Byte, 4, 0x0401); // DNG 1.4
	entry(50707, Byte, 4, 0x0101);
	string(50708, "Example Test RAW");
	entry(50717, Long, 1, 65535);
	data(50721, SignedRational, 9, (int32_t[]){1,1, 0,1, 0,1, 0,1, 1,1, 0,1, 0,1, 0,1, 1,1}, 72);
	data(50728, Rational, 3, (int32_t[]){1,2, 1,1, 1,2}, 24);
	entry(50778, Short, 1, 21);

	beginDirectory(ExifStart);
	fraction(33434, 1, 250);
	fraction(33437, 28, 10);
	entry(34855, Short, 1, 400);
	entry(36864, Undefined, 4, 0x31333230);
	string(36867, "2025:06:01 11:12:13");
	fraction(37380, -7, 10);
	entry(37383, Short, 1, 5);
	fraction(37386, 35, 1);
	entry(40962, Long, 1, Width);
	entry(40963, Long, 1, Height);
	entry(41987, Short, 1, 0);
	entry(41989, Short, 1, 52);
	string(42036, "Prime 35");

	return fwrite(file, sizeof(file), 1, stdout) != 1;
}
