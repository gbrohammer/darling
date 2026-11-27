// Copyright (C) 2026 Darling Developers
//
// CVPixelFormatDescriptionCreateWithPixelFormatType returns a dictionary that
// describes a pixel format, or NULL for a format it does not know:
// https://developer.apple.com/documentation/corevideo/cvpixelformatdescriptioncreatewithpixelformattype(_:_:)
// The description carries the format constant, what its components are, the
// component range of the YCbCr formats whose names state it, and, for planar
// formats, an array with one dictionary per plane. (Chromium's
// media/base/mac/color_space_util_mac.mm reads kCVPixelFormatComponentRange.)
//
// The string values of the keys are not checked: they are to be confirmed on
// macOS.

#include <CoreVideo/CoreVideo.h>
#include <stdio.h>

static int failures;
#define CHECK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); failures++; } } while (0)

static int numberIs(CFTypeRef value, int32_t expected)
{
	int32_t actual = 0;
	return value != NULL && CFGetTypeID(value) == CFNumberGetTypeID() &&
		CFNumberGetValue(value, kCFNumberSInt32Type, &actual) && actual == expected;
}

int main(void)
{
	CFDictionaryRef bgra = CVPixelFormatDescriptionCreateWithPixelFormatType(NULL, kCVPixelFormatType_32BGRA);
	CHECK(bgra != NULL);
	if (bgra) {
		CHECK(numberIs(CFDictionaryGetValue(bgra, kCVPixelFormatConstant), kCVPixelFormatType_32BGRA));
		CHECK(CFDictionaryGetValue(bgra, kCVPixelFormatContainsRGB) == kCFBooleanTrue);
		CHECK(CFDictionaryGetValue(bgra, kCVPixelFormatContainsAlpha) == kCFBooleanTrue);
		CHECK(CFDictionaryGetValue(bgra, kCVPixelFormatContainsYCbCr) == NULL);
		CHECK(CFDictionaryGetValue(bgra, kCVPixelFormatComponentRange) == NULL);
		CHECK(numberIs(CFDictionaryGetValue(bgra, kCVPixelFormatBitsPerBlock), 32));
		CHECK(CFDictionaryGetValue(bgra, kCVPixelFormatPlanes) == NULL);
		CFRelease(bgra);
	}

	CFDictionaryRef video = CVPixelFormatDescriptionCreateWithPixelFormatType(NULL,
		kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
	CHECK(video != NULL);
	if (video) {
		CHECK(CFDictionaryGetValue(video, kCVPixelFormatContainsYCbCr) == kCFBooleanTrue);
		CHECK(CFDictionaryGetValue(video, kCVPixelFormatContainsAlpha) == kCFBooleanFalse);
		CFTypeRef range = CFDictionaryGetValue(video, kCVPixelFormatComponentRange);
		CHECK(range != NULL && CFEqual(range, kCVPixelFormatComponentRange_VideoRange));
		CFArrayRef planes = CFDictionaryGetValue(video, kCVPixelFormatPlanes);
		CHECK(planes != NULL && CFArrayGetCount(planes) == 2);
		if (planes != NULL && CFArrayGetCount(planes) == 2) {
			CFDictionaryRef luma = CFArrayGetValueAtIndex(planes, 0);
			CFDictionaryRef chroma = CFArrayGetValueAtIndex(planes, 1);
			CHECK(numberIs(CFDictionaryGetValue(luma, kCVPixelFormatBitsPerBlock), 8));
			CHECK(CFDictionaryGetValue(luma, kCVPixelFormatHorizontalSubsampling) == NULL);
			CHECK(numberIs(CFDictionaryGetValue(chroma, kCVPixelFormatBitsPerBlock), 16));
			CHECK(numberIs(CFDictionaryGetValue(chroma, kCVPixelFormatHorizontalSubsampling), 2));
			CHECK(numberIs(CFDictionaryGetValue(chroma, kCVPixelFormatVerticalSubsampling), 2));
		}
		CFRelease(video);
	}

	CFDictionaryRef full = CVPixelFormatDescriptionCreateWithPixelFormatType(NULL,
		kCVPixelFormatType_420YpCbCr8BiPlanarFullRange);
	CHECK(full != NULL);
	if (full) {
		CFTypeRef range = CFDictionaryGetValue(full, kCVPixelFormatComponentRange);
		CHECK(range != NULL && CFEqual(range, kCVPixelFormatComponentRange_FullRange));
		CFRelease(full);
	}

	CHECK(CVPixelFormatDescriptionCreateWithPixelFormatType(NULL, 'zzzz') == NULL);

	printf(failures ? "FAILED\n" : "PASSED\n");
	return failures != 0;
}
