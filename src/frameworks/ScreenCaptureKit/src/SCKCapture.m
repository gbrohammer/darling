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

#import "SCKCapture.h"
#import "SCKPortal.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <dlfcn.h>
#include <pthread.h>
#include <mach/mach_time.h>
#include <unistd.h>
#include <libswscale/swscale.h>
#include <libavutil/pixfmt.h>
#import "SCKPipeWire.h"

#pragma mark - Libraries

const struct darling_pipewire *SCKPipeWireLoad(void)
{
	static struct darling_pipewire table;
	static const struct darling_pipewire *result;
	static dispatch_once_t once;

	dispatch_once(&once, ^{
		void *lib = dlopen("/usr/lib/native/libpipewire.dylib", RTLD_NOW | RTLD_LOCAL);
		int (*available)(void) = lib ? (int (*)(void)) dlsym(lib, "darling_pipewire_available") : NULL;
		if (available == NULL || !available()) {
			NSLog(@"ScreenCaptureKit: the host's libpipewire is not available; the screen cannot be captured");
			return;
		}
#define SCK_PIPEWIRE_RESOLVE(name, ret, args) \
		table.name = (ret (*) args) dlsym(lib, "pw_" #name); \
		if (table.name == NULL) { NSLog(@"ScreenCaptureKit: libpipewire lacks pw_%s", #name); return; }
		DARLING_PIPEWIRE_FUNCTIONS(SCK_PIPEWIRE_RESOLVE)
#undef SCK_PIPEWIRE_RESOLVE
		table.init(NULL, NULL);
		result = &table;
	});
	return result;
}

// swscale converts and scales; it is optional on the host and looked up (as AVFoundation's camera frames do).
static struct {
	struct SwsContext *(*getCachedContext)(struct SwsContext *, int, int, enum AVPixelFormat, int, int,
	                                       enum AVPixelFormat, int, SwsFilter *, SwsFilter *, const double *);
	int (*scale)(struct SwsContext *, const uint8_t *const[], const int[], int, int, uint8_t *const[], const int[]);
	void (*freeContext)(struct SwsContext *);
	int (*setColorspaceDetails)(struct SwsContext *, const int[4], int, const int[4], int, int, int, int);
	const int *(*getCoefficients)(int);
} sws;

static BOOL loadSwscale(void)
{
	static BOOL loaded;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		void *lib = dlopen("/usr/lib/native/libswscale.dylib", RTLD_NOW | RTLD_LOCAL);
		int (*available)(void) = lib ? (int (*)(void)) dlsym(lib, "darling_swscale_available") : NULL;
		if (available != NULL && available()) {
			sws.getCachedContext = dlsym(lib, "sws_getCachedContext");
			sws.scale = dlsym(lib, "sws_scale");
			sws.freeContext = dlsym(lib, "sws_freeContext");
			sws.setColorspaceDetails = dlsym(lib, "sws_setColorspaceDetails");
			sws.getCoefficients = dlsym(lib, "sws_getCoefficients");
		}
		loaded = sws.getCachedContext && sws.scale && sws.freeContext && sws.setColorspaceDetails && sws.getCoefficients;
		if (!loaded)
			NSLog(@"ScreenCaptureKit: the host's libswscale is not available; screen frames cannot be converted");
	});
	return loaded;
}

#pragma mark - Placement

static int even(int value)
{
	return value & ~1;
}

CGFloat SCKPlaceContent(int sourceWidth, int sourceHeight, int frameWidth, int frameHeight, BOOL window,
                        BOOL scalesToFit, int *x, int *y, int *width, int *height)
{
	CGFloat scale = 1;
	if (sourceWidth <= 0 || sourceHeight <= 0 || frameWidth <= 0 || frameHeight <= 0) {
		*x = *y = *width = *height = 0;
		return 0;
	}
	BOOL fits = sourceWidth <= frameWidth && sourceHeight <= frameHeight;
	if (!window || scalesToFit || !fits)
		scale = MIN((CGFloat) frameWidth / sourceWidth, (CGFloat) frameHeight / sourceHeight);
	if (window && !scalesToFit && fits)
		scale = 1;
	*width = MAX(2, even((int) (sourceWidth * scale + 0.5)));
	*height = MAX(2, even((int) (sourceHeight * scale + 0.5)));
	*width = MIN(*width, even(frameWidth));
	*height = MIN(*height, even(frameHeight));
	if (window) {
		*x = *y = 0;
	} else {
		*x = even((frameWidth - *width) / 2);
		*y = even((frameHeight - *height) / 2);
	}
	return scale;
}

#pragma mark - Conversion

static BOOL ffmpegFormatForPixelFormat(OSType pixelFormat, enum AVPixelFormat *format, int *fullRange)
{
	switch (pixelFormat) {
	case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: *format = AV_PIX_FMT_NV12; *fullRange = 0; return YES;
	case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: *format = AV_PIX_FMT_NV12; *fullRange = 1; return YES;
	case kCVPixelFormatType_32BGRA: *format = AV_PIX_FMT_BGRA; *fullRange = 1; return YES;
	default: return NO;
	}
}

static BOOL ffmpegFormatForSpaFormat(uint32_t spaFormat, enum AVPixelFormat *format)
{
	switch (spaFormat) {
	case SPA_VIDEO_FORMAT_BGRx: *format = AV_PIX_FMT_BGR0; return YES;
	case SPA_VIDEO_FORMAT_BGRA: *format = AV_PIX_FMT_BGRA; return YES;
	case SPA_VIDEO_FORMAT_RGBx: *format = AV_PIX_FMT_RGB0; return YES;
	case SPA_VIDEO_FORMAT_RGBA: *format = AV_PIX_FMT_RGBA; return YES;
	case SPA_VIDEO_FORMAT_xRGB: *format = AV_PIX_FMT_0RGB; return YES;
	case SPA_VIDEO_FORMAT_xBGR: *format = AV_PIX_FMT_0BGR; return YES;
	case SPA_VIDEO_FORMAT_ARGB: *format = AV_PIX_FMT_ARGB; return YES;
	case SPA_VIDEO_FORMAT_ABGR: *format = AV_PIX_FMT_ABGR; return YES;
	default: return NO;
	}
}

// Fills a buffer with black: what is around the content in a frame.
static void clearPixelBuffer(CVPixelBufferRef buffer, OSType format)
{
	if (format == kCVPixelFormatType_32BGRA) {
		uint8_t *base = CVPixelBufferGetBaseAddress(buffer);
		size_t rows = CVPixelBufferGetHeight(buffer), stride = CVPixelBufferGetBytesPerRow(buffer);
		for (size_t row = 0; row < rows; row++) {
			uint32_t *pixel = (uint32_t *) (base + row * stride);
			for (size_t i = 0; i < CVPixelBufferGetWidth(buffer); i++)
				pixel[i] = 0xff000000; // opaque black (B, G, R, A in memory)
		}
		return;
	}
	BOOL full = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
	memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 0), full ? 0 : 16,
	       CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) * CVPixelBufferGetHeightOfPlane(buffer, 0));
	memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 1), 128,
	       CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * CVPixelBufferGetHeightOfPlane(buffer, 1));
}

