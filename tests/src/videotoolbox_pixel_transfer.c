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

// VTPixelTransferSession converts and scales between pixel buffers, as on macOS 27.2.1 (arm64), where
// every expectation here was observed: Y'CbCr without a matrix attachment is read as BT.601 (also at
// HD sizes), BGRA destinations of an opaque source get AlphaChannelIsOpaque, the destination matrix
// property converts and is attached to Y'CbCr destinations (the primaries property is not attached), unknown properties give
// kVTPropertyNotSupportedErr, and Letterbox keeps the aspect ratio with black bars. Video conferencing
// apps (Microsoft Teams) scale camera frames with it. Prints PASS/FAIL lines; the exit code is the
// number of failures.

#include <VideoToolbox/VideoToolbox.h>
#include <CoreVideo/CoreVideo.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures;
#define CHECK(cond, ...) do { if (cond) printf("PASS: "); else { printf("FAIL: "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static CVPixelBufferRef make_buffer(int width, int height, OSType format)
{
	CFDictionaryRef empty = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	const void *keys[] = { kCVPixelBufferIOSurfacePropertiesKey };
	const void *values[] = { empty };
	CFDictionaryRef attributes = CFDictionaryCreate(NULL, keys, values, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CVPixelBufferRef buffer = NULL;
	CVPixelBufferCreate(NULL, width, height, format, attributes, &buffer);
	CFRelease(attributes);
	CFRelease(empty);
	return buffer;
}

static void fill_nv12(CVPixelBufferRef buffer, int y, int cb, int cr)
{
	CVPixelBufferLockBaseAddress(buffer, 0);
	uint8_t *luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0);
	size_t lumaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0);
	for (size_t r = 0; r < CVPixelBufferGetHeightOfPlane(buffer, 0); r++)
		memset(luma + r * lumaStride, y, CVPixelBufferGetWidthOfPlane(buffer, 0));
	uint8_t *chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1);
	size_t chromaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1);
	for (size_t r = 0; r < CVPixelBufferGetHeightOfPlane(buffer, 1); r++)
		for (size_t x = 0; x < CVPixelBufferGetWidthOfPlane(buffer, 1); x++) {
			chroma[r * chromaStride + 2 * x] = cb;
			chroma[r * chromaStride + 2 * x + 1] = cr;
		}
	CVPixelBufferUnlockBaseAddress(buffer, 0);
}

static void fill_bgra(CVPixelBufferRef buffer, uint8_t b, uint8_t g, uint8_t r)
{
	CVPixelBufferLockBaseAddress(buffer, 0);
	uint8_t *base = CVPixelBufferGetBaseAddress(buffer);
	size_t stride = CVPixelBufferGetBytesPerRow(buffer);
	for (size_t row = 0; row < CVPixelBufferGetHeight(buffer); row++)
		for (size_t x = 0; x < CVPixelBufferGetWidth(buffer); x++) {
			uint8_t *p = base + row * stride + x * 4;
			p[0] = b; p[1] = g; p[2] = r; p[3] = 255;
		}
	CVPixelBufferUnlockBaseAddress(buffer, 0);
}

// The BGRA pixel at (x, y).
static void bgra_at(CVPixelBufferRef buffer, int x, int y, int out[4])
{
	CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
	uint8_t *p = (uint8_t *) CVPixelBufferGetBaseAddress(buffer) + y * CVPixelBufferGetBytesPerRow(buffer) + x * 4;
	for (int i = 0; i < 4; i++)
		out[i] = p[i];
	CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
}

static int near(int a, int b, int tolerance)
{
	return abs(a - b) <= tolerance;
}

static int is_red(const int p[4])
{
	return near(p[0], 0, 6) && near(p[1], 0, 6) && near(p[2], 255, 6) && p[3] == 255;
}

