// Copyright (C) 2026 Darling Developers
//
// AVAssetReader / AVAssetReaderTrackOutput reading the video track of tests/avplayer-fixtures/redblue-h264.mp4
// (64x48, 10 fps, 1.2 s of H.264 with B-frames: red for the first 0.6 s, blue for the rest) as macOS does:
// the reader's states, the decoded frames' times, sizes, formats and colours (32BGRA, 420f, 420v, scaled),
// time ranges, the compressed samples without output settings, cancelling, reading again with a new reader
// (as an application looping a video does), and the exceptions and errors of wrong use.
// The expected values were observed on macOS 27.2 (notes/macos-observations/avassetreader.md in mac-teams).
//   guest-cc.sh -a x86_64 -o avassetreader-video tests/avassetreader-video.m -framework Foundation -framework AVFoundation -framework CoreMedia -framework CoreVideo
//   avassetreader-video tests/avplayer-fixtures/redblue-h264.mp4
// Builds on macOS with: cc -o avassetreader-video avassetreader-video.m -framework Foundation -framework AVFoundation -framework CoreMedia -framework CoreVideo
// Exits 0 if everything passed, 77 if the media cannot be opened at all (no host FFmpeg), 1 on failure.
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static int failures;

#define CHECK(cond, ...) do { if (!(cond)) { printf("FAIL: "); printf(__VA_ARGS__); printf("\n"); failures++; } } while (0)

static BOOL near(double a, double b, double tolerance) { return fabs(a - b) <= tolerance; }

// The center pixel: 0xRRGGBB for 32BGRA, 0xYYCbCr for the 4:2:0 bi-planar formats; -1 otherwise.
static long centerPixel(CVPixelBufferRef buffer)
{
	long pixel = -1;
	size_t w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer);
	OSType format = CVPixelBufferGetPixelFormatType(buffer);
	if (CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess)
		return -1;
	if (format == kCVPixelFormatType_32BGRA) {
		const uint8_t *p = (const uint8_t *)CVPixelBufferGetBaseAddress(buffer) + (h / 2) * CVPixelBufferGetBytesPerRow(buffer) + (w / 2) * 4;
		pixel = (p[2] << 16) | (p[1] << 8) | p[0];
	} else if (format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
		const uint8_t *y = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(buffer, 0) + (h / 2) * CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) + w / 2;
		const uint8_t *c = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(buffer, 1) + (h / 4) * CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) + (w / 4) * 2;
		pixel = (y[0] << 16) | (c[0] << 8) | c[1];
	}
	CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
	return pixel;
}

static BOOL isRed(long p) { return p >= 0 && ((p >> 16) & 0xff) > 200 && ((p >> 8) & 0xff) < 50 && (p & 0xff) < 50; }
static BOOL isBlue(long p) { return p >= 0 && ((p >> 16) & 0xff) < 50 && ((p >> 8) & 0xff) < 50 && (p & 0xff) > 200; }
// Y'CbCr of the red picture (BT.601), within a few steps of what macOS gives.
static BOOL isYCC(long p, int y, int cb, int cr)
{
	return p >= 0 && abs((int)((p >> 16) & 0xff) - y) <= 4 && abs((int)((p >> 8) & 0xff) - cb) <= 6 && abs((int)(p & 0xff) - cr) <= 6;
}

static NSString *exceptionName(void (^block)(void))
{
	@try {
		block();
	} @catch (NSException *e) {
		return e.name;
	}
	return nil;
}

typedef struct {
	int count;
	double pts[64];
	long pixel[64];
	size_t width, height;
	OSType format;
	BOOL allSameSize, durationsInvalid, descriptionsMatch, ready;
	AVAssetReaderStatus statusWhileReading, statusAfter;
	BOOL startResult;
} ReadResult;

