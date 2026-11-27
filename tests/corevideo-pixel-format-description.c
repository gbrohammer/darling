// Copyright (C) 2026 Darling Developers
//
// CVPixelFormatDescriptionCreateWithPixelFormatType returns a dictionary that
// describes a pixel format, or NULL for a format it does not describe:
// https://developer.apple.com/documentation/corevideo/cvpixelformatdescriptioncreatewithpixelformattype(_:_:)
// Expected values observed on macOS 27.2.1 (arm64): every description has the
// format constant and all four Contains* keys (true or false); RGB formats are
// full range; planar formats describe each plane in kCVPixelFormatPlanes; a
// packed 4:2:2 format has a block of two pixels; RGBA, ABGR, 24BG and
// 8Indexed have no description. The key strings are the observed ones too.
// (Chromium's media/base/mac/color_space_util_mac.mm reads
// kCVPixelFormatComponentRange.)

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

static CFTypeRef get(CFDictionaryRef d, CFStringRef key)
{
	return d ? CFDictionaryGetValue(d, key) : NULL;
}

static int equal(CFTypeRef a, CFTypeRef b)
{
	return a != NULL && b != NULL && CFEqual(a, b);
}

int main(void)
{
	CHECK(equal(kCVPixelFormatConstant, CFSTR("PixelFormat")));
	CHECK(equal(kCVPixelFormatComponentRange, CFSTR("ComponentRange")));
	CHECK(equal(kCVPixelFormatComponentRange_VideoRange, CFSTR("VideoRange")));
	CHECK(equal(kCVPixelFormatComponentRange_FullRange, CFSTR("FullRange")));
	CHECK(equal(kCVPixelFormatComponentRange_WideRange, CFSTR("WideRange")));
	CHECK(equal(kCVPixelFormatContainsRGB, CFSTR("ContainsRGB")));
	CHECK(equal(kCVPixelFormatContainsYCbCr, CFSTR("ContainsYCbCr")));
	CHECK(equal(kCVPixelFormatContainsAlpha, CFSTR("ContainsAlpha")));
	CHECK(equal(kCVPixelFormatContainsGrayscale, CFSTR("ContainsGrayscale")));
	CHECK(equal(kCVPixelFormatPlanes, CFSTR("Planes")));
	CHECK(equal(kCVPixelFormatBitsPerBlock, CFSTR("BitsPerBlock")));
	CHECK(equal(kCVPixelFormatBitsPerComponent, CFSTR("BitsPerComponent")));
	CHECK(equal(kCVPixelFormatBlockWidth, CFSTR("BlockWidth")));
	CHECK(equal(kCVPixelFormatHorizontalSubsampling, CFSTR("HorizontalSubsampling")));
	CHECK(equal(kCVPixelFormatVerticalSubsampling, CFSTR("VerticalSubsampling")));

	CFDictionaryRef bgra = CVPixelFormatDescriptionCreateWithPixelFormatType(NULL, kCVPixelFormatType_32BGRA);
	CHECK(bgra != NULL);
	CHECK(numberIs(get(bgra, kCVPixelFormatConstant), kCVPixelFormatType_32BGRA));
	CHECK(equal(get(bgra, kCVPixelFormatComponentRange), kCVPixelFormatComponentRange_FullRange));
	CHECK(get(bgra, kCVPixelFormatContainsRGB) == kCFBooleanTrue);
	CHECK(get(bgra, kCVPixelFormatContainsAlpha) == kCFBooleanTrue);
	CHECK(get(bgra, kCVPixelFormatContainsYCbCr) == kCFBooleanFalse);
	CHECK(get(bgra, kCVPixelFormatContainsGrayscale) == kCFBooleanFalse);
	CHECK(numberIs(get(bgra, kCVPixelFormatBitsPerBlock), 32));
	CHECK(numberIs(get(bgra, kCVPixelFormatBitsPerComponent), 8));
	CHECK(get(bgra, kCVPixelFormatPlanes) == NULL);
	if (bgra) CFRelease(bgra);

	CFDictionaryRef rgb = CVPixelFormatDescriptionCreateWithPixelFormatType(NULL, kCVPixelFormatType_24RGB);
	CHECK(rgb != NULL && get(rgb, kCVPixelFormatComponentRange) == NULL);
	CHECK(get(rgb, kCVPixelFormatContainsAlpha) == kCFBooleanFalse);
	if (rgb) CFRelease(rgb);

	CFDictionaryRef packed = CVPixelFormatDescriptionCreateWithPixelFormatType(NULL, kCVPixelFormatType_422YpCbCr8);
	CHECK(packed != NULL);
	CHECK(equal(get(packed, kCVPixelFormatComponentRange), kCVPixelFormatComponentRange_VideoRange));
	CHECK(get(packed, kCVPixelFormatContainsYCbCr) == kCFBooleanTrue);
	CHECK(get(packed, kCVPixelFormatContainsRGB) == kCFBooleanFalse);
	CHECK(numberIs(get(packed, kCVPixelFormatBitsPerBlock), 32));
	CHECK(numberIs(get(packed, kCVPixelFormatBlockWidth), 2));
	CHECK(numberIs(get(packed, kCVPixelFormatHorizontalSubsampling), 2));
	CHECK(numberIs(get(packed, kCVPixelFormatVerticalSubsampling), 1));
	if (packed) CFRelease(packed);

	CFDictionaryRef video = CVPixelFormatDescriptionCreateWithPixelFormatType(NULL,
		kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
	CHECK(video != NULL);
	CHECK(equal(get(video, kCVPixelFormatComponentRange), kCVPixelFormatComponentRange_VideoRange));
	CHECK(get(video, kCVPixelFormatBitsPerBlock) == NULL);
	CFArrayRef planes = get(video, kCVPixelFormatPlanes);
	CHECK(planes != NULL && CFArrayGetCount(planes) == 2);
	if (planes != NULL && CFArrayGetCount(planes) == 2) {
		CFDictionaryRef luma = CFArrayGetValueAtIndex(planes, 0);
		CFDictionaryRef chroma = CFArrayGetValueAtIndex(planes, 1);
		CHECK(numberIs(get(luma, kCVPixelFormatBitsPerBlock), 8));
		CHECK(get(luma, kCVPixelFormatHorizontalSubsampling) == NULL);
		CHECK(numberIs(get(chroma, kCVPixelFormatBitsPerBlock), 16));
		CHECK(numberIs(get(chroma, kCVPixelFormatHorizontalSubsampling), 2));
		CHECK(numberIs(get(chroma, kCVPixelFormatVerticalSubsampling), 2));
	}
	if (video) CFRelease(video);

	CFDictionaryRef full = CVPixelFormatDescriptionCreateWithPixelFormatType(NULL,
		kCVPixelFormatType_420YpCbCr8BiPlanarFullRange);
	CHECK(equal(get(full, kCVPixelFormatComponentRange), kCVPixelFormatComponentRange_FullRange));
	if (full) CFRelease(full);

	CFDictionaryRef tenBit = CVPixelFormatDescriptionCreateWithPixelFormatType(NULL,
		kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange);
	CHECK(numberIs(get(tenBit, kCVPixelFormatBitsPerComponent), 10));
	if (tenBit) CFRelease(tenBit);

	CHECK(CVPixelFormatDescriptionCreateWithPixelFormatType(NULL, kCVPixelFormatType_32RGBA) == NULL);
	CHECK(CVPixelFormatDescriptionCreateWithPixelFormatType(NULL, kCVPixelFormatType_32ABGR) == NULL);
	CHECK(CVPixelFormatDescriptionCreateWithPixelFormatType(NULL, kCVPixelFormatType_24BGR) == NULL);
	CHECK(CVPixelFormatDescriptionCreateWithPixelFormatType(NULL, kCVPixelFormatType_8Indexed) == NULL);
	CHECK(CVPixelFormatDescriptionCreateWithPixelFormatType(NULL, 'zzzz') == NULL);

	printf(failures ? "FAILED\n" : "PASSED\n");
	return failures != 0;
}