#pragma mark - The capture

@implementation SCKCapture {
	SCKPortalSession *_session;
	SCKPortalStream *_portalStream;
	BOOL _window;
	const struct darling_pipewire *pw;
	struct pw_main_loop *_mainLoop;
	struct pw_loop *_loop;
	struct pw_context *_context;
	struct pw_core *_core;
	struct pw_stream *_stream;
	struct spa_hook _streamListener;
	pthread_t _thread;
	volatile BOOL _running;
	NSCondition *_condition;
	enum pw_stream_state _state;   // under _condition
	NSString *_failure;            // under _condition
	// the negotiated format (capture thread)
	uint32_t _spaFormat;
	int _sourceWidth, _sourceHeight;
	// what the frames are converted to (under _settingsLock)
	pthread_mutex_t _settingsLock;
	size_t _width, _height;
	OSType _pixelFormat;
	BOOL _scalesToFit;
	// conversion (capture thread)
	struct SwsContext *_scaler;
	CVPixelBufferPoolRef _pool;
	OSType _poolFormat;
	int _poolWidth, _poolHeight;
	SCKFrameHandler _handler;
	BOOL _streamed;                // reached streaming or paused (capture thread)
	// DARLING_SCREENCAPTUREKIT_DEBUG=1: counts and conversion time, logged every 5 s (capture thread)
	BOOL _debug;
	uint64_t _statsStart, _received, _converted, _convertTicks;
	BOOL _stopReported;
}
@synthesize stopHandler = _stopHandler;