static ReadResult readTrack(AVAsset *asset, NSDictionary *settings, CMTimeRange *range)
{
	ReadResult result = { 0 };
	result.allSameSize = result.durationsInvalid = result.descriptionsMatch = result.ready = YES;
	AVAssetTrack *track = [[asset tracksWithMediaType:AVMediaTypeVideo] firstObject];
	NSError *error = nil;
	AVAssetReader *reader = [[[AVAssetReader alloc] initWithAsset:asset error:&error] autorelease];
	if (!reader || !track) {
		CHECK(NO, "no reader (%s) or track", error.description.UTF8String);
		return result;
	}
	AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:settings];
	output.alwaysCopiesSampleData = NO;
	if (range)
		reader.timeRange = *range;
	[reader addOutput:output];
	result.startResult = [reader startReading];
	CMSampleBufferRef sample;
	while (result.count < 64 && (sample = [output copyNextSampleBuffer])) {
		if (result.count == 0)
			result.statusWhileReading = reader.status;
		CVImageBufferRef image = CMSampleBufferGetImageBuffer(sample);
		result.pts[result.count] = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample));
		result.durationsInvalid &= !CMTIME_IS_VALID(CMSampleBufferGetDuration(sample));
		result.ready &= CMSampleBufferDataIsReady(sample);
		if (image) {
			CMFormatDescriptionRef description = CMSampleBufferGetFormatDescription(sample);
			result.descriptionsMatch &= description && CMFormatDescriptionGetMediaType(description) == kCMMediaType_Video &&
				CMVideoFormatDescriptionMatchesImageBuffer(description, image);
			result.pixel[result.count] = centerPixel(image);
			if (result.count == 0) {
				result.width = CVPixelBufferGetWidth(image);
				result.height = CVPixelBufferGetHeight(image);
				result.format = CVPixelBufferGetPixelFormatType(image);
			} else {
				result.allSameSize &= CVPixelBufferGetWidth(image) == result.width && CVPixelBufferGetHeight(image) == result.height &&
					CVPixelBufferGetPixelFormatType(image) == result.format;
			}
		} else {
			result.pixel[result.count] = -1;
		}
		CFRelease(sample);
		result.count++;
	}
	result.statusAfter = reader.status;
	CMSampleBufferRef again = [output copyNextSampleBuffer];
	CHECK(again == NULL, "copyNextSampleBuffer after the end gave a sample");
	if (again)
		CFRelease(again);
	return result;
}

static void checkDecodedRun(const char *name, ReadResult r, int count, double firstPts)
{
	CHECK(r.startResult, "%s: startReading failed", name);
	CHECK(r.statusWhileReading == AVAssetReaderStatusReading, "%s: status while reading %ld", name, (long)r.statusWhileReading);
	CHECK(r.statusAfter == AVAssetReaderStatusCompleted, "%s: status after the end %ld", name, (long)r.statusAfter);
	CHECK(r.count == count, "%s: %d frames, expected %d", name, r.count, count);
	for (int i = 0; i < r.count && i < count; i++)
		// Then the frames every 0.1 s.
		CHECK(near(r.pts[i], i == 0 ? firstPts : (floor(firstPts * 10 + 1e-6) + i) / 10.0, 0.001),
			"%s: frame %d at %.4f s", name, i, r.pts[i]);
	CHECK(r.allSameSize, "%s: the frames differ in size or format", name);
	CHECK(r.durationsInvalid, "%s: decoded frames have a duration (macOS gives none)", name);
	CHECK(r.descriptionsMatch, "%s: a format description does not match its image buffer", name);
	CHECK(r.ready, "%s: a sample buffer is not ready", name);
}

