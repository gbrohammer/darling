/*
 This file is part of Darling.

 Copyright (C) 2026 Darling Developers

 Darling is free software: you can redistribute it and/or modify
 it under the terms of the GNU General Public License as published by
 the Free Software Foundation, either version 3 of the License, or
 (at your option) any later version.

 Darling is distributed in the hope that it will be useful,
 but WITHOUT ANY WARRANTY; without even the implied warranty of
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 GNU General Public License for more details.

 You should have received a copy of the GNU General Public License
 along with Darling.  If not, see <http://www.gnu.org/licenses/>.
*/

// Video format descriptions from H.264 and HEVC parameter sets, and CMBlockBufferCreateContiguous. Every expected
// value was observed on macOS 27.2.1: the parameter sets are those of Apple's own encoder (1280x720, 640x362) and
// of x264 / x265 with BT.709 colour tags in the VUI; the avcC / hvcC bytes are the ones macOS built from them.
// Video calls build their decoders' descriptions this way. Prints PASS/FAIL lines; the exit code is the number
// of failures.

#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures;
#define CHECK(cond, ...) do { if (cond) printf("PASS: "); else { printf("FAIL: "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

typedef struct {
	const char *name;
	int hevc;
	const char *sets[3];
	int width, height;
	const char *atom; // the avcC / hvcC macOS made
	int matrix709, aspect, fullRangeKey;
} Case;

static const Case cases[] = {
	{ "Apple H.264 1280x720", 0, { "2764001fac565014016e40", "28ee3cb0" }, 1280, 720,
	  "0164001fffe1000b2764001fac565014016e4001000428ee3cb0fdf8f800", 0, 0, 0 },
	{ "Apple H.264 640x362 (cropped)", 0, { "2764001eac5650280bfe44", "28ee3cb0" }, 640, 362,
	  "0164001effe1000b2764001eac5650280bfe4401000428ee3cb0fdf8f800", 0, 0, 0 },
	{ "x264 640x362 BT.709", 0, { "6764001eacd940a02ff93016a0404028000003000800000301e078b16cb0", "68ebe3cb22c0" }, 640, 362,
	  "0164001effe1001e6764001eacd940a02ff93016a0404028000003000800000301e078b16cb001000668ebe3cb22c0fdf8f800", 1, 1, 1 },
	{ "Apple HEVC 1280x720", 1, { "40010c01ffff016000000300b0000003000003005d15c090",
	  "420101016000000300b0000003000003005da00280802d162057b9165440", "4401c02cbc14c9" }, 1280, 720,
	  "010160000000b000000000005df000fcfdf8f800000f03a00001001840010c01ffff016000000300b0000003000003005d15c090a10001001e"
	  "420101016000000300b0000003000003005da00280802d162057b9165440a2000100074401c02cbc14c9", 0, 0, 1 },
	{ "x265 640x362 BT.709", 1, { "40010c01ffff01600000030090000003000003003f959809",
	  "42010101600000030090000003000003003fa005020171f265959a4932bc05a810100820000003002000000303c1", "4401c172b46240" },
	  640, 362,
	  "0101600000009000000000003ff000fcfdf8f800000f03a00001001840010c01ffff01600000030090000003000003003f959809a10001002e"
	  "42010101600000030090000003000003003fa005020171f265959a4932bc05a810100820000003002000000303c1a2000100074401c172b46240",
	  1, 1, 1 },
};

static size_t unhex(const char *hex, uint8_t *out)
{
	size_t n = strlen(hex) / 2;
	for (size_t i = 0; i < n; i++)
		sscanf(hex + 2 * i, "%2hhx", &out[i]);
	return n;
}