int main(void)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	VTPixelTransferSessionRef session = NULL;
	OSStatus status = VTPixelTransferSessionCreate(NULL, &session);
	CHECK(status == noErr && session != NULL, "VTPixelTransferSessionCreate succeeds (%d)", (int) status);
	if (session == NULL)
		return failures;
	CHECK(CFGetTypeID(session) == VTPixelTransferSessionGetTypeID(), "the session has the session type");

	// BT.601 red (video range) read without a matrix attachment, scaled down to BGRA.
	CVPixelBufferRef source = make_buffer(64, 48, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
	CVPixelBufferRef bgra = make_buffer(32, 24, kCVPixelFormatType_32BGRA);
	fill_nv12(source, 81, 90, 240);
	status = VTPixelTransferSessionTransferImage(session, source, bgra);
	int p[4];
	bgra_at(bgra, 16, 12, p);
	CHECK(status == noErr && is_red(p), "420v -> BGRA (scaled) reads BT.601 without an attachment: %d %d %d %d (%d)", p[0], p[1], p[2], p[3], (int) status);
	CFTypeRef opaque = CVBufferGetAttachment(bgra, kCVImageBufferAlphaChannelIsOpaque, NULL);
	CHECK(opaque != NULL && CFEqual(opaque, kCFBooleanTrue), "the BGRA destination is marked opaque");
	CHECK(CVBufferGetAttachment(bgra, kCVImageBufferYCbCrMatrixKey, NULL) == NULL, "no matrix is attached to the BGRA destination");

	// BT.709 red with its attachment.
	fill_nv12(source, 63, 102, 240);
	CVBufferSetAttachment(source, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
	status = VTPixelTransferSessionTransferImage(session, source, bgra);
	bgra_at(bgra, 0, 0, p);
	CHECK(status == noErr && is_red(p), "a 709 matrix attachment is honoured: %d %d %d %d", p[0], p[1], p[2], p[3]);
	CVBufferRemoveAllAttachments(source);

	// HD frames without an attachment are BT.601 too: 709 red then comes out as a darker red (macOS: 2 0 233).
	CVPixelBufferRef hd = make_buffer(1280, 720, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
	CVPixelBufferRef hdOut = make_buffer(640, 360, kCVPixelFormatType_32BGRA);
	fill_nv12(hd, 63, 102, 240);
	status = VTPixelTransferSessionTransferImage(session, hd, hdOut);
	bgra_at(hdOut, 320, 180, p);
	CHECK(status == noErr && near(p[2], 233, 6) && p[1] < 8 && p[0] < 8, "HD without an attachment is read as BT.601: %d %d %d", p[0], p[1], p[2]);

	// BGRA -> 420v and back: the color survives.
	CVPixelBufferRef rgbSource = make_buffer(64, 48, kCVPixelFormatType_32BGRA);
	CVPixelBufferRef yuv = make_buffer(64, 48, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
	CVPixelBufferRef back = make_buffer(64, 48, kCVPixelFormatType_32BGRA);
	fill_bgra(rgbSource, 40, 160, 200);
	status = VTPixelTransferSessionTransferImage(session, rgbSource, yuv);
	OSStatus status2 = VTPixelTransferSessionTransferImage(session, yuv, back);
	bgra_at(back, 10, 10, p);
	CHECK(status == noErr && status2 == noErr && near(p[0], 40, 6) && near(p[1], 160, 6) && near(p[2], 200, 6),
	      "BGRA -> 420v -> BGRA keeps the color: %d %d %d", p[0], p[1], p[2]);

	// Other destination formats.
	const OSType formats[] = { kCVPixelFormatType_422YpCbCr8, kCVPixelFormatType_420YpCbCr8Planar,
	                           kCVPixelFormatType_32ARGB, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange };
	for (size_t i = 0; i < sizeof(formats) / sizeof(formats[0]); i++) {
		CVPixelBufferRef out = make_buffer(64, 48, formats[i]);
		status = VTPixelTransferSessionTransferImage(session, source, out);
		CHECK(status == noErr, "420v -> '%c%c%c%c' succeeds (%d)", (formats[i] >> 24) & 0xff, (formats[i] >> 16) & 0xff,
		      (formats[i] >> 8) & 0xff, formats[i] & 0xff, (int) status);
		CVPixelBufferRelease(out);
	}

	// Properties.
	CHECK(VTSessionSetProperty(session, CFSTR("Bogus"), kCFBooleanTrue) == kVTPropertyNotSupportedErr,
	      "an unknown property gives kVTPropertyNotSupportedErr");
	CHECK(VTSessionSetProperty(session, kVTPixelTransferPropertyKey_RealTime, kCFBooleanTrue) == noErr, "RealTime can be set");
	CHECK(VTSessionSetProperty(session, kVTPixelTransferPropertyKey_DestinationColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2) == noErr,
	      "DestinationColorPrimaries can be set");
	CHECK(VTSessionSetProperty(session, kVTPixelTransferPropertyKey_DestinationYCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2) == noErr,
	      "DestinationYCbCrMatrix can be set");
	CFTypeRef value = NULL;
	status = VTSessionCopyProperty(session, kVTPixelTransferPropertyKey_DestinationYCbCrMatrix, NULL, &value);
	CHECK(status == noErr && value != NULL && CFEqual(value, kCVImageBufferYCbCrMatrix_ITU_R_709_2), "DestinationYCbCrMatrix reads back");
	if (value)
		CFRelease(value);

	// The destination matrix converts: BGRA red into 420v with 709 gives 709's red code values.
	CVPixelBufferRef red = make_buffer(64, 48, kCVPixelFormatType_32BGRA);
	fill_bgra(red, 0, 0, 255);
	status = VTPixelTransferSessionTransferImage(session, red, yuv);
	CVPixelBufferLockBaseAddress(yuv, kCVPixelBufferLock_ReadOnly);
	int y = ((uint8_t *) CVPixelBufferGetBaseAddressOfPlane(yuv, 0))[0];
	int cb = ((uint8_t *) CVPixelBufferGetBaseAddressOfPlane(yuv, 1))[0];
	int cr = ((uint8_t *) CVPixelBufferGetBaseAddressOfPlane(yuv, 1))[1];
	CVPixelBufferUnlockBaseAddress(yuv, kCVPixelBufferLock_ReadOnly);
	CHECK(status == noErr && near(y, 63, 3) && near(cb, 102, 3) && near(cr, 240, 3), "BGRA red -> 420v with the 709 matrix: Y %d Cb %d Cr %d", y, cb, cr);
	CFTypeRef matrix = CVBufferGetAttachment(yuv, kCVImageBufferYCbCrMatrixKey, NULL);
	CHECK(matrix != NULL && CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2), "the destination matrix is attached to the 420v destination");
	CFTypeRef primaries = CVBufferGetAttachment(yuv, kCVImageBufferColorPrimariesKey, NULL);
	CHECK(primaries == NULL, "the destination primaries are not attached (as macOS)");

	// Letterbox: a 4:3 picture into a 16:9 destination gets black bars left and right.
	CHECK(VTSessionSetProperty(session, kVTPixelTransferPropertyKey_ScalingMode, kVTScalingMode_Letterbox) == noErr, "ScalingMode can be set");
	value = NULL;
	VTSessionCopyProperty(session, kVTPixelTransferPropertyKey_ScalingMode, NULL, &value);
	CHECK(value != NULL && CFEqual(value, kVTScalingMode_Letterbox), "ScalingMode reads back");
	if (value)
		CFRelease(value);
	CVPixelBufferRef wide = make_buffer(128, 72, kCVPixelFormatType_32BGRA);
	fill_bgra(wide, 255, 255, 255);
	status = VTPixelTransferSessionTransferImage(session, red, wide);
	int edge[4], middle[4];
	bgra_at(wide, 2, 36, edge);
	bgra_at(wide, 64, 36, middle);
	CHECK(status == noErr && edge[0] < 8 && edge[1] < 8 && edge[2] < 8 && edge[3] == 255 && is_red(middle),
	      "Letterbox: bar %d %d %d %d, picture %d %d %d", edge[0], edge[1], edge[2], edge[3], middle[0], middle[1], middle[2]);

	VTPixelTransferSessionInvalidate(session);
	CHECK(VTPixelTransferSessionTransferImage(session, source, bgra) != noErr, "an invalidated session transfers nothing");

	CFRelease(session);
	printf(failures ? "FAILED %d\n" : "ALL PASSED\n", failures);
	return failures;
}
