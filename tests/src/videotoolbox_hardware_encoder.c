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

// Hardware video encoding, as video calls ask for it: an H.264 session created with
// {RequireHardwareAcceleratedVideoEncoder: true, EnableLowLatencyRateControl: true} (Microsoft Teams' encoder
// specification) gets the low-latency encoder "com.apple.videotoolbox.videoencoder.h264.rtvc", which does not
// answer UsingHardwareAcceleratedVideoEncoder (kVTPropertyNotSupportedErr). It delivers frames in order without
// reordering (decode time = presentation time), keeps parameter sets out of the samples, makes a key frame
// when asked, takes EnableLTR and marks the frame after ForceLTRRefresh ReferenceWasRefreshed (macOS refers it to
// an acknowledged long-term reference, Darling makes it a key frame), follows a bit rate change mid-stream, and may drop a frame to hold the rate (status 0,
// kVTEncodeInfo_FrameDropped, no sample). Without a specification the hardware encoder ("...ave.avc") is used
// and says so; EnableHardwareAcceleratedVideoEncoder false gives the software one ("...h264"), which does not
// answer the property either. Expected values observed on macOS 27.2.1 (arm64).
// Exit status 77 means SKIP (no hardware encoder here).
// Prints PASS/FAIL lines; the exit code is the number of failures.

#include <VideoToolbox/VideoToolbox.h>
#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int failures;
#define CHECK(cond, ...) do { if (cond) printf("PASS: "); else { printf("FAIL: "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

#define W 1280
#define H 720
#define NFRAMES 60

typedef struct {
	pthread_mutex_t lock;
	int count, errors, dropped, refreshed, unmarked, qpMatches, outOfOrder, reordered, withParameterSets, keyFrames, keyAt30;
	int64_t lastPts;
	size_t bytesFirstHalf, bytesSecondHalf;
} Out;

static void callback(void *ref, void *frameRef, OSStatus status, VTEncodeInfoFlags flags, CMSampleBufferRef sb)
{
	Out *o = ref;
	pthread_mutex_lock(&o->lock);
	int index = (int) (intptr_t) frameRef;
	if (status == noErr && sb == NULL && (flags & kVTEncodeInfo_FrameDropped)) {
		o->dropped++;
	} else if (status != noErr || sb == NULL) {
		o->errors++;
	} else {
		CMTime pts = CMSampleBufferGetPresentationTimeStamp(sb), dts = CMSampleBufferGetDecodeTimeStamp(sb);
		if (pts.value <= o->lastPts)
			o->outOfOrder++;
		o->lastPts = pts.value;
		if (CMTIME_IS_VALID(dts) && CMTimeCompare(pts, dts) != 0)
			o->reordered++;
		CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sb, false);
		CFDictionaryRef a = attachments && CFArrayGetCount(attachments) ? CFArrayGetValueAtIndex(attachments, 0) : NULL;
		bool key = a == NULL || !CFDictionaryContainsKey(a, kCMSampleAttachmentKey_NotSync)
			|| !CFBooleanGetValue(CFDictionaryGetValue(a, kCMSampleAttachmentKey_NotSync));
		o->keyFrames += key;
		if (a == NULL || CFDictionaryGetValue(a, kCMSampleAttachmentKey_IsDependedOnByOthers) != kCFBooleanTrue
		    || CFDictionaryGetValue(a, kCMSampleAttachmentKey_DependsOnOthers) == NULL
		    || CFDictionaryGetValue(a, CFSTR("TemporalID")) == NULL)
			o->unmarked++;
		if (index >= 45 && o->refreshed == 0)
			o->refreshed = a && CFDictionaryGetValue(a, CFSTR("ReferenceWasRefreshed")) == kCFBooleanTrue ? 1 : -1;
		if (index >= 30 && o->keyAt30 == 0)
			o->keyAt30 = key ? 1 : -1; // the first frame delivered from the forced one on
		CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sb);
		size_t length = CMBlockBufferGetDataLength(bb);
		uint8_t *data = malloc(length);
		CMBlockBufferCopyDataBytes(bb, 0, length, data);
		for (size_t p = 0; p + 4 < length;) {
			uint32_t n = (uint32_t) data[p] << 24 | data[p + 1] << 16 | data[p + 2] << 8 | data[p + 3];
			int type = data[p + 4] & 0x1f;
			if (type == 7 || type == 8)
				o->withParameterSets++;
			p += 4 + n;
		}
		free(data);
		if (getenv("VERBOSE"))
			printf("frame %d: %zu bytes%s\n", index, length, key ? ", key frame" : "");
		CFNumberRef avgQP = a ? CFDictionaryGetValue(a, CFSTR("EncodedFrameAvgQP")) : NULL;
		int reported = -1;
		if (avgQP)
			CFNumberGetValue(avgQP, kCFNumberIntType, &reported);
		if (reported == (index < NFRAMES / 2 ? 20 : 45))
			o->qpMatches++;
		if (index < NFRAMES / 2)
			o->bytesFirstHalf += length;
		else
			o->bytesSecondHalf += length;
	}
	o->count++;
	pthread_mutex_unlock(&o->lock);
}