- (instancetype) initWithSession: (SCKPortalSession *) session stream: (SCKPortalStream *) stream window: (BOOL) window
{
	if (!(self = [super init]))
		return nil;
	_session = [session retain];
	_portalStream = [stream retain];
	_window = window;
	_condition = [NSCondition new];
	pthread_mutex_init(&_settingsLock, NULL);
	_pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
	const char *debug = getenv("DARLING_SCREENCAPTUREKIT_DEBUG");
	_debug = debug != NULL && *debug != '0';
	return self;
}

- (void) setWidth: (size_t) width height: (size_t) height pixelFormat: (OSType) pixelFormat scalesToFit: (BOOL) scalesToFit
{
	pthread_mutex_lock(&_settingsLock);
	_width = width;
	_height = height;
	_pixelFormat = pixelFormat ? pixelFormat : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
	_scalesToFit = scalesToFit;
	pthread_mutex_unlock(&_settingsLock);
}

static void streamStateChanged(void *data, enum pw_stream_state old, enum pw_stream_state state, const char *error)
{
	SCKCapture *self = (SCKCapture *) data;
	[self->_condition lock];
	self->_state = state;
	if (state == PW_STREAM_STATE_ERROR) {
		[self->_failure release];
		self->_failure = [[NSString alloc] initWithUTF8String: error ? error : "unknown error"];
		NSLog(@"ScreenCaptureKit: the screen cast stream failed: %@", self->_failure);
	}
	[self->_condition broadcast];
	[self->_condition unlock];

	if (state == PW_STREAM_STATE_STREAMING || state == PW_STREAM_STATE_PAUSED)
		self->_streamed = YES;
	// The source went away after it ran: the desktop stopped sharing (its own "stop" control, or the
	// window closed). Not when this side disconnects, which stops the loop first.
	BOOL ended = self->_streamed && self->_running && !self->_stopReported &&
	             (state == PW_STREAM_STATE_UNCONNECTED || state == PW_STREAM_STATE_ERROR);
	if (ended && self->_stopHandler != nil) {
		self->_stopReported = YES;
		void (^handler)(void) = [self->_stopHandler copy];
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
			handler();
			[handler release];
		});
	}
}

static void streamParamChanged(void *data, uint32_t id, const struct spa_pod *param)
{
	SCKCapture *self = (SCKCapture *) data;
	if (param == NULL || id != SPA_PARAM_Format)
		return;
	uint32_t mediaType, mediaSubtype;
	if (spa_format_parse(param, &mediaType, &mediaSubtype) < 0 || mediaSubtype != SPA_MEDIA_SUBTYPE_raw)
		return;
	struct spa_video_info_raw raw;
	spa_zero(raw);
	if (spa_format_video_raw_parse(param, &raw) < 0)
		return;
	self->_spaFormat = raw.format;
	self->_sourceWidth = (int) raw.size.width;
	self->_sourceHeight = (int) raw.size.height;

	// The frames are mapped into this process: plain or file-descriptor memory, not DMA buffers.
	uint8_t buffer[256];
	struct spa_pod_builder builder = SPA_POD_BUILDER_INIT(buffer, sizeof(buffer));
	const struct spa_pod *params[1];
	params[0] = spa_pod_builder_add_object(&builder, SPA_TYPE_OBJECT_ParamBuffers, SPA_PARAM_Buffers,
		SPA_PARAM_BUFFERS_dataType, SPA_POD_CHOICE_FLAGS_Int((1 << SPA_DATA_MemPtr) | (1 << SPA_DATA_MemFd)));
	self->pw->stream_update_params(self->_stream, params, 1);
}

- (CVPixelBufferRef) newPixelBufferWithFormat: (OSType) format width: (int) width height: (int) height
{
	if (_pool == NULL || _poolFormat != format || _poolWidth != width || _poolHeight != height) {
		if (_pool)
			CVPixelBufferPoolRelease(_pool);
		_pool = NULL;
		NSDictionary *attributes = @{
			(id) kCVPixelBufferPixelFormatTypeKey : @(format),
			(id) kCVPixelBufferWidthKey : @(width),
			(id) kCVPixelBufferHeightKey : @(height),
			(id) kCVPixelBufferIOSurfacePropertiesKey : @{},
		};
		if (CVPixelBufferPoolCreate(kCFAllocatorDefault, NULL, (CFDictionaryRef) attributes, &_pool) != kCVReturnSuccess)
			return NULL;
		_poolFormat = format;
		_poolWidth = width;
		_poolHeight = height;
	}
	CVPixelBufferRef buffer = NULL;
	if (CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, _pool, &buffer) != kCVReturnSuccess)
		return NULL;
	return buffer;
}

