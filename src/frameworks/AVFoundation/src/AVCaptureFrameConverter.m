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

#import "AVCaptureFrameConverter.h"
#include <dlfcn.h>
#include <libavcodec/avcodec.h>
#include <libswscale/swscale.h>

// The video formats of SPA (spa/param/video/raw.h) the backend hands over.
enum { SPA_I420 = 2, SPA_YUY2 = 4, SPA_UYVY = 5, SPA_NV12 = 23 };

// FFmpeg is optional on the host (see CoreAudio/FFmpegAvailability.h): avcodec is linked through its
// wrapper and checked, swscale is looked up.
extern int darling_avcodec_available(void);
extern int darling_avutil_available(void);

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
			NSLog(@"AVFoundation: the host's libswscale is not available; camera frames cannot be converted");
	});
	return loaded;
}

// The FFmpeg layout of a pixel format, and whether its luma uses the full range.
static BOOL ffmpegFormatForPixelFormat(OSType pixelFormat, enum AVPixelFormat *format, int *fullRange)
{
	switch (pixelFormat) {
	case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: *format = AV_PIX_FMT_NV12; *fullRange = 0; return YES;
	case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: *format = AV_PIX_FMT_NV12; *fullRange = 1; return YES;
	case kCVPixelFormatType_422YpCbCr8: *format = AV_PIX_FMT_UYVY422; *fullRange = 0; return YES;
	case kCVPixelFormatType_422YpCbCr8_yuvs: *format = AV_PIX_FMT_YUYV422; *fullRange = 0; return YES;
	case kCVPixelFormatType_420YpCbCr8Planar: *format = AV_PIX_FMT_YUV420P; *fullRange = 0; return YES;
	case kCVPixelFormatType_32BGRA: *format = AV_PIX_FMT_BGRA; *fullRange = 1; return YES;
	case kCVPixelFormatType_32ARGB: *format = AV_PIX_FMT_ARGB; *fullRange = 1; return YES;
	default: return NO;
	}
}

// The JPEG ("J") formats are the plain ones with full-range luma.
static enum AVPixelFormat withoutJPEGRange(enum AVPixelFormat format, int *fullRange)
{
	switch (format) {
	case AV_PIX_FMT_YUVJ420P: *fullRange = 1; return AV_PIX_FMT_YUV420P;
	case AV_PIX_FMT_YUVJ422P: *fullRange = 1; return AV_PIX_FMT_YUV422P;
	case AV_PIX_FMT_YUVJ444P: *fullRange = 1; return AV_PIX_FMT_YUV444P;
	case AV_PIX_FMT_YUVJ440P: *fullRange = 1; return AV_PIX_FMT_YUV440P;
	default: return format;
	}
}

@implementation AVCaptureFrameConverter {
	AVCodecContext *_decoder;
	AVPacket *_packet;
	AVFrame *_frame;
	struct SwsContext *_scaler;
	CVPixelBufferPoolRef _pool;
	OSType _poolFormat;
	int _poolWidth, _poolHeight;
}

+ (NSArray<NSNumber *> *) availablePixelFormats {
	return @[
		@(kCVPixelFormatType_422YpCbCr8), @(kCVPixelFormatType_422YpCbCr8_yuvs),
		@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
		@(kCVPixelFormatType_32ARGB), @(kCVPixelFormatType_32BGRA),
	];
}

- (void) dealloc {
	if (_decoder)
		avcodec_free_context(&_decoder);
	if (_packet)
		av_packet_free(&_packet);
	if (_frame)
		av_frame_free(&_frame);
	if (_scaler)
		sws.freeContext(_scaler);
	if (_pool)
		CVPixelBufferPoolRelease(_pool);
	[super dealloc];
}

- (BOOL) decodePicture: (const uint8_t *) data size: (size_t) size {
	if (!darling_avcodec_available() || !darling_avutil_available())
		return NO;
	if (_decoder == NULL) {
		const AVCodec *codec = avcodec_find_decoder(AV_CODEC_ID_MJPEG);
		_decoder = codec ? avcodec_alloc_context3(codec) : NULL;
		if (_decoder == NULL)
			return NO;
		_decoder->thread_count = 1;
		if (avcodec_open2(_decoder, codec, NULL) < 0) {
			avcodec_free_context(&_decoder);
			return NO;
		}
		_packet = av_packet_alloc();
		_frame = av_frame_alloc();
	}
	_packet->data = (uint8_t *) data;
	_packet->size = (int) size;
	if (avcodec_send_packet(_decoder, _packet) < 0)
		return NO;
	return avcodec_receive_frame(_decoder, _frame) == 0;
}