static CVPixelBufferRef frame(int i)
{
	CVPixelBufferRef pb = NULL;
	CVPixelBufferCreate(NULL, W, H, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, NULL, &pb);
	CVPixelBufferLockBaseAddress(pb, 0);
	uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(pb, 0), *uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1);
	size_t ys = CVPixelBufferGetBytesPerRowOfPlane(pb, 0), uvs = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
	srand(i + 1);
	for (int r = 0; r < H; r++)
		for (int c = 0; c < W; c++)
			y[r * ys + c] = (uint8_t) (16 + ((c + 4 * i) / 8 + r / 8) % 200 + rand() % 3);
	for (int r = 0; r < H / 2; r++)
		for (int c = 0; c < W; c++)
			uv[r * uvs + c] = (uint8_t) (96 + (c * 3 + r + i) % 64);
	CVPixelBufferUnlockBaseAddress(pb, 0);
	return pb;
}

static CFDictionaryRef spec(bool require, bool lowLatency, int enable)
{
	CFMutableDictionaryRef d = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	if (require)
		CFDictionarySetValue(d, kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder, kCFBooleanTrue);
	if (lowLatency)
		CFDictionarySetValue(d, kVTVideoEncoderSpecification_EnableLowLatencyRateControl, kCFBooleanTrue);
	if (enable >= 0)
		CFDictionarySetValue(d, kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder, enable ? kCFBooleanTrue : kCFBooleanFalse);
	return d;
}

static void setNumber(VTCompressionSessionRef s, CFStringRef key, int32_t v)
{
	CFNumberRef n = CFNumberCreate(NULL, kCFNumberSInt32Type, &v);
	VTSessionSetProperty(s, key, n);
	CFRelease(n);
}

static int usingHardware(VTCompressionSessionRef s, char *encoderID, size_t size)
{
	CFBooleanRef hw = NULL;
	OSStatus st = VTSessionCopyProperty(s, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, NULL, &hw);
	CFStringRef id = NULL;
	VTSessionCopyProperty(s, kVTCompressionPropertyKey_EncoderID, NULL, &id);
	encoderID[0] = 0;
	if (id) {
		CFStringGetCString(id, encoderID, size, kCFStringEncodingUTF8);
		CFRelease(id);
	}
	int r = st != noErr ? -2 : hw == NULL ? -1 : CFBooleanGetValue(hw);
	if (hw)
		CFRelease(hw);
	return r;
}

