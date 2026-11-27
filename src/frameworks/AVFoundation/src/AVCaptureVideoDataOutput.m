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

#import "AVCaptureCameraInternal.h"
#include <mach/mach_time.h>
extern void instrumentObjcMessageSends(BOOL flag);
#import "AVCaptureFrameConverter.h"
#import <CoreMedia/CoreMedia.h>
#include <objc/runtime.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>

// DARLING_AVFOUNDATION_DEBUG=1: what outputs capture (the settings when they start, the first frame, every
// 300th, and frames that could not be converted) goes to stderr.
static BOOL debugEnabled(void)
{
	static int enabled = -1;
	if (enabled < 0)
		enabled = getenv("DARLING_AVFOUNDATION_DEBUG") != NULL;
	return enabled;
}

@implementation AVCaptureVideoDataOutput {
	id _delegate; // weak
	dispatch_queue_t _queue;
	NSDictionary<NSString *, id> *_videoSettings;
	BOOL _alwaysDiscardsLateVideoFrames;
	CMTime _minFrameDuration;
	AVCaptureCameraStream *_stream;
	AVCaptureFrameConverter *_converter;
	_Atomic int _framesWithDelegate;
}

- (instancetype) init {
	if (!(self = [super init]))
		return nil;
	_alwaysDiscardsLateVideoFrames = YES;
	_minFrameDuration = kCMTimeInvalid;
	return self;
}

- (void) dealloc {
	[self _stopCapturing];
	objc_storeWeak(&_delegate, nil);
	if (_queue)
		dispatch_release(_queue);
	[_videoSettings release];
	[super dealloc];
}

- (BOOL) _acceptsMediaType: (AVMediaType) mediaType {
	return [mediaType isEqualToString: AVMediaTypeVideo];
}

- (void) setSampleBufferDelegate: (id<AVCaptureVideoDataOutputSampleBufferDelegate>) delegate queue: (dispatch_queue_t) queue {
	if (delegate != nil && queue == NULL)
		[NSException raise: NSInvalidArgumentException format: @"Can't set a sample buffer delegate without a queue"];
	@synchronized (self) {
		objc_storeWeak(&_delegate, delegate);
		if (queue)
			dispatch_retain(queue);
		if (_queue)
			dispatch_release(_queue);
		_queue = delegate ? queue : NULL;
		if (!delegate && queue)
			dispatch_release(queue);
	}
}

- (id<AVCaptureVideoDataOutputSampleBufferDelegate>) sampleBufferDelegate {
	return objc_loadWeak(&_delegate);
}

- (dispatch_queue_t) sampleBufferCallbackQueue {
	@synchronized (self) {
		return _queue;
	}
}

- (NSArray<NSNumber *> *) availableVideoCVPixelFormatTypes {
	return [AVCaptureFrameConverter availablePixelFormats];
}

// Without a connection there are no settings to speak of (nil, as on macOS); with one, what was set, or the
// device's: '420v' at the active format's size.
- (NSDictionary<NSString *, id> *) videoSettings {
	AVCaptureConnection *connection = [self connectionWithMediaType: AVMediaTypeVideo];
	if (connection == nil)
		return nil;
	@synchronized (self) {
		if (_videoSettings != nil)
			return [[_videoSettings retain] autorelease];
	}
	AVCaptureInput *input = [[connection.inputPorts firstObject] input];
	AVCaptureCameraMode *mode = [input isKindOfClass: [AVCaptureDeviceInput class]]
		? [[(AVCaptureDeviceInput *) input device].activeFormat _mode] : nil;
	NSMutableDictionary *settings = [NSMutableDictionary dictionaryWithObject: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
	                                                                   forKey: (id) kCVPixelBufferPixelFormatTypeKey];
	if (mode) {
		settings[(id) kCVPixelBufferWidthKey] = @(mode.width);
		settings[(id) kCVPixelBufferHeightKey] = @(mode.height);
	}
	return settings;
}

- (void) setVideoSettings: (NSDictionary<NSString *, id> *) videoSettings {
	NSNumber *format = videoSettings[(id) kCVPixelBufferPixelFormatTypeKey];
	if (format != nil && ![[self availableVideoCVPixelFormatTypes] containsObject: format])
		[NSException raise: NSInvalidArgumentException format: @"Unsupported pixel format type 0x%x", [format unsignedIntValue]];
	@synchronized (self) {
		[_videoSettings release];
		_videoSettings = [videoSettings copy];
	}
}

- (BOOL) alwaysDiscardsLateVideoFrames {
	return _alwaysDiscardsLateVideoFrames;
}