- (void) convertData: (const uint8_t *) data size: (size_t) size stride: (int) stride
{
	enum AVPixelFormat sourceFormat, destinationFormat;
	int destinationRange;
	if (!loadSwscale() || !ffmpegFormatForSpaFormat(_spaFormat, &sourceFormat) || _sourceWidth <= 0 || _sourceHeight <= 0)
		return;
	if (stride <= 0)
		stride = _sourceWidth * 4;
	if (size < (size_t) stride * (_sourceHeight - 1) + (size_t) _sourceWidth * 4)
		return;

	pthread_mutex_lock(&_settingsLock);
	int frameWidth = _width ? (int) _width : _sourceWidth, frameHeight = _height ? (int) _height : _sourceHeight;
	OSType pixelFormat = _pixelFormat;
	BOOL scalesToFit = _scalesToFit;
	pthread_mutex_unlock(&_settingsLock);
	if (!ffmpegFormatForPixelFormat(pixelFormat, &destinationFormat, &destinationRange)) {
		pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
		ffmpegFormatForPixelFormat(pixelFormat, &destinationFormat, &destinationRange);
	}

	int x, y, width, height;
	CGFloat scale = SCKPlaceContent(_sourceWidth, _sourceHeight, frameWidth, frameHeight, _window, scalesToFit,
	                                &x, &y, &width, &height);
	if (width <= 0 || height <= 0)
		return;
	_scaler = sws.getCachedContext(_scaler, _sourceWidth, _sourceHeight, sourceFormat, width, height, destinationFormat,
	                               SWS_BILINEAR, NULL, NULL, NULL);
	if (_scaler == NULL)
		return;
	// The screen is sRGB; its Y'CbCr is BT.709, as the frames of macOS say (their YCbCrMatrix attachment).
	const int *coefficients = sws.getCoefficients(SWS_CS_ITU709);
	sws.setColorspaceDetails(_scaler, coefficients, 1, coefficients, destinationRange, 0, 1 << 16, 1 << 16);

	CVPixelBufferRef buffer = [self newPixelBufferWithFormat: pixelFormat width: frameWidth height: frameHeight];
	if (buffer == NULL)
		return;
	CVPixelBufferLockBaseAddress(buffer, 0);
	if (x != 0 || y != 0 || width != frameWidth || height != frameHeight)
		clearPixelBuffer(buffer, pixelFormat);
	uint8_t *destination[4] = {NULL};
	int destinationStrides[4] = {0};
	if (CVPixelBufferIsPlanar(buffer)) {
		// NV12: the chroma plane has a row per two luma rows, and two bytes per two luma pixels
		destinationStrides[0] = (int) CVPixelBufferGetBytesPerRowOfPlane(buffer, 0);
		destinationStrides[1] = (int) CVPixelBufferGetBytesPerRowOfPlane(buffer, 1);
		destination[0] = (uint8_t *) CVPixelBufferGetBaseAddressOfPlane(buffer, 0) + (size_t) y * destinationStrides[0] + x;
		destination[1] = (uint8_t *) CVPixelBufferGetBaseAddressOfPlane(buffer, 1) + (size_t) (y / 2) * destinationStrides[1] + x;
	} else {
		destinationStrides[0] = (int) CVPixelBufferGetBytesPerRow(buffer);
		destination[0] = (uint8_t *) CVPixelBufferGetBaseAddress(buffer) + (size_t) y * destinationStrides[0] + (size_t) x * 4;
	}
	const uint8_t *planes[4] = { data, NULL, NULL, NULL };
	int strides[4] = { stride, 0, 0, 0 };
	int rows = sws.scale(_scaler, planes, strides, 0, _sourceHeight, destination, destinationStrides);
	CVPixelBufferUnlockBaseAddress(buffer, 0);
	if (rows <= 0) {
		CVPixelBufferRelease(buffer);
		return;
	}
	CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2,
	                      kCVAttachmentMode_ShouldPropagate);
	CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2,
	                      kCVAttachmentMode_ShouldPropagate);
	if (pixelFormat != kCVPixelFormatType_32BGRA)
		CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2,
		                      kCVAttachmentMode_ShouldPropagate);
	if (_handler)
		_handler(buffer, CGRectMake(x, y, width, height), scale, _sourceWidth, _sourceHeight);
	CVPixelBufferRelease(buffer);
}