int main(void)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	setenv("DARLING_VIDEOTOOLBOX_HARDWARE", "1", 0); // Darling: VAAPI is opt-in for now

	CFArrayRef list = NULL;
	VTCopyVideoEncoderList(NULL, &list);
	int hardwareH264 = 0;
	for (CFIndex i = 0; list && i < CFArrayGetCount(list); i++) {
		CFDictionaryRef e = CFArrayGetValueAtIndex(list, i);
		CFNumberRef type = CFDictionaryGetValue(e, kVTVideoEncoderList_CodecType);
		int32_t t = 0;
		CFNumberGetValue(type, kCFNumberSInt32Type, &t);
		CFBooleanRef hw = CFDictionaryGetValue(e, CFSTR("IsHardwareAccelerated"));
		char id[128] = "";
		CFStringGetCString(CFDictionaryGetValue(e, kVTVideoEncoderList_EncoderID), id, sizeof(id), kCFStringEncodingUTF8);
		if (t == kCMVideoCodecType_H264 && hw && CFBooleanGetValue(hw)) {
			hardwareH264 = 1;
			printf("hardware H.264 encoder in the list: %s\n", id);
		}
	}

	VTCompressionSessionRef s = NULL;
	Out out = { PTHREAD_MUTEX_INITIALIZER, .lastPts = -1 };
	CFDictionaryRef teams = spec(true, true, -1);
	OSStatus st = VTCompressionSessionCreate(NULL, W, H, kCMVideoCodecType_H264, teams, NULL, NULL, callback, &out, &s);
	CFRelease(teams);
	if (st == kVTCouldNotFindVideoEncoderErr && !hardwareH264) {
		printf("SKIP: no hardware H.264 encoder\n");
		return 77;
	}
	CHECK(st == noErr && s, "a session with Teams' specification is created (%d)", (int) st);
	CHECK(hardwareH264, "the encoder list has a hardware H.264 encoder (IsHardwareAccelerated)");
	if (s == NULL)
		return failures;
	char encoderID[128];
	int hw = usingHardware(s, encoderID, sizeof(encoderID));
	CHECK(hw == -2 && !strcmp(encoderID, "com.apple.videotoolbox.videoencoder.h264.rtvc"),
	      "the low-latency encoder %s, which does not answer UsingHardwareAcceleratedVideoEncoder (%d)", encoderID, hw);

	// The properties Teams sets on it, with macOS's defaults.
	CFNumberRef count = NULL, fraction = NULL;
	CFBooleanRef reorder = NULL;
	VTSessionCopyProperty(s, kVTCompressionPropertyKey_ReferenceBufferCount, NULL, &count);
	VTSessionCopyProperty(s, kVTCompressionPropertyKey_BaseLayerBitRateFraction, NULL, &fraction);
	VTSessionCopyProperty(s, kVTCompressionPropertyKey_AllowFrameReordering, NULL, &reorder);
	int32_t countValue = 0;
	double fractionValue = 0;
	if (count) CFNumberGetValue(count, kCFNumberSInt32Type, &countValue);
	if (fraction) CFNumberGetValue(fraction, kCFNumberFloat64Type, &fractionValue);
	CHECK(countValue == -1 && fractionValue > 0.59 && fractionValue < 0.61 && reorder == kCFBooleanFalse,
	      "defaults: ReferenceBufferCount -1, BaseLayerBitRateFraction 0.6, AllowFrameReordering false");
	if (count) CFRelease(count);
	if (fraction) CFRelease(fraction);
	if (reorder) CFRelease(reorder);
	float one = 1.0f;
	CFNumberRef oneNumber = CFNumberCreate(NULL, kCFNumberFloat32Type, &one);
	st = VTSessionSetProperty(s, kVTCompressionPropertyKey_BaseLayerFrameRateFraction, oneNumber);
	CHECK(st == noErr, "it takes BaseLayerFrameRateFraction (%d)", (int) st);
	CFRelease(oneNumber);
	int32_t delay = 0;
	CFNumberRef delayNumber = CFNumberCreate(NULL, kCFNumberSInt32Type, &delay);
	st = VTSessionSetProperty(s, kVTCompressionPropertyKey_MaxFrameDelayCount, delayNumber);
	CHECK(st == kVTPropertyNotSupportedErr, "it has no MaxFrameDelayCount (%d)", (int) st);
	CFRelease(delayNumber);
	st = VTSessionSetProperty(s, kVTCompressionPropertyKey_EnableLTR, kCFBooleanTrue);
	CHECK(st == noErr, "it takes EnableLTR (%d)", (int) st);
	VTSessionSetProperty(s, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
	VTSessionSetProperty(s, kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_ConstrainedHigh_AutoLevel);
	setNumber(s, kVTCompressionPropertyKey_AverageBitRate, 2000000);
	setNumber(s, kVTCompressionPropertyKey_ExpectedFrameRate, 30);
	setNumber(s, kVTCompressionPropertyKey_MaxKeyFrameInterval, 3000);
	for (int i = 0; i < NFRAMES; i++) {
		if (i == NFRAMES / 2)
			setNumber(s, kVTCompressionPropertyKey_AverageBitRate, 300000);
		CVPixelBufferRef pb = frame(i);
		CFDictionaryRef props = NULL;
		if (i == 30 || i == 45) {
			const void *k[] = { i == 30 ? kVTEncodeFrameOptionKey_ForceKeyFrame : kVTEncodeFrameOptionKey_ForceLTRRefresh },
			           *v[] = { kCFBooleanTrue };
			props = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
		}
		VTCompressionSessionEncodeFrame(s, pb, CMTimeMake(i, 30), CMTimeMake(1, 30), props, (void *) (intptr_t) i, NULL);
		if (props)
			CFRelease(props);
		CVPixelBufferRelease(pb);
		usleep(33333); // as a camera delivers them
	}
	VTCompressionSessionCompleteFrames(s, kCMTimeInvalid);
	printf("%d frames, %d errors, %d dropped, first half %zu bytes, second half %zu bytes, %d key frames\n", out.count,
	       out.errors, out.dropped, out.bytesFirstHalf, out.bytesSecondHalf, out.keyFrames);
	CHECK(out.count == NFRAMES && out.errors == 0 && out.dropped < NFRAMES * 3 / 4,
	      "every frame is answered without error, also across the bit rate change (%d dropped)", out.dropped);
	CHECK(out.unmarked == 0, "every sample says IsDependedOnByOthers (true), DependsOnOthers and TemporalID (%d do not)", out.unmarked);
	CHECK(out.outOfOrder == 0 && out.reordered == 0, "frames come out in order, decode time = presentation time");
	CHECK(out.withParameterSets == 0, "no SPS/PPS inside the samples (%d)", out.withParameterSets);
	CHECK(out.keyAt30 == 1 && out.keyFrames >= 2, "the first frame and the forced one are key frames (%d)", out.keyFrames);
	CHECK(out.refreshed == 1, "the frame after ForceLTRRefresh says ReferenceWasRefreshed");
	CHECK(out.bytesSecondHalf * 2 < out.bytesFirstHalf, "the lower bit rate takes effect");
	VTCompressionSessionInvalidate(s);
	CFRelease(s);

	// BaseFrameQP: with no bit rate set, each frame is encoded at the QP given with it, which comes back as
	// EncodedFrameAvgQP (Microsoft Teams controls the rate this way).
	s = NULL;
	Out qpOut = { PTHREAD_MUTEX_INITIALIZER, .lastPts = -1 };
	CFDictionaryRef lowLatency = spec(true, true, -1);
	VTCompressionSessionCreate(NULL, W, H, kCMVideoCodecType_H264, lowLatency, NULL, NULL, callback, &qpOut, &s);
	CFRelease(lowLatency);
	CFBooleanRef supports = NULL;
	if (s)
		VTSessionCopyProperty(s, kVTCompressionPropertyKey_SupportsBaseFrameQP, NULL, &supports);
	CHECK(supports == kCFBooleanTrue, "the low-latency encoder supports BaseFrameQP");
	if (supports)
		CFRelease(supports);
	for (int i = 0; s && i < NFRAMES; i++) {
		CVPixelBufferRef pb = frame(i);
		int32_t qp = i < NFRAMES / 2 ? 20 : 45;
		CFNumberRef qpNumber = CFNumberCreate(NULL, kCFNumberSInt32Type, &qp);
		const void *k[] = { kVTEncodeFrameOptionKey_BaseFrameQP }, *v[] = { qpNumber };
		CFDictionaryRef props = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
		VTCompressionSessionEncodeFrame(s, pb, CMTimeMake(i, 30), CMTimeMake(1, 30), props, (void *) (intptr_t) i, NULL);
		CFRelease(props);
		CFRelease(qpNumber);
		CVPixelBufferRelease(pb);
		usleep(33333);
	}
	if (s) {
		VTCompressionSessionCompleteFrames(s, kCMTimeInvalid);
		VTCompressionSessionInvalidate(s);
		CFRelease(s);
	}
	printf("BaseFrameQP: %d frames, %d dropped, QP 20 %zu bytes, QP 45 %zu bytes, QPs reported %d/%d\n", qpOut.count, qpOut.dropped,
	       qpOut.bytesFirstHalf, qpOut.bytesSecondHalf, qpOut.qpMatches, qpOut.count - qpOut.dropped);
	CHECK(qpOut.count == NFRAMES && qpOut.errors == 0, "every frame with a BaseFrameQP is answered without error");
	CHECK(qpOut.qpMatches > 0 && qpOut.qpMatches == qpOut.count - qpOut.dropped, "EncodedFrameAvgQP is the BaseFrameQP of each frame");
	CHECK(qpOut.bytesSecondHalf * 3 < qpOut.bytesFirstHalf, "QP 45 makes much smaller frames than QP 20");

	// Without a specification hardware is used when there is one; EnableHardwareAcceleratedVideoEncoder false turns it off.
	s = NULL;
	VTCompressionSessionCreate(NULL, W, H, kCMVideoCodecType_H264, NULL, NULL, NULL, callback, &out, &s);
	hw = s ? usingHardware(s, encoderID, sizeof(encoderID)) : -3;
	CHECK(hw == 1 && strcmp(encoderID, "com.apple.videotoolbox.videoencoder.h264") != 0,
	      "without a specification: the hardware encoder %s (%d)", encoderID, hw);
	if (s) { VTCompressionSessionInvalidate(s); CFRelease(s); }
	s = NULL;
	CFDictionaryRef off = spec(false, false, 0);
	VTCompressionSessionCreate(NULL, W, H, kCMVideoCodecType_H264, off, NULL, NULL, callback, &out, &s);
	CFRelease(off);
	hw = s ? usingHardware(s, encoderID, sizeof(encoderID)) : -3;
	CHECK(hw == -2 && !strcmp(encoderID, "com.apple.videotoolbox.videoencoder.h264"),
	      "EnableHardwareAcceleratedVideoEncoder false: the software encoder %s (%d)", encoderID, hw);
	if (s) { VTCompressionSessionInvalidate(s); CFRelease(s); }

	printf(failures ? "FAILED %d\n" : "ALL PASSED\n", failures);
	return failures;
}