- (void) setAlwaysDiscardsLateVideoFrames: (BOOL) flag {
	_alwaysDiscardsLateVideoFrames = flag;
}

- (CMTime) minFrameDuration {
	return _minFrameDuration;
}

- (void) setMinFrameDuration: (CMTime) duration {
	_minFrameDuration = duration;
}

#pragma mark Capture

- (void) _startCapturing {
	[self _stopCapturing];
	AVCaptureConnection *connection = [self connectionWithMediaType: AVMediaTypeVideo];
	AVCaptureInput *input = [[connection.inputPorts firstObject] input];
	if (connection == nil || !connection.enabled || ![input isKindOfClass: [AVCaptureDeviceInput class]])
		return;
	AVCaptureDevice *device = [(AVCaptureDeviceInput *) input device];
	AVCaptureCameraInfo *camera = [device _camera];
	AVCaptureCameraMode *mode = [device.activeFormat _mode];
	AVCaptureCameraBackend *backend = [AVCaptureCameraBackend sharedBackend];
	if (camera == nil || mode == nil || backend == nil)
		return;
	double fps = [device _activeFrameRate];
	if (fps <= 0)
		fps = 30;
	CMTime frameDuration = CMTimeMakeWithSeconds(1.0 / fps, 1000000);
	if (debugEnabled())
		fprintf(stderr, "AVFoundation: %p capturing %s at %dx%d %.3g fps, video settings %s, delegate %s\n", self,
		        [camera.localizedName UTF8String], mode.width, mode.height, fps, [[_videoSettings description] UTF8String],
		        [NSStringFromClass([objc_loadWeak(&_delegate) class]) UTF8String]);
	__block unsigned delivered = 0, failed = 0;

	AVCaptureFrameConverter *converter = [[AVCaptureFrameConverter new] autorelease];
	atomic_store(&_framesWithDelegate, 0);
	// Not retained by the handler (__block, without ARC): the stream stops before the output goes away.
	__block AVCaptureVideoDataOutput *output = self;
	AVCaptureCameraStream *stream = [backend startStreamForCamera: camera width: mode.width height: mode.height fps: fps
	                                                      handler: ^(const uint8_t *data, size_t size, int stride, BOOL mjpg,
	                                                                 uint32_t rawFormat, int width, int height, uint64_t hostTime) {
		@autoreleasepool {
			id delegate;
			dispatch_queue_t queue;
			NSDictionary *settings;
			@synchronized (output) {
				delegate = [objc_loadWeak(&output->_delegate) retain];
				queue = output->_queue;
				if (queue)
					dispatch_retain(queue);
				settings = [[output->_videoSettings retain] autorelease];
			}
			if (delegate == nil || queue == NULL ||
			    (output->_alwaysDiscardsLateVideoFrames && atomic_load(&output->_framesWithDelegate) > 0)) {
				[delegate release];
				if (queue)
					dispatch_release(queue);
				return;
			}
			OSType pixelFormat = [settings[(id) kCVPixelBufferPixelFormatTypeKey] unsignedIntValue];
			int outputWidth = [settings[(id) kCVPixelBufferWidthKey] intValue];
			int outputHeight = [settings[(id) kCVPixelBufferHeightKey] intValue];
			CVPixelBufferRef pixelBuffer = [converter copyPixelBufferFromData: data size: size stride: stride mjpg: mjpg
			                                                        rawFormat: rawFormat width: width height: height
			                                                      pixelFormat: pixelFormat outputWidth: outputWidth
			                                                     outputHeight: outputHeight];
			CMVideoFormatDescriptionRef description = NULL;
			CMSampleBufferRef sampleBuffer = NULL;
			// DARLING_AVFOUNDATION_DUMP_FRAME=<path>: the 60th frame's planes are written there as they are (to check
			// the colours of the capture path apart from the application's).
			static const char *dumpPath;
			static dispatch_once_t dumpOnce;
			dispatch_once(&dumpOnce, ^{ dumpPath = getenv("DARLING_AVFOUNDATION_DUMP_FRAME"); });
			if (dumpPath != NULL && pixelBuffer != NULL && delivered == 59) {
				FILE *dump = fopen(dumpPath, "wb");
				if (dump != NULL) {
					CVPixelBufferLockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
					size_t planes = CVPixelBufferIsPlanar(pixelBuffer) ? CVPixelBufferGetPlaneCount(pixelBuffer) : 1;
					for (size_t p = 0; p < planes; p++) {
						const uint8_t *base = CVPixelBufferIsPlanar(pixelBuffer) ? CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, p)
						                                                         : CVPixelBufferGetBaseAddress(pixelBuffer);
						size_t stride = CVPixelBufferIsPlanar(pixelBuffer) ? CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, p)
						                                                   : CVPixelBufferGetBytesPerRow(pixelBuffer);
						size_t rows = CVPixelBufferIsPlanar(pixelBuffer) ? CVPixelBufferGetHeightOfPlane(pixelBuffer, p)
						                                                 : CVPixelBufferGetHeight(pixelBuffer);
						size_t bytes = CVPixelBufferIsPlanar(pixelBuffer)
							? CVPixelBufferGetWidthOfPlane(pixelBuffer, p) * (p == 0 ? 1 : 2) : CVPixelBufferGetBytesPerRow(pixelBuffer);
						for (size_t r = 0; r < rows; r++)
							fwrite(base + r * stride, 1, bytes, dump);
					}
					CVPixelBufferUnlockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
					fclose(dump);
					fprintf(stderr, "AVFoundation: frame %zux%zu written to %s\n", CVPixelBufferGetWidth(pixelBuffer),
					        CVPixelBufferGetHeight(pixelBuffer), dumpPath);
				}
			}
			if (pixelBuffer != NULL &&
			    CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, pixelBuffer, &description) == noErr) {
				CMSampleTimingInfo timing = {frameDuration, CMClockMakeHostTimeFromSystemUnits(hostTime), kCMTimeInvalid};
				CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, pixelBuffer, description, &timing, &sampleBuffer);
			}
			if (description)
				CFRelease(description);
			if (pixelBuffer)
				CVPixelBufferRelease(pixelBuffer);
			if (debugEnabled()) {
				if (sampleBuffer == NULL && failed++ % 300 == 0)
					fprintf(stderr, "AVFoundation: %p could not convert a %dx%d %s frame (%zu bytes) to 0x%x %dx%d (%u failed)\n",
					        output, width, height, mjpg ? "MJPEG" : "raw", size, pixelFormat, outputWidth, outputHeight, failed);
				else if (sampleBuffer != NULL && delivered++ % 300 == 0)
					fprintf(stderr, "AVFoundation: %p delivered frame %u (%dx%d -> 0x%x)\n", output, delivered, width, height,
					        pixelFormat);
			}
			if (sampleBuffer == NULL) {
				[delegate release];
				dispatch_release(queue);
				return;
			}
			atomic_fetch_add(&output->_framesWithDelegate, 1);
			[output retain];
			[connection retain];
			dispatch_async(queue, ^{
				static atomic_uint called;
				unsigned call = atomic_fetch_add(&called, 1) + 1;
				uint64_t start = debugEnabled() ? mach_absolute_time() : 0;
				BOOL responds = [delegate respondsToSelector: @selector(captureOutput:didOutputSampleBuffer:fromConnection:)];
				// DARLING_AVFOUNDATION_TRACE_DELEGATE=1: the runtime's message log (/tmp/msgSends-<pid>) covers delegate
				// calls 2 to 4, which shows what a delegate that drops frames looks at.
				static int traceDelegate = -1;
				if (traceDelegate < 0)
					traceDelegate = getenv("DARLING_AVFOUNDATION_TRACE_DELEGATE") != NULL;
				BOOL traced = traceDelegate && call >= 200 && call <= 202;
				if (traced)
					instrumentObjcMessageSends(YES);
				if (responds)
					[delegate captureOutput: output didOutputSampleBuffer: sampleBuffer fromConnection: connection];
				if (traced)
					instrumentObjcMessageSends(NO);
				if (debugEnabled() && (call == 1 || call % 300 == 0))
					fprintf(stderr, "AVFoundation: %p delegate call %u %s (%.2f ms)\n", output, call,
					        responds ? "returned" : "skipped: no captureOutput:didOutputSampleBuffer:fromConnection:",
					        (mach_absolute_time() - start) / 1e6);
				CFRelease(sampleBuffer);
				atomic_fetch_sub(&output->_framesWithDelegate, 1);
				[delegate release];
				[connection release];
				[output release];
			});
			dispatch_release(queue);
		}
	}];
	@synchronized (self) {
		_stream = [stream retain];
		_converter = [converter retain];
	}
}

- (void) _stopCapturing {
	AVCaptureCameraStream *stream;
	AVCaptureFrameConverter *converter;
	@synchronized (self) {
		stream = _stream;
		converter = _converter;
		_stream = nil;
		_converter = nil;
	}
	// When the stream has stopped, no frame is being converted any more.
	[stream stop];
	[stream release];
	[converter release];
}

@end