- (CVPixelBufferRef) newPixelBufferWithFormat: (OSType) format width: (int) width height: (int) height {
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

- (CVPixelBufferRef) copyPixelBufferFromData: (const uint8_t *) data
                                        size: (size_t) size
                                      stride: (int) stride
                                        mjpg: (BOOL) mjpg
                                   rawFormat: (uint32_t) rawFormat
                                       width: (int) width
                                      height: (int) height
                                 pixelFormat: (OSType) pixelFormat
                                 outputWidth: (int) outputWidth
                                outputHeight: (int) outputHeight {
	if (!loadSwscale())
		return NULL;
	if (pixelFormat == 0)
		pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
	enum AVPixelFormat destinationFormat;
	int destinationRange;
	if (!ffmpegFormatForPixelFormat(pixelFormat, &destinationFormat, &destinationRange))
		return NULL;

	const uint8_t *planes[4] = {NULL};
	int strides[4] = {0};
	enum AVPixelFormat sourceFormat;
	int sourceRange = 0;
	if (mjpg) {
		if (![self decodePicture: data size: size])
			return NULL;
		width = _frame->width;
		height = _frame->height;
		for (int i = 0; i < 4; i++) {
			planes[i] = _frame->data[i];
			strides[i] = _frame->linesize[i];
		}
		sourceRange = _frame->color_range == AVCOL_RANGE_JPEG;
		sourceFormat = withoutJPEGRange((enum AVPixelFormat) _frame->format, &sourceRange);
	} else {
		planes[0] = data;
		switch (rawFormat) {
		case SPA_YUY2:
			sourceFormat = AV_PIX_FMT_YUYV422;
			strides[0] = stride > 0 ? stride : width * 2;
			break;
		case SPA_UYVY:
			sourceFormat = AV_PIX_FMT_UYVY422;
			strides[0] = stride > 0 ? stride : width * 2;
			break;
		case SPA_NV12:
			sourceFormat = AV_PIX_FMT_NV12;
			strides[0] = strides[1] = stride > 0 ? stride : width;
			planes[1] = data + (size_t) strides[0] * height;
			break;
		case SPA_I420:
			sourceFormat = AV_PIX_FMT_YUV420P;
			strides[0] = stride > 0 ? stride : width;
			strides[1] = strides[2] = strides[0] / 2;
			planes[1] = data + (size_t) strides[0] * height;
			planes[2] = planes[1] + (size_t) strides[1] * ((height + 1) / 2);
			break;
		default:
			return NULL;
		}
		// The frame must hold what its format says.
		size_t needed = (size_t) strides[0] * height + (planes[1] ? (size_t) (strides[1] + strides[2]) * ((height + 1) / 2) : 0);
		if (size < needed)
			return NULL;
	}
	if (outputWidth <= 0 || outputHeight <= 0) {
		outputWidth = width;
		outputHeight = height;
	}

	_scaler = sws.getCachedContext(_scaler, width, height, sourceFormat, outputWidth, outputHeight, destinationFormat,
	                               SWS_BILINEAR, NULL, NULL, NULL);
	if (_scaler == NULL)
		return NULL;
	const int *coefficients = sws.getCoefficients(SWS_CS_ITU601);
	sws.setColorspaceDetails(_scaler, coefficients, sourceRange, coefficients, destinationRange, 0, 1 << 16, 1 << 16);

	CVPixelBufferRef buffer = [self newPixelBufferWithFormat: pixelFormat width: outputWidth height: outputHeight];
	if (buffer == NULL)
		return NULL;
	CVPixelBufferLockBaseAddress(buffer, 0);
	uint8_t *destination[4] = {NULL};
	int destinationStrides[4] = {0};
	if (CVPixelBufferIsPlanar(buffer)) {
		size_t count = CVPixelBufferGetPlaneCount(buffer);
		for (size_t i = 0; i < count && i < 4; i++) {
			destination[i] = CVPixelBufferGetBaseAddressOfPlane(buffer, i);
			destinationStrides[i] = (int) CVPixelBufferGetBytesPerRowOfPlane(buffer, i);
		}
	} else {
		destination[0] = CVPixelBufferGetBaseAddress(buffer);
		destinationStrides[0] = (int) CVPixelBufferGetBytesPerRow(buffer);
	}
	int rows = sws.scale(_scaler, planes, strides, 0, height, destination, destinationStrides);
	CVPixelBufferUnlockBaseAddress(buffer, 0);
	if (rows <= 0) {
		CVPixelBufferRelease(buffer);
		return NULL;
	}
	// The color space travels with the frame, as with a camera on macOS, where video conferencing apps read it
	// before converting the frame: Rec. 709 primaries and transfer function, and for Y'CbCr the matrix the
	// pixels are in, which is the camera's own BT.601 (converted with it above).
	CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2,
	                      kCVAttachmentMode_ShouldPropagate);
	CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2,
	                      kCVAttachmentMode_ShouldPropagate);
	if (pixelFormat != kCVPixelFormatType_32BGRA && pixelFormat != kCVPixelFormatType_32ARGB)
		CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_601_4,
		                      kCVAttachmentMode_ShouldPropagate);
	return buffer;
}

@end
