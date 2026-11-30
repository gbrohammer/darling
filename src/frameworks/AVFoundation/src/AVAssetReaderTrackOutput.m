/*
 This file is part of Darling.

 Copyright (C) 2017 Lubos Dolezel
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
// Reading a video track: the host FFmpeg demuxes the file (AVPlaybackEngine.h) and VideoToolbox decodes
// the samples into pixel buffers of the requested format, synchronously in copyNextSampleBuffer. Without
// output settings the compressed samples come out as they are stored. Audio tracks are not read yet.

#import "AVAssetReaderPrivate.h"
#import "AVPlaybackPrivate.h"
#import "AVPlaybackEngine.h"
#import <AVFoundation/AVVideoSettings.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <VideoToolbox/VideoToolbox.h>
#import <darling-stub-forwarding.h>
#include <pthread.h>
#include <stdlib.h>

typedef struct {
    CVPixelBufferRef pixelBuffer;
    CMTime pts;
} DecodedFrame;

typedef struct {
    pthread_mutex_t lock;
    BOOL stopped;   // cancelled, failed, or the reader went away
    BOOL finished;  // read to the end
    BOOL audio;     // an audio track: nothing is read (not implemented)
    BOOL passthrough;
    AVPEMedia *media;
    int trackIndex;
    NSURL *URL;
    CMTime start, end; // end invalid: to the end of the media
    CMVideoFormatDescriptionRef sourceDescription;
    VTDecompressionSessionRef session;
    // Scaling or a format VideoToolbox does not decode to: the decoded frames are converted.
    VTPixelTransferSessionRef transfer;
    OSType transferFormat;
    int width, height; // the requested size; 0 for the decoded one
    CFDictionaryRef bufferAttributes;
    CMVideoFormatDescriptionRef outputDescription; // of the last buffer handed out
    BOOL demuxEnded;
    DecodedFrame *frames; // decoded and not handed out yet, in presentation order
    size_t frameCount, frameCapacity;
    DecodedFrame held; // the last frame before the time range's start: it is shown at the start
    unsigned decodeErrors;
} Reading;

static NSString *const kNotStartedReason = @"*** -[AVAssetReaderTrackOutput copyNextSampleBuffer] cannot copy next sample buffer before adding this output to an instance of AVAssetReader (using -addOutput:) and calling -startReading on that asset reader";

#pragma mark - Output settings

// The pixel buffer attribute keys an output setting may hold (CVPixelBuffer.h), besides the
// AVVideoSettings keys that go with decompression.
static BOOL isRecognizedVideoKey(NSString *key)
{
    static NSSet *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = [[NSSet alloc] initWithObjects:
            (id)kCVPixelBufferPixelFormatTypeKey, (id)kCVPixelBufferWidthKey, (id)kCVPixelBufferHeightKey,
            (id)kCVPixelBufferIOSurfacePropertiesKey, (id)kCVPixelBufferMetalCompatibilityKey,
            (id)kCVPixelBufferOpenGLCompatibilityKey, (id)kCVPixelBufferCGImageCompatibilityKey,
            (id)kCVPixelBufferCGBitmapContextCompatibilityKey, (id)kCVPixelBufferBytesPerRowAlignmentKey,
            (id)kCVPixelBufferIOSurfaceOpenGLTextureCompatibilityKey,
            // kCVPixelBufferPlaneAlignmentKey, ...ExtendedPixels{Left,Top,Right,Bottom}Key, ...MemoryAllocatorKey
            @"PlaneAlignment", @"ExtendedPixelsLeft", @"ExtendedPixelsTop", @"ExtendedPixelsRight",
            @"ExtendedPixelsBottom", @"MemoryAllocator",
            @"AVVideoColorPropertiesKey", @"AVVideoAllowWideColorKey", @"AVVideoDecompressionPropertiesKey",
            nil];
    });
    return [keys containsObject:key];
}

// Logs a message once per process.
static void logOnce(NSString *message)
{
    static NSMutableSet *logged;
    @synchronized ([AVAssetReaderTrackOutput class]) {
        if (!logged)
            logged = [[NSMutableSet alloc] init];
        if ([logged containsObject:message])
            return;
        [logged addObject:message];
    }
    NSLog(@"AVFoundation: %@", message);
}

static NSString *oneLine(id object)
{
    return [[[object description] componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@""];
}

// The first requested pixel format (the key holds one or a list in order of preference); 0 if none.
static OSType requestedPixelFormat(NSDictionary *settings)
{
    id value = settings[(id)kCVPixelBufferPixelFormatTypeKey];
    if ([value isKindOfClass:[NSArray class]])
        value = [value firstObject];
    return [value isKindOfClass:[NSNumber class]] ? [value unsignedIntValue] : 0;
}

#pragma mark - Decoding

static void frames_clear(Reading *r)
{
    for (size_t i = 0; i < r->frameCount; i++)
        CVPixelBufferRelease(r->frames[i].pixelBuffer);
    r->frameCount = 0;
}

static void held_clear(Reading *r)
{
    if (r->held.pixelBuffer)
        CVPixelBufferRelease(r->held.pixelBuffer);
    r->held.pixelBuffer = NULL;
}

static BOOL frames_insert(Reading *r, CVPixelBufferRef pixelBuffer, CMTime pts, BOOL front)
{
    if (r->frameCount == r->frameCapacity) {
        size_t capacity = r->frameCapacity ? r->frameCapacity * 2 : 8;
        DecodedFrame *frames = realloc(r->frames, capacity * sizeof(*frames));
        if (!frames)
            return NO;
        r->frames = frames;
        r->frameCapacity = capacity;
    }
    // In presentation order (VideoToolbox hands them out so; this keeps it so in any case).
    size_t at = r->frameCount;
    if (front)
        at = 0;
    else
        while (at > 0 && CMTimeCompare(r->frames[at - 1].pts, pts) > 0)
            at--;
    memmove(&r->frames[at + 1], &r->frames[at], (r->frameCount - at) * sizeof(*r->frames));
    r->frames[at].pixelBuffer = CVPixelBufferRetain(pixelBuffer);
    r->frames[at].pts = pts;
    r->frameCount++;
    return YES;
}

static DecodedFrame frames_pop(Reading *r)
{
    DecodedFrame frame = r->frames[0];
    r->frameCount--;
    memmove(&r->frames[0], &r->frames[1], r->frameCount * sizeof(*r->frames));
    return frame;
}

// Runs inside VTDecompressionSessionDecodeFrame and ...FinishDelayedFrames, which copyNextSampleBuffer
// calls with the lock held.
static void decoded(void *refCon, void *sourceFrameRefCon, OSStatus status, VTDecodeInfoFlags flags,
                    CVImageBufferRef imageBuffer, CMTime pts, CMTime duration)
{
    Reading *r = refCon;
    if (status != noErr || !imageBuffer || !CMTIME_IS_VALID(pts)) {
        if (r->decodeErrors++ < 3)
            NSLog(@"AVFoundation: AVAssetReaderTrackOutput: a frame of %@ could not be decoded (%d); it is skipped", r->URL, (int)status);
        return;
    }
    frames_insert(r, imageBuffer, pts, NO);
}

static void reading_free(Reading *r)
{
    if (!r)
        return;
    frames_clear(r);
    free(r->frames);
    held_clear(r);
    if (r->session) {
        VTDecompressionSessionInvalidate(r->session);
        CFRelease(r->session);
    }
    if (r->transfer) {
        VTPixelTransferSessionInvalidate(r->transfer);
        CFRelease(r->transfer);
    }
    if (r->sourceDescription)
        CFRelease(r->sourceDescription);
    if (r->outputDescription)
        CFRelease(r->outputDescription);
    if (r->bufferAttributes)
        CFRelease(r->bufferAttributes);
    AVPEMediaClose(r->media);
    [r->URL release];
    pthread_mutex_destroy(&r->lock);
    free(r);
}

// Releases what reading holds; the state stays to answer copyNextSampleBuffer with NULL.
static void reading_stop(Reading *r)
{
    r->stopped = YES;
    frames_clear(r);
    held_clear(r);
    if (r->session) {
        VTDecompressionSessionInvalidate(r->session);
        CFRelease(r->session);
        r->session = NULL;
    }
    AVPEMediaClose(r->media);
    r->media = NULL;
}

// The sample buffer handed out for a decoded frame, converted to the requested format and size.
static CMSampleBufferRef make_sample(Reading *r, CVPixelBufferRef decodedBuffer, CMTime pts)
{
    CVPixelBufferRef pixelBuffer = CVPixelBufferRetain(decodedBuffer);
    if (r->transfer) {
        size_t width = r->width ? (size_t)r->width : CVPixelBufferGetWidth(decodedBuffer);
        size_t height = r->height ? (size_t)r->height : CVPixelBufferGetHeight(decodedBuffer);
        OSType format = r->transferFormat ? r->transferFormat : CVPixelBufferGetPixelFormatType(decodedBuffer);
        CVPixelBufferRef converted = NULL;
        if (CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, r->bufferAttributes, &converted) != kCVReturnSuccess ||
            VTPixelTransferSessionTransferImage(r->transfer, decodedBuffer, converted) != noErr) {
            CVPixelBufferRelease(converted);
            CVPixelBufferRelease(pixelBuffer);
            return NULL;
        }
        CVBufferPropagateAttachments(decodedBuffer, converted);
        CVPixelBufferRelease(pixelBuffer);
        pixelBuffer = converted;
    }

    if (!r->outputDescription || !CMVideoFormatDescriptionMatchesImageBuffer(r->outputDescription, pixelBuffer)) {
        if (r->outputDescription)
            CFRelease(r->outputDescription);
        r->outputDescription = NULL;
        CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, pixelBuffer, &r->outputDescription);
    }
    // Decoded frames have no duration or decode time (as on macOS).
    CMSampleTimingInfo timing = { kCMTimeInvalid, pts, kCMTimeInvalid };
    CMSampleBufferRef sample = NULL;
    if (r->outputDescription)
        CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, pixelBuffer, r->outputDescription, &timing, &sample);
    CVPixelBufferRelease(pixelBuffer);
    return sample;
}

// The next decoded frame in the time range, as a sample buffer. NULL at the end (r->finished) or on failure.
static CMSampleBufferRef next_decoded(Reading *r, NSError **failure)
{
    BOOL hasEnd = CMTIME_IS_NUMERIC(r->end);
    for (;;) {
        if (r->frameCount > 0) {
            DecodedFrame frame = frames_pop(r);
            if (hasEnd && CMTimeCompare(frame.pts, r->end) >= 0) {
                // Past the range: nothing after it is wanted.
                CVPixelBufferRelease(frame.pixelBuffer);
                frames_clear(r);
                r->demuxEnded = YES;
                continue;
            }
            if (CMTimeCompare(frame.pts, r->start) < 0) {
                held_clear(r);
                r->held = frame;
                continue;
            }
            if (r->held.pixelBuffer) {
                // The frame that is showing at the range's start comes first, at the start.
                if (CMTimeCompare(frame.pts, r->start) > 0) {
                    frames_insert(r, frame.pixelBuffer, frame.pts, YES);
                    CVPixelBufferRelease(frame.pixelBuffer);
                    frame = r->held;
                    frame.pts = r->start;
                    r->held.pixelBuffer = NULL;
                } else {
                    held_clear(r);
                }
            }
            CMSampleBufferRef sample = make_sample(r, frame.pixelBuffer, frame.pts);
            CVPixelBufferRelease(frame.pixelBuffer);
            if (!sample)
                *failure = AVAssetReaderMakeError(AVAssetReaderErrorDecodeFailed, kVTPixelTransferNotSupportedErr, r->URL);
            return sample;
        }
        if (!r->demuxEnded) {
            CMSampleBufferRef compressed = NULL;
            int result = AVPEMediaCopyNextSample(r->media, r->trackIndex, r->sourceDescription, &compressed);
            if (result > 0) {
                VTDecompressionSessionDecodeFrame(r->session, compressed, 0, NULL, NULL);
                CFRelease(compressed);
            } else if (result == 0) {
                VTDecompressionSessionFinishDelayedFrames(r->session);
                r->demuxEnded = YES;
            } else {
                *failure = AVAssetReaderMakeError(AVAssetReaderErrorUnknown, kCMSampleBufferError_InvalidMediaFormat, r->URL);
                return NULL;
            }
            continue;
        }
        if (r->held.pixelBuffer) {
            // The range starts after the last frame's time, but inside its display time.
            DecodedFrame frame = r->held;
            r->held.pixelBuffer = NULL;
            CMSampleBufferRef sample = make_sample(r, frame.pixelBuffer, r->start);
            CVPixelBufferRelease(frame.pixelBuffer);
            if (!sample)
                *failure = AVAssetReaderMakeError(AVAssetReaderErrorDecodeFailed, kVTPixelTransferNotSupportedErr, r->URL);
            return sample;
        }
        return NULL;
    }
}

// The next compressed sample in the time range, as it is stored.
static CMSampleBufferRef next_compressed(Reading *r, NSError **failure)
{
    if (r->demuxEnded)
        return NULL;
    CMSampleBufferRef sample = NULL;
    int result = AVPEMediaCopyNextSample(r->media, r->trackIndex, r->sourceDescription, &sample);
    if (result < 0)
        *failure = AVAssetReaderMakeError(AVAssetReaderErrorUnknown, kCMSampleBufferError_InvalidMediaFormat, r->URL);
    if (result > 0 && CMTIME_IS_NUMERIC(r->end) && CMTimeCompare(CMSampleBufferGetDecodeTimeStamp(sample), r->end) >= 0) {
        CFRelease(sample);
        sample = NULL;
    }
    if (!sample)
        r->demuxEnded = YES;
    return sample;
}

@implementation AVAssetReaderTrackOutput

+ (instancetype)assetReaderTrackOutputWithTrack:(AVAssetTrack *)track outputSettings:(NSDictionary<NSString *, id> *)outputSettings
{
    return [[[self alloc] initWithTrack:track outputSettings:outputSettings] autorelease];
}

- (instancetype)initWithTrack:(AVAssetTrack *)track outputSettings:(NSDictionary<NSString *, id> *)outputSettings
{
    if (!track) {
        [self release];
        [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReaderTrackOutput initWithTrack:outputSettings:] invalid parameter not satisfying: track != nil"];
        return nil;
    }
    if (outputSettings && [[track mediaType] isEqualToString:AVMediaTypeVideo]) {
        // The checks macOS makes, with its messages.
        NSString *problem = nil;
        if (outputSettings.count == 0)
            problem = @"Output settings dictionary is empty and valid";
        else if (outputSettings[AVVideoCodecKey])
            problem = @"AVAssetReaderOutput does not currently support compressed output";
        else if (outputSettings[AVVideoScalingModeKey])
            problem = @"AVAssetReaderTrackOutput does not currently support AVVideoScalingModeKey";
        else {
            BOOL recognized = NO;
            for (NSString *key in outputSettings)
                recognized |= isRecognizedVideoKey(key);
            if (!recognized)
                problem = @"Output settings dictionary does not contain any recognized keys";
        }
        if (problem) {
            [self release];
            [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReaderTrackOutput initWithTrack:outputSettings:] %@", problem];
            return nil;
        }
    }

    if ((self = [super init])) {
        _trackOutputPriv = [[AVAssetReaderTrackOutputInternal alloc] init];
        _trackOutputPriv->track = [track retain];
        _trackOutputPriv->outputSettings = [outputSettings copy];
    }
    return self;
}

- (void)dealloc
{
    // Also for an instance whose init raised (bad settings) and never got its state.
    if (_trackOutputPriv)
        reading_free(_trackOutputPriv->reading);
    [_trackOutputPriv release];
    [super dealloc];
}

- (AVAssetTrack *)track { return _trackOutputPriv->track; }
- (NSDictionary<NSString *, id> *)outputSettings { return _trackOutputPriv->outputSettings; }
- (AVMediaType)mediaType { return [_trackOutputPriv->track mediaType]; }

- (NSString *)audioTimePitchAlgorithm { return _trackOutputPriv->audioTimePitchAlgorithm; }

- (void)setAudioTimePitchAlgorithm:(NSString *)algorithm
{
    [_trackOutputPriv->audioTimePitchAlgorithm release];
    _trackOutputPriv->audioTimePitchAlgorithm = [algorithm copy];
}

- (BOOL)_startReadingAsset:(AVAsset *)asset timeRange:(CMTimeRange)timeRange error:(NSError **)outError
{
    AVAssetTrack *track = _trackOutputPriv->track;
    NSDictionary *settings = _trackOutputPriv->outputSettings;
    NSURL *URL = [asset _internal]->URL;

    Reading *r = calloc(1, sizeof(*r));
    if (!r)
        return NO;
    pthread_mutex_init(&r->lock, NULL);
    r->URL = [URL retain];
    r->trackIndex = -1;
    r->start = timeRange.start;
    r->end = CMTIME_IS_NUMERIC(timeRange.duration) ? CMTimeRangeGetEnd(timeRange) : kCMTimeInvalid;
    _trackOutputPriv->reading = r;

    if (![[track mediaType] isEqualToString:AVMediaTypeVideo]) {
        logOnce([NSString stringWithFormat:@"AVAssetReaderTrackOutput: reading %@ tracks is not implemented; the output has no samples",
            [track mediaType]]);
        r->audio = YES;
        return YES;
    }

    logOnce([NSString stringWithFormat:@"AVAssetReaderTrackOutput: reading a video track with output settings %@", oneLine(settings)]);
    r->media = [URL isFileURL] ? AVPEMediaOpen([[URL path] fileSystemRepresentation]) : NULL;
    if (!r->media) {
        if (URL && ![URL isFileURL])
            logOnce([NSString stringWithFormat:@"AVAssetReader: only local files can be read, not %@", URL]);
        *outError = AVAssetReaderMakeError(AVAssetReaderErrorUnknown, -17913, URL);
        return NO;
    }
    for (int i = 0; i < AVPEMediaTrackCount(r->media); i++) {
        if (AVPEMediaTrack(r->media, i)->trackID == [track trackID])
            r->trackIndex = i;
    }
    r->sourceDescription = r->trackIndex >= 0 ? AVPEMediaCopyVideoFormatDescription(r->media, r->trackIndex) : NULL;
    if (!r->sourceDescription) {
        NSLog(@"AVFoundation: AVAssetReaderTrackOutput: track %d of %@ cannot be decoded", [track trackID], URL);
        *outError = AVAssetReaderMakeError(AVAssetReaderErrorDecodeFailed, kVTCouldNotFindVideoDecoderErr, URL);
        return NO;
    }
    if (CMTimeCompare(r->start, kCMTimeZero) > 0)
        AVPEMediaSeekTrack(r->media, r->trackIndex, (int64_t)(CMTimeGetSeconds(r->start) * 1000000.0));

    if (!settings) {
        r->passthrough = YES;
        return YES;
    }

    // The decoder makes buffers of the requested format; the size and anything it cannot make are converted.
    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
    for (NSString *key in settings) {
        if ([key isEqual:(id)kCVPixelBufferWidthKey] || [key isEqual:(id)kCVPixelBufferHeightKey])
            continue;
        if (isRecognizedVideoKey(key) && ![key hasPrefix:@"AVVideo"])
            attributes[key] = settings[key];
        else if (![key hasPrefix:@"AVVideo"])
            logOnce([NSString stringWithFormat:@"AVAssetReaderTrackOutput: the output setting %@ is not supported and ignored", key]);
        else
            logOnce([NSString stringWithFormat:@"AVAssetReaderTrackOutput: the output setting %@ is ignored", key]);
    }
    if (!attributes[(id)kCVPixelBufferIOSurfacePropertiesKey])
        attributes[(id)kCVPixelBufferIOSurfacePropertiesKey] = @{};
    r->bufferAttributes = CFRetain((CFDictionaryRef)attributes);

    id width = settings[(id)kCVPixelBufferWidthKey], height = settings[(id)kCVPixelBufferHeightKey];
    if (width && height) {
        CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(r->sourceDescription);
        if ([width intValue] > 0 && [height intValue] > 0 && ([width intValue] != size.width || [height intValue] != size.height)) {
            r->width = [width intValue];
            r->height = [height intValue];
        }
    } else if (width || height) {
        logOnce(@"AVAssetReaderTrackOutput: a width or height setting without the other is ignored; frames keep their size");
    }

    VTDecompressionOutputCallbackRecord record = { decoded, r };
    OSStatus status = VTDecompressionSessionCreate(kCFAllocatorDefault, r->sourceDescription, NULL,
        (CFDictionaryRef)attributes, &record, &r->session);
    if (status != noErr) {
        // A format the decoder does not make: decode to 4:2:0 and convert.
        OSType format = requestedPixelFormat(settings);
        logOnce([NSString stringWithFormat:@"AVAssetReaderTrackOutput: VideoToolbox does not decode to pixel format 0x%08x (%d); the frames are converted",
            (unsigned)format, (int)status]);
        NSMutableDictionary *decoderAttributes = [[attributes mutableCopy] autorelease];
        decoderAttributes[(id)kCVPixelBufferPixelFormatTypeKey] = @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
        status = VTDecompressionSessionCreate(kCFAllocatorDefault, r->sourceDescription, NULL,
            (CFDictionaryRef)decoderAttributes, &record, &r->session);
        r->transferFormat = format ? format : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    }
    if (status == noErr && (r->transferFormat || r->width))
        status = VTPixelTransferSessionCreate(kCFAllocatorDefault, &r->transfer);
    if (status != noErr) {
        NSLog(@"AVFoundation: AVAssetReaderTrackOutput: cannot decode track %d of %@ with settings %@ (%d)", [track trackID], URL,
            oneLine(settings), (int)status);
        *outError = AVAssetReaderMakeError(AVAssetReaderErrorDecodeFailed, status, URL);
        return NO;
    }
    return YES;
}

- (void)_stopReading
{
    Reading *r = _trackOutputPriv->reading;
    if (!r)
        return;
    pthread_mutex_lock(&r->lock);
    reading_stop(r);
    pthread_mutex_unlock(&r->lock);
}

- (CMSampleBufferRef)copyNextSampleBuffer
{
    Reading *r = _trackOutputPriv->reading;
    if (!r)
        [NSException raise:NSInternalInconsistencyException format:@"%@", kNotStartedReason];

    pthread_mutex_lock(&r->lock);
    if (r->stopped || r->finished) {
        pthread_mutex_unlock(&r->lock);
        return NULL;
    }
    NSError *failure = nil;
    CMSampleBufferRef sample = NULL;
    if (!r->audio)
        sample = r->passthrough ? next_compressed(r, &failure) : next_decoded(r, &failure);
    if (!sample) {
        AVAssetReader *reader = [self _outputInternal]->reader;
        if (failure) {
            NSLog(@"AVFoundation: AVAssetReaderTrackOutput: reading %@ failed: %@", r->URL, failure);
            reading_stop(r);
            [reader _outputDidFail:self error:failure];
        } else {
            r->finished = YES;
            [self _outputInternal]->finished = YES;
            [reader _outputDidFinish:self];
        }
    }
    pthread_mutex_unlock(&r->lock);
    return sample;
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    return [super methodSignatureForSelector: aSelector] ?: DarlingStubMethodSignature(aSelector);
}

- (void)forwardInvocation:(NSInvocation *)anInvocation {
    DarlingStubForwardInvocation(self, anInvocation);
}

+ (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
    return [super methodSignatureForSelector: aSelector] ?: DarlingStubMethodSignature(aSelector);
}

+ (void)forwardInvocation:(NSInvocation *)anInvocation {
    DarlingStubForwardInvocation(self, anInvocation);
}

@end
