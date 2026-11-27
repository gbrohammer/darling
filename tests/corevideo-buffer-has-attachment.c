// Copyright (C) 2026 Darling Developers
//
// CVBufferHasAttachment reports whether a buffer has an attachment for a key,
// whichever the attachment mode, and false for a NULL buffer or key:
// https://developer.apple.com/documentation/corevideo/cvbufferhasattachment(_:_:)
// (Chromium's media/base/mac/video_frame_mac.mm uses it to ask whether a frame
// carries its colour space.)

#include <CoreVideo/CoreVideo.h>
#include <stdio.h>

static int failures;
#define CHECK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); failures++; } } while (0)

int main(void)
{
	CVPixelBufferRef buffer = NULL;
	CHECK(CVPixelBufferCreate(NULL, 4, 4, kCVPixelFormatType_32BGRA, NULL, &buffer) == kCVReturnSuccess);
	if (buffer == NULL) {
		printf("FAILED\n");
		return 1;
	}

	CHECK(!CVBufferHasAttachment(buffer, kCVImageBufferColorPrimariesKey));

	CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2,
		kCVAttachmentMode_ShouldPropagate);
	CHECK(CVBufferHasAttachment(buffer, kCVImageBufferColorPrimariesKey));

	CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2,
		kCVAttachmentMode_ShouldNotPropagate);
	CHECK(CVBufferHasAttachment(buffer, kCVImageBufferTransferFunctionKey));

	CVBufferRemoveAttachment(buffer, kCVImageBufferColorPrimariesKey);
	CHECK(!CVBufferHasAttachment(buffer, kCVImageBufferColorPrimariesKey));
	CHECK(CVBufferHasAttachment(buffer, kCVImageBufferTransferFunctionKey));

	CVBufferRemoveAllAttachments(buffer);
	CHECK(!CVBufferHasAttachment(buffer, kCVImageBufferTransferFunctionKey));

	CHECK(!CVBufferHasAttachment(NULL, kCVImageBufferColorPrimariesKey));
	CHECK(!CVBufferHasAttachment(buffer, NULL));

	CVPixelBufferRelease(buffer);
	printf(failures ? "FAILED\n" : "PASSED\n");
	return failures != 0;
}