static OSStatus create(const Case *c, size_t count, int nalLength, CMFormatDescriptionRef *out)
{
	static uint8_t storage[3][256];
	const uint8_t *pointers[3];
	size_t sizes[3];
	for (size_t i = 0; i < count; i++) {
		sizes[i] = unhex(c->sets[i], storage[i]);
		pointers[i] = storage[i];
	}
	*out = NULL;
	return c->hevc ? CMVideoFormatDescriptionCreateFromHEVCParameterSets(NULL, count, pointers, sizes, nalLength, NULL, out)
	               : CMVideoFormatDescriptionCreateFromH264ParameterSets(NULL, count, pointers, sizes, nalLength, out);
}

int main(void)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	for (size_t k = 0; k < sizeof(cases) / sizeof(cases[0]); k++) {
		const Case *c = &cases[k];
		size_t count = c->hevc ? 3 : 2;
		CMFormatDescriptionRef desc = NULL;
		OSStatus status = create(c, count, 4, &desc);
		CHECK(status == noErr && desc != NULL, "%s: a description is made (%d)", c->name, (int) status);
		if (desc == NULL)
			continue;
		CMVideoDimensions dims = CMVideoFormatDescriptionGetDimensions(desc);
		CHECK(CMFormatDescriptionGetMediaSubType(desc) == (c->hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264)
		      && dims.width == c->width && dims.height == c->height,
		      "%s: %s %dx%d", c->name, c->hevc ? "hvc1" : "avc1", dims.width, dims.height);

		CFDictionaryRef atoms = CMFormatDescriptionGetExtension(desc, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
		CFDataRef atom = atoms ? CFDictionaryGetValue(atoms, c->hevc ? CFSTR("hvcC") : CFSTR("avcC")) : NULL;
		uint8_t expected[512];
		size_t expectedSize = unhex(c->atom, expected);
		CHECK(atom != NULL && (size_t) CFDataGetLength(atom) == expectedSize && memcmp(CFDataGetBytePtr(atom), expected, expectedSize) == 0,
		      "%s: the %s atom is the one macOS builds (%ld bytes)", c->name, c->hevc ? "hvcC" : "avcC", atom ? (long) CFDataGetLength(atom) : -1L);

		CFNumberRef fieldCount = CMFormatDescriptionGetExtension(desc, kCMFormatDescriptionExtension_FieldCount);
		int32_t fields = 0;
		if (fieldCount)
			CFNumberGetValue(fieldCount, kCFNumberSInt32Type, &fields);
		CFTypeRef top = CMFormatDescriptionGetExtension(desc, kCMFormatDescriptionExtension_ChromaLocationTopField);
		CHECK(fields == 1 && top && CFEqual(top, kCVImageBufferChromaLocation_Left), "%s: one field, chroma at the left", c->name);
		CFTypeRef matrix = CMFormatDescriptionGetExtension(desc, kCMFormatDescriptionExtension_YCbCrMatrix);
		CHECK(c->matrix709 ? (matrix && CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)) : matrix == NULL,
		      "%s: %s YCbCr matrix", c->name, c->matrix709 ? "the VUI's 709" : "no");
		CHECK(CMFormatDescriptionGetExtension(desc, kCMFormatDescriptionExtension_ColorPrimaries) == NULL
		      && CMFormatDescriptionGetExtension(desc, kCMFormatDescriptionExtension_TransferFunction) == NULL,
		      "%s: no primaries or transfer function (macOS takes none from the VUI)", c->name);
		CHECK((CMFormatDescriptionGetExtension(desc, kCMFormatDescriptionExtension_PixelAspectRatio) != NULL) == c->aspect,
		      "%s: %s pixel aspect ratio", c->name, c->aspect ? "a" : "no");
		CFTypeRef full = CMFormatDescriptionGetExtension(desc, kCMFormatDescriptionExtension_FullRangeVideo);
		CHECK(c->fullRangeKey ? (full && CFEqual(full, kCFBooleanFalse)) : full == NULL,
		      "%s: %s", c->name, c->fullRangeKey ? "FullRangeVideo false" : "no FullRangeVideo");
		if (c->hevc) {
			CFNumberRef bpc = CMFormatDescriptionGetExtension(desc, kCMFormatDescriptionExtension_BitsPerComponent);
			int bits = 0;
			if (bpc)
				CFNumberGetValue(bpc, kCFNumberIntType, &bits);
			CHECK(bits == 8, "%s: BitsPerComponent 8", c->name);
		}

		// The sets come back.
		size_t got = 0;
		int nal = 0;
		const uint8_t *pointer = NULL;
		size_t size = 0;
		OSStatus getStatus = c->hevc ? CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(desc, count - 1, &pointer, &size, &got, &nal)
		                             : CMVideoFormatDescriptionGetH264ParameterSetAtIndex(desc, count - 1, &pointer, &size, &got, &nal);
		uint8_t last[256];
		size_t lastSize = unhex(c->sets[count - 1], last);
		CHECK(getStatus == noErr && got == count && nal == 4 && size == lastSize && memcmp(pointer, last, size) == 0,
		      "%s: the parameter sets and NAL unit length read back", c->name);
		CFRelease(desc);

		status = create(c, count, 2, &desc);
		nal = 0;
		if (desc)
			c->hevc ? CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(desc, 0, NULL, NULL, NULL, &nal)
			        : CMVideoFormatDescriptionGetH264ParameterSetAtIndex(desc, 0, NULL, NULL, NULL, &nal);
		CHECK(status == noErr && nal == 2, "%s: a NAL unit length of 2 is kept", c->name);
		if (desc)
			CFRelease(desc);
		CHECK(create(c, count, 3, &desc) == kCMFormatDescriptionBridgeError_InvalidParameter && desc == NULL,
		      "%s: a NAL unit length of 3 is refused (-12712)", c->name);
		OSStatus partial = create(c, 1, 4, &desc);
		CHECK(partial == (c->hevc ? kCMFormatDescriptionError_InvalidParameter : kCMFormatDescriptionBridgeError_InvalidParameter),
		      "%s: the first set alone is refused (%d)", c->name, (int) partial);
	}

	// CMBlockBufferCreateContiguous: the range of a buffer, as one block.
	CMBlockBufferRef source = NULL;
	CMBlockBufferCreateWithMemoryBlock(NULL, NULL, 100, NULL, NULL, 0, 100, kCMBlockBufferAssureMemoryNowFlag, &source);
	char *bytes = NULL;
	CMBlockBufferGetDataPointer(source, 0, NULL, NULL, &bytes);
	for (int i = 0; i < 100; i++)
		bytes[i] = (char) i;
	CMBlockBufferRef range = NULL;
	OSStatus status = CMBlockBufferCreateContiguous(NULL, source, NULL, NULL, 10, 20, 0, &range);
	char *rangeBytes = NULL;
	if (range)
		CMBlockBufferGetDataPointer(range, 0, NULL, NULL, &rangeBytes);
	CHECK(status == noErr && range && CMBlockBufferGetDataLength(range) == 20 && rangeBytes && rangeBytes[0] == 10
	      && rangeBytes[19] == 29 && CMBlockBufferIsRangeContiguous(range, 0, 0),
	      "CMBlockBufferCreateContiguous gives the range as one block");
	CMBlockBufferRef rest = NULL;
	status = CMBlockBufferCreateContiguous(NULL, source, NULL, NULL, 90, 0, 0, &rest);
	CHECK(status == noErr && rest && CMBlockBufferGetDataLength(rest) == 10, "a length of 0 means the rest of the buffer");
	CMBlockBufferRef bad = NULL;
	CHECK(CMBlockBufferCreateContiguous(NULL, source, NULL, NULL, 90, 20, 0, &bad) != noErr && bad == NULL,
	      "a range past the end is refused");

	printf(failures ? "FAILED %d\n" : "ALL PASSED\n", failures);
	return failures;
}