- (void) logStats
{
	uint64_t now = mach_absolute_time();
	if (_statsStart == 0) {
		_statsStart = now;
		return;
	}
	mach_timebase_info_data_t timebase;
	mach_timebase_info(&timebase);
	double seconds = (double) (now - _statsStart) * timebase.numer / timebase.denom / 1e9;
	if (seconds < 5)
		return;
	double convertMs = _converted ? (double) _convertTicks * timebase.numer / timebase.denom / 1e6 / _converted : 0;
	pthread_mutex_lock(&_settingsLock);
	size_t width = _width, height = _height;
	OSType format = _pixelFormat;
	pthread_mutex_unlock(&_settingsLock);
	NSLog(@"ScreenCaptureKit: %.1f buffers/s from the desktop, %.1f frames/s converted (%.1f ms each), %dx%d -> %zux%zu '%c%c%c%c'",
	      _received / seconds, _converted / seconds, convertMs, _sourceWidth, _sourceHeight, width, height,
	      (char) (format >> 24), (char) (format >> 16), (char) (format >> 8), (char) format);
	_statsStart = now;
	_received = _converted = _convertTicks = 0;
}

static void streamProcess(void *data)
{
	SCKCapture *self = (SCKCapture *) data;
	const struct darling_pipewire *pw = self->pw;
	// Only the newest frame counts: older ones queued behind it are given back unread.
	struct pw_buffer *buffer = NULL, *next;
	while ((next = pw->stream_dequeue_buffer(self->_stream)) != NULL) {
		if (buffer != NULL)
			pw->stream_queue_buffer(self->_stream, buffer);
		buffer = next;
	}
	if (buffer == NULL)
		return;
	self->_received++;
	if (self->_debug)
		[self logStats];
	struct spa_data *d = &buffer->buffer->datas[0];
	// A buffer without picture data (a cursor move sent as metadata, or a corrupted frame) has nothing to show.
	struct spa_meta_header *header = spa_buffer_find_meta_data(buffer->buffer, SPA_META_Header, sizeof(*header));
	BOOL corrupted = header != NULL && (header->flags & SPA_META_HEADER_FLAG_CORRUPTED);
	if (!corrupted && d->data != NULL && d->chunk != NULL && d->chunk->size > 0) {
		uint32_t offset = MIN(d->chunk->offset, d->maxsize);
		uint32_t size = MIN(d->chunk->size, d->maxsize - offset);
		uint64_t start = mach_absolute_time();
		@autoreleasepool {
			[self convertData: (const uint8_t *) d->data + offset size: size stride: d->chunk->stride];
		}
		self->_converted++;
		self->_convertTicks += mach_absolute_time() - start;
	}
	pw->stream_queue_buffer(self->_stream, buffer);
}

static const struct pw_stream_events streamEvents = {
	PW_VERSION_STREAM_EVENTS,
	.state_changed = streamStateChanged,
	.param_changed = streamParamChanged,
	.process = streamProcess,
};

static void *captureThread(void *arg)
{
	SCKCapture *self = (SCKCapture *) arg;
	pthread_setname_np("ScreenCaptureKit (PipeWire)");
	pw_loop_enter(self->_loop);
	while (self->_running)
		pw_loop_iterate(self->_loop, 100);
	pw_loop_leave(self->_loop);
	return NULL;
}