int main(int argc, char **argv)
{
	if (argc < 2) {
		fprintf(stderr, "usage: %s redblue-h264.mp4\n", argv[0]);
		return 2;
	}
	@autoreleasepool {
		NSURL *url = [NSURL fileURLWithPath:@(argv[1])];
		AVAsset *asset = [AVAsset assetWithURL:url];
		AVAssetTrack *track = [[asset tracksWithMediaType:AVMediaTypeVideo] firstObject];
		if (!track) {
			printf("SKIP: %s cannot be opened\n", argv[1]);
			return 77;
		}
		CHECK(near(CMTimeGetSeconds(asset.duration), 1.2, 0.01), "asset duration %.3f", CMTimeGetSeconds(asset.duration));
		CHECK(track.naturalSize.width == 64 && track.naturalSize.height == 48, "track size %gx%g", track.naturalSize.width, track.naturalSize.height);
		CHECK(near(CMTimeGetSeconds(track.minFrameDuration), 0.1, 0.0001), "minFrameDuration %.4f", CMTimeGetSeconds(track.minFrameDuration));

		// A fresh reader and output.
		NSError *error = nil;
		AVAssetReader *reader = [[[AVAssetReader alloc] initWithAsset:asset error:&error] autorelease];
		CHECK(reader != nil && error == nil, "initWithAsset:error: failed: %s", error.description.UTF8String);
		CHECK(reader.status == AVAssetReaderStatusUnknown, "fresh reader status %ld", (long)reader.status);
		CHECK(reader.asset == asset, "reader.asset");
		CHECK(CMTimeCompare(reader.timeRange.start, kCMTimeZero) == 0 && CMTIME_IS_POSITIVE_INFINITY(reader.timeRange.duration),
			"default timeRange");
		CHECK(reader.outputs.count == 0, "fresh reader has outputs");
		AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
			outputSettings:@{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA) }];
		CHECK([output isKindOfClass:[AVAssetReaderOutput class]], "AVAssetReaderTrackOutput is not an AVAssetReaderOutput");
		CHECK(output.alwaysCopiesSampleData, "alwaysCopiesSampleData defaults to NO");
		CHECK(!output.supportsRandomAccess, "supportsRandomAccess defaults to YES");
		CHECK(output.track == track, "output.track");
		CHECK([output.mediaType isEqualToString:AVMediaTypeVideo], "output.mediaType %s", output.mediaType.UTF8String);
		CHECK([exceptionName(^{ [output copyNextSampleBuffer]; }) isEqualToString:NSInternalInconsistencyException],
			"copyNextSampleBuffer before startReading does not raise");
		CHECK([reader canAddOutput:output], "canAddOutput: NO");
		[reader addOutput:output];
		CHECK(reader.outputs.count == 1, "outputs after addOutput:");
		CHECK(![reader canAddOutput:output], "the same output can be added again");
		AVAssetReader *other = [[[AVAssetReader alloc] initWithAsset:asset error:NULL] autorelease];
		CHECK([exceptionName(^{ [other addOutput:output]; }) isEqualToString:NSInternalInconsistencyException],
			"an output can be added to a second reader");
		CHECK([reader startReading], "startReading");
		CHECK(reader.status == AVAssetReaderStatusReading, "status after startReading %ld", (long)reader.status);
		CHECK(![reader canAddOutput:[AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil]], "canAddOutput: while reading");
		CHECK([exceptionName(^{ [reader startReading]; }) isEqualToString:NSInternalInconsistencyException], "startReading twice does not raise");
		// Cancelling in the middle.
		CMSampleBufferRef first = [output copyNextSampleBuffer];
		CHECK(first != NULL, "no first sample");
		if (first)
			CFRelease(first);
		[reader cancelReading];
		CHECK(reader.status == AVAssetReaderStatusCancelled, "status after cancelReading %ld", (long)reader.status);
		CMSampleBufferRef afterCancel = [output copyNextSampleBuffer];
		CHECK(afterCancel == NULL, "a sample after cancelReading");
		if (afterCancel)
			CFRelease(afterCancel);

		// No outputs: nothing to read.
		AVAssetReader *empty = [[[AVAssetReader alloc] initWithAsset:asset error:NULL] autorelease];
		CHECK([empty startReading] && empty.status == AVAssetReaderStatusCompleted, "a reader without outputs: status %ld", (long)empty.status);

		// Wrong settings.
		CHECK([exceptionName(^{ [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{}]; })
			isEqualToString:NSInvalidArgumentException], "empty output settings do not raise");
		CHECK([exceptionName(^{ [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{ @"Bogus": @1 }]; })
			isEqualToString:NSInvalidArgumentException], "output settings without a known key do not raise");
		CHECK([exceptionName(^{ [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{ AVVideoCodecKey: @"avc1" }]; })
			isEqualToString:NSInvalidArgumentException], "compressed output settings do not raise");

		// A file that is not there.
		error = nil;
		AVAsset *missing = [AVAsset assetWithURL:[NSURL fileURLWithPath:@"/nonexistent/missing.mp4"]];
		AVAssetReader *none = [[[AVAssetReader alloc] initWithAsset:missing error:&error] autorelease];
		CHECK(none == nil, "a reader for a missing file");
		CHECK([error.domain isEqualToString:AVFoundationErrorDomain] && error.code == -11800, "missing file error %s", error.description.UTF8String);

		// The decoded frames.
		ReadResult r = readTrack(asset, @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA) }, NULL);
		checkDecodedRun("BGRA", r, 12, 0);
		CHECK(r.format == kCVPixelFormatType_32BGRA && r.width == 64 && r.height == 48, "BGRA: frames are 0x%08x %zux%zu", (unsigned)r.format, r.width, r.height);
		CHECK(isRed(r.pixel[0]) && isRed(r.pixel[5]), "BGRA: frames 0 and 5 are 0x%06lx 0x%06lx, not red", r.pixel[0], r.pixel[5]);
		CHECK(isBlue(r.pixel[6]) && isBlue(r.pixel[11]), "BGRA: frames 6 and 11 are 0x%06lx 0x%06lx, not blue", r.pixel[6], r.pixel[11]);

		r = readTrack(asset, @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
			(id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES }, NULL);
		checkDecodedRun("420f", r, 12, 0);
		CHECK(r.format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange && r.width == 64 && r.height == 48, "420f: frames are 0x%08x %zux%zu", (unsigned)r.format, r.width, r.height);
		CHECK(isYCC(r.pixel[0], 76, 85, 255), "420f: frame 0 Y'CbCr 0x%06lx, macOS gives 76,85,255", r.pixel[0]);

		r = readTrack(asset, @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) }, NULL);
		checkDecodedRun("420v", r, 12, 0);
		CHECK(r.format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, "420v: frames are 0x%08x", (unsigned)r.format);
		CHECK(isYCC(r.pixel[0], 81, 90, 240), "420v: frame 0 Y'CbCr 0x%06lx, macOS gives 81,90,240", r.pixel[0]);

		// A list of formats: the first one.
		r = readTrack(asset, @{ (id)kCVPixelBufferPixelFormatTypeKey: @[ @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange), @(kCVPixelFormatType_32BGRA) ] }, NULL);
		CHECK(r.count == 12 && r.format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, "format list: %d frames of 0x%08x", r.count, (unsigned)r.format);

		r = readTrack(asset, @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @32, (id)kCVPixelBufferHeightKey: @16 }, NULL);
		checkDecodedRun("scaled", r, 12, 0);
		CHECK(r.width == 32 && r.height == 16, "scaled: frames are %zux%zu, not 32x16", r.width, r.height);
		CHECK(isRed(r.pixel[0]) && isBlue(r.pixel[11]), "scaled: frames 0 and 11 are 0x%06lx 0x%06lx", r.pixel[0], r.pixel[11]);

		// Time ranges: the end is excluded; a start between two frames gets the earlier frame at the start.
		CMTimeRange range = CMTimeRangeMake(CMTimeMake(3, 10), CMTimeMake(5, 10));
		r = readTrack(asset, @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA) }, &range);
		checkDecodedRun("range 0.3+0.5", r, 5, 0.3);
		CHECK(isRed(r.pixel[0]) && isBlue(r.pixel[4]), "range 0.3+0.5: frames 0 and 4 are 0x%06lx 0x%06lx", r.pixel[0], r.pixel[4]);
		range = CMTimeRangeMake(CMTimeMake(35, 100), kCMTimePositiveInfinity);
		r = readTrack(asset, @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA) }, &range);
		checkDecodedRun("range 0.35+inf", r, 9, 0.35);

		// Without output settings: the stored samples, in decode order, with their durations.
		r = readTrack(asset, nil, NULL);
		int compressed = 0;
		for (int i = 0; i < r.count; i++)
			compressed += r.pixel[i] == -1;
		CHECK(r.count >= 12 && compressed == r.count, "compressed: %d samples, %d without image", r.count, compressed);
		CHECK(r.statusAfter == AVAssetReaderStatusCompleted, "compressed: status after the end %ld", (long)r.statusAfter);

		// Looping: a new reader for every pass.
		for (int pass = 0; pass < 3; pass++) {
			r = readTrack(asset, @{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA) }, NULL);
			CHECK(r.count == 12 && isRed(r.pixel[0]) && isBlue(r.pixel[11]), "pass %d: %d frames", pass, r.count);
		}
	}
	if (failures) {
		printf("%d check(s) failed\n", failures);
		return 1;
	}
	printf("PASS\n");
	return 0;
}
