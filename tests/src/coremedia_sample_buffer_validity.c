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

// A sample buffer's validity, sample sizes and output time, as on macOS 27.2.1, where every expectation here
// was observed. Microsoft Teams' capturer drops each camera frame whose sample buffer is not valid, and these
// functions were stubs that returned 0 (so no frame was valid). Prints PASS/FAIL lines; the exit code is the
// number of failures.

#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <stdio.h>

static int failures;
#define CHECK(cond, ...) do { if (cond) printf("PASS: "); else { printf("FAIL: "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static int callbacks;
static int validInCallback = -1;
static uint64_t callbackRefCon;
static void invalidated(CMSampleBufferRef sbuf, uint64_t refCon)
{
	callbacks++;
	callbackRefCon = refCon;
	validInCallback = CMSampleBufferIsValid(sbuf);
}

int main(void)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	CVPixelBufferRef pixels = NULL;
	CVPixelBufferCreate(NULL, 64, 48, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, NULL, &pixels);
	CMVideoFormatDescriptionRef description = NULL;
	CMVideoFormatDescriptionCreateForImageBuffer(NULL, pixels, &description);
	CMSampleTimingInfo timing = { CMTimeMake(1, 30), CMTimeMake(5, 10), kCMTimeInvalid };
	CMSampleBufferRef image = NULL;
	CHECK(CMSampleBufferCreateReadyWithImageBuffer(NULL, pixels, description, &timing, &image) == noErr && image != NULL,
	      "an image sample buffer is created");
	if (image == NULL)
		return failures;

	CHECK(CMSampleBufferIsValid(image), "a new sample buffer is valid");
	CHECK(!CMSampleBufferIsValid(NULL), "NULL is not valid");
	CHECK(CMSampleBufferGetSampleSize(image, 0) == 0, "an image buffer's sample has size 0");
	CHECK(CMSampleBufferGetTotalSampleSize(image) == CVPixelBufferGetDataSize(pixels),
	      "an image buffer's total sample size is its pixel buffer's data size (%zu)", CMSampleBufferGetTotalSampleSize(image));
	OSStatus status = 99;
	CHECK(!CMSampleBufferHasDataFailed(image, &status) && status == 99, "data has not failed, and the status is left alone");

	CMTime output = CMSampleBufferGetOutputPresentationTimeStamp(image);
	CHECK(CMTimeCompare(output, CMTimeMake(5, 10)) == 0, "the output presentation time is the presentation time");
	CHECK(CMSampleBufferSetOutputPresentationTimeStamp(image, CMTimeMake(7, 10)) == noErr, "an output presentation time can be set");
	output = CMSampleBufferGetOutputPresentationTimeStamp(image);
	CHECK(CMTimeCompare(output, CMTimeMake(7, 10)) == 0
	      && CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(image), CMTimeMake(5, 10)) == 0,
	      "then it is the one set, and the presentation time is unchanged");

	CHECK(CMSampleBufferSetInvalidateCallback(image, invalidated, 42) == noErr, "an invalidate callback is set");
	CHECK(CMSampleBufferSetInvalidateCallback(image, invalidated, 43) == kCMSampleBufferError_RequiredParameterMissing,
	      "a second one is refused with -12731");
	CHECK(CMSampleBufferInvalidate(image) == noErr, "CMSampleBufferInvalidate succeeds");
	CHECK(callbacks == 1 && callbackRefCon == 42 && validInCallback == 1,
	      "the callback runs once, with its refcon, while the buffer is still valid");
	CHECK(!CMSampleBufferIsValid(image), "the buffer is invalid afterwards");
	CHECK(CMSampleBufferGetImageBuffer(image) == NULL && CMSampleBufferGetNumSamples(image) == 0
	      && !(CMSampleBufferGetPresentationTimeStamp(image).flags & kCMTimeFlags_Valid),
	      "and holds no image, samples or timing");
	CHECK(CMSampleBufferInvalidate(image) == kCMSampleBufferError_Invalidated && callbacks == 1,
	      "invalidating again gives -12744 and calls nothing");
	CHECK(CMSampleBufferSetInvalidateCallback(image, invalidated, 44) == kCMSampleBufferError_Invalidated,
	      "an invalidated buffer takes no callback");
	CHECK(CMSampleBufferInvalidate(NULL) == kCMSampleBufferError_RequiredParameterMissing, "invalidating NULL gives -12731");

	// Sample sizes of a data buffer.
	CMBlockBufferRef block = NULL;
	CMBlockBufferCreateWithMemoryBlock(NULL, NULL, 100, NULL, NULL, 0, 100, kCMBlockBufferAssureMemoryNowFlag, &block);
	size_t sizes[] = { 10, 20, 70 };
	CMSampleBufferRef data = NULL;
	CMSampleBufferCreate(NULL, block, true, NULL, NULL, NULL, 3, 0, NULL, 3, sizes, &data);
	CHECK(data && CMSampleBufferGetSampleSize(data, 0) == 10 && CMSampleBufferGetSampleSize(data, 2) == 70
	      && CMSampleBufferGetSampleSize(data, 3) == 0 && CMSampleBufferGetTotalSampleSize(data) == 100,
	      "a data buffer's sample sizes and their total; past the end is 0");
	CHECK(data && !(CMSampleBufferGetOutputPresentationTimeStamp(data).flags & kCMTimeFlags_Valid),
	      "a buffer without timing has no output presentation time");
	size_t one[] = { 25 };
	CMSampleBufferRef same = NULL;
	CMSampleBufferCreate(NULL, block, true, NULL, NULL, NULL, 4, 0, NULL, 1, one, &same);
	CHECK(same && CMSampleBufferGetSampleSize(same, 2) == 25 && CMSampleBufferGetTotalSampleSize(same) == 100,
	      "one size entry stands for every sample");
	CMSampleBufferRef unsized = NULL;
	CMSampleBufferCreate(NULL, block, true, NULL, NULL, NULL, 2, 0, NULL, 0, NULL, &unsized);
	CHECK(unsized && CMSampleBufferGetSampleSize(unsized, 0) == 0 && CMSampleBufferGetTotalSampleSize(unsized) == 0,
	      "without sizes, sizes are 0");

	printf(failures ? "FAILED %d\n" : "ALL PASSED\n", failures);
	return failures;
}