- (BOOL) startWithHandler: (SCKFrameHandler) handler error: (NSError **) error
{
	NSError *failed = SCKError(SCStreamErrorFailedToStart, @"The screen cast stream could not be started");
	pw = SCKPipeWireLoad();
	int descriptor = pw ? [_session copyPipeWireDescriptor] : -1;
	if (descriptor < 0) {
		if (error)
			*error = failed;
		return NO;
	}
	_handler = [handler copy];
	_mainLoop = pw->main_loop_new(NULL);
	_loop = _mainLoop ? pw->main_loop_get_loop(_mainLoop) : NULL;
	_context = _loop ? pw->context_new(_loop, NULL, 0) : NULL;
	// the core owns the descriptor from here on
	_core = _context ? pw->context_connect_fd(_context, descriptor, NULL, 0) : NULL;
	if (_core == NULL) {
		if (_context == NULL)
			close(descriptor);
		NSLog(@"ScreenCaptureKit: cannot connect to the screen cast's PipeWire remote");
		[self stop];
		if (error)
			*error = failed;
		return NO;
	}
	_stream = pw->stream_new(_core, "Darling ScreenCaptureKit",
	                         pw->properties_new(PW_KEY_MEDIA_TYPE, "Video", PW_KEY_MEDIA_CATEGORY, "Capture",
	                                            PW_KEY_MEDIA_ROLE, "Screen", NULL));
	spa_zero(_streamListener);
	pw->stream_add_listener(_stream, &_streamListener, &streamEvents, self);

	// Packed RGB in any of the orders a compositor uses, any size and rate: what the portal offers decides.
	uint8_t buffer[1024];
	struct spa_pod_builder builder = SPA_POD_BUILDER_INIT(buffer, sizeof(buffer));
	struct spa_rectangle defaultSize = SPA_RECTANGLE(1920, 1080), minSize = SPA_RECTANGLE(1, 1), maxSize = SPA_RECTANGLE(16384, 16384);
	struct spa_fraction defaultRate = SPA_FRACTION(30, 1), minRate = SPA_FRACTION(0, 1), maxRate = SPA_FRACTION(1000, 1);
	const struct spa_pod *params[1];
	params[0] = spa_pod_builder_add_object(&builder, SPA_TYPE_OBJECT_Format, SPA_PARAM_EnumFormat,
		SPA_FORMAT_mediaType, SPA_POD_Id(SPA_MEDIA_TYPE_video),
		SPA_FORMAT_mediaSubtype, SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
		SPA_FORMAT_VIDEO_format, SPA_POD_CHOICE_ENUM_Id(9, SPA_VIDEO_FORMAT_BGRx, SPA_VIDEO_FORMAT_BGRx, SPA_VIDEO_FORMAT_BGRA,
		                                                SPA_VIDEO_FORMAT_RGBx, SPA_VIDEO_FORMAT_RGBA, SPA_VIDEO_FORMAT_xRGB,
		                                                SPA_VIDEO_FORMAT_xBGR, SPA_VIDEO_FORMAT_ARGB, SPA_VIDEO_FORMAT_ABGR),
		SPA_FORMAT_VIDEO_size, SPA_POD_CHOICE_RANGE_Rectangle(&defaultSize, &minSize, &maxSize),
		SPA_FORMAT_VIDEO_framerate, SPA_POD_CHOICE_RANGE_Fraction(&defaultRate, &minRate, &maxRate));
	int res = pw->stream_connect(_stream, PW_DIRECTION_INPUT, _portalStream.nodeID,
	                             PW_STREAM_FLAG_AUTOCONNECT | PW_STREAM_FLAG_MAP_BUFFERS, params, 1);
	if (res < 0) {
		NSLog(@"ScreenCaptureKit: cannot connect to the screen cast stream (node %u): %d", _portalStream.nodeID, res);
		[self stop];
		if (error)
			*error = failed;
		return NO;
	}

	_running = YES;
	pthread_create(&_thread, NULL, captureThread, self);

	// Started once the stream negotiated a format and runs (paused counts: the compositor sends frames on change).
	[_condition lock];
	NSDate *limit = [NSDate dateWithTimeIntervalSinceNow: 10];
	while (_state != PW_STREAM_STATE_STREAMING && _state != PW_STREAM_STATE_PAUSED && _state != PW_STREAM_STATE_ERROR &&
	       [_condition waitUntilDate: limit])
		;
	BOOL started = _state == PW_STREAM_STATE_STREAMING || _state == PW_STREAM_STATE_PAUSED;
	[_condition unlock];
	if (!started) {
		NSLog(@"ScreenCaptureKit: the screen cast stream did not start");
		[self stop];
		if (error)
			*error = failed;
		return NO;
	}
	return YES;
}

- (void) stop
{
	if (_running) {
		_running = NO;
		pthread_join(_thread, NULL);
	}
	if (_stream != NULL) {
		pw->stream_disconnect(_stream);
		pw->stream_destroy(_stream);
		_stream = NULL;
	}
	if (_core != NULL) {
		pw->core_disconnect(_core);
		_core = NULL;
	}
	if (_context != NULL) {
		pw->context_destroy(_context);
		_context = NULL;
	}
	if (_mainLoop != NULL) {
		pw->main_loop_destroy(_mainLoop);
		_mainLoop = NULL;
		_loop = NULL;
	}
	if (_scaler != NULL) {
		sws.freeContext(_scaler);
		_scaler = NULL;
	}
	if (_pool != NULL) {
		CVPixelBufferPoolRelease(_pool);
		_pool = NULL;
	}
	[_handler release];
	_handler = nil;
	[_stopHandler release];
	_stopHandler = nil;
}

- (void) dealloc
{
	[self stop];
	[_session release];
	[_portalStream release];
	[_condition release];
	[_failure release];
	pthread_mutex_destroy(&_settingsLock);
	[super dealloc];
}

@end
