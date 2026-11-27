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

// VTPixelTransferSession: copies the image of one pixel buffer into another, converting the pixel
// format and scaling to the destination's size. The conversion is the host's libswscale (FFmpeg), reached
// through Darling's optional wrapper of it (/usr/lib/native/libswscale.dylib); without it, sessions can
// still be created but transfers between different formats or sizes fail with
// kVTPixelTransferNotSupportedErr.
//
// What macOS 27 does, and this follows (tests/src/videotoolbox_pixel_transfer.c):
// - A Y'CbCr source without a kCVImageBufferYCbCrMatrixKey attachment is read as ITU-R BT.601, whatever
//   its size.
// - An RGB destination filled from an opaque source gets kCVImageBufferAlphaChannelIsOpaque.
// - A Y'CbCr destination gets a matrix attachment only when DestinationYCbCrMatrix is set, which also
//   converts the pixels; the other Destination* color properties are kept but not attached.
// - Unknown properties are refused with kVTPropertyNotSupportedErr.
// Of the scaling modes, Normal (stretch to the destination) and Letterbox (fit, keep the aspect ratio,
// black bars) are done; CropSourceToCleanAperture and Trim scale like Normal.

#include <VideoToolbox/VideoToolbox.h>
#include "VTPixelTransferInternal.h"
#include <CoreFoundation/CoreFoundation.h>
#include <CoreFoundation/CFRuntime.h>
#include <CoreVideo/CoreVideo.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <dlfcn.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <libavutil/pixfmt.h>
#include <libswscale/swscale.h>

#pragma mark - libswscale

static struct {
	struct SwsContext *(*getCachedContext)(struct SwsContext *, int, int, enum AVPixelFormat, int, int,
	                                       enum AVPixelFormat, int, SwsFilter *, SwsFilter *, const double *);
	int (*scale)(struct SwsContext *, const uint8_t *const[], const int[], int, int, uint8_t *const[], const int[]);
	void (*freeContext)(struct SwsContext *);
	int (*setColorspaceDetails)(struct SwsContext *, const int[4], int, const int[4], int, int, int, int);
	const int *(*getCoefficients)(int);
} sws;

static bool load_swscale(void)
{
	static bool loaded;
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
			fprintf(stderr, "VideoToolbox: the host's libswscale is not available; pixel buffers cannot be converted or scaled\n");
	});
	return loaded;
}

#pragma mark - Pixel formats

typedef struct {
	OSType cvFormat;
	enum AVPixelFormat avFormat;
	bool yuv;
	bool fullRange;   // luma range of a Y'CbCr format
	bool hasAlpha;
	int chromaShiftX; // log2 of the horizontal and vertical chroma subsampling
	int chromaShiftY;
} PixelFormatInfo;

static const PixelFormatInfo pixel_formats[] = {
	{ kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, AV_PIX_FMT_NV12,    true,  false, false, 1, 1 },
	{ kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,  AV_PIX_FMT_NV12,    true,  true,  false, 1, 1 },
	{ kCVPixelFormatType_420YpCbCr8Planar,             AV_PIX_FMT_YUV420P, true,  false, false, 1, 1 },
	{ kCVPixelFormatType_420YpCbCr8PlanarFullRange,    AV_PIX_FMT_YUV420P, true,  true,  false, 1, 1 },
	{ kCVPixelFormatType_422YpCbCr8,                   AV_PIX_FMT_UYVY422, true,  false, false, 1, 0 },
	{ kCVPixelFormatType_422YpCbCr8_yuvs,              AV_PIX_FMT_YUYV422, true,  false, false, 1, 0 },
	{ kCVPixelFormatType_32BGRA,                       AV_PIX_FMT_BGRA,    false, true,  true,  0, 0 },
	{ kCVPixelFormatType_32ARGB,                       AV_PIX_FMT_ARGB,    false, true,  true,  0, 0 },
	{ kCVPixelFormatType_32RGBA,                       AV_PIX_FMT_RGBA,    false, true,  true,  0, 0 },
	{ kCVPixelFormatType_32ABGR,                       AV_PIX_FMT_ABGR,    false, true,  true,  0, 0 },
	{ kCVPixelFormatType_24RGB,                        AV_PIX_FMT_RGB24,   false, true,  false, 0, 0 },
	{ kCVPixelFormatType_24BGR,                        AV_PIX_FMT_BGR24,   false, true,  false, 0, 0 },
};

static const PixelFormatInfo *pixel_format_info(OSType format)
{
	for (size_t i = 0; i < sizeof(pixel_formats) / sizeof(pixel_formats[0]); i++) {
		if (pixel_formats[i].cvFormat == format)
			return &pixel_formats[i];
	}
	return NULL;
}

// The swscale color space of a kCVImageBufferYCbCrMatrix value; BT.601 when there is none (as macOS).
static int sws_colorspace_for_matrix(CFTypeRef matrix)
{
	if (matrix != NULL && CFGetTypeID(matrix) == CFStringGetTypeID()) {
		if (CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2))
			return SWS_CS_ITU709;
		if (CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_2020))
			return SWS_CS_BT2020;
		if (CFEqual(matrix, kCVImageBufferYCbCrMatrix_SMPTE_240M_1995))
			return SWS_CS_SMPTE240M;
	}
	return SWS_CS_ITU601;
}

#pragma mark - The session

struct OpaqueVTPixelTransferSession {
	CFRuntimeBase base;
	pthread_mutex_t lock;
	bool invalidated;
	CFMutableDictionaryRef properties;
	struct SwsContext *scaler;
};

static void VTPixelTransferSessionFinalize(CFTypeRef cf)
{
	struct OpaqueVTPixelTransferSession *session = (struct OpaqueVTPixelTransferSession *) cf;
	if (session->scaler != NULL)
		sws.freeContext(session->scaler);
	if (session->properties != NULL)
		CFRelease(session->properties);
	pthread_mutex_destroy(&session->lock);
}

static const CFRuntimeClass VTPixelTransferSessionClass = {
	.version = 0,
	.className = "VTPixelTransferSession",
	.finalize = VTPixelTransferSessionFinalize,
};

CFTypeID VTPixelTransferSessionGetTypeID(void)
{
	static CFTypeID typeID = _kCFRuntimeNotATypeID;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		typeID = _CFRuntimeRegisterClass(&VTPixelTransferSessionClass);
	});
	return typeID;
}

OSStatus VTPixelTransferSessionCreate(CFAllocatorRef allocator, VTPixelTransferSessionRef *pixelTransferSessionOut)
{
	if (pixelTransferSessionOut == NULL)
		return kVTParameterErr;
	*pixelTransferSessionOut = NULL;
	struct OpaqueVTPixelTransferSession *session = (struct OpaqueVTPixelTransferSession *) _CFRuntimeCreateInstance(
		allocator, VTPixelTransferSessionGetTypeID(),
		sizeof(struct OpaqueVTPixelTransferSession) - sizeof(CFRuntimeBase), NULL);
	if (session == NULL)
		return kVTAllocationFailedErr;
	pthread_mutex_init(&session->lock, NULL);
	session->invalidated = false;
	session->scaler = NULL;
	session->properties = CFDictionaryCreateMutable(allocator, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	*pixelTransferSessionOut = session;
	return noErr;
}

void VTPixelTransferSessionInvalidate(VTPixelTransferSessionRef session)
{
	if (session == NULL || CFGetTypeID(session) != VTPixelTransferSessionGetTypeID())
		return;
	pthread_mutex_lock(&session->lock);
	session->invalidated = true;
	if (session->scaler != NULL) {
		sws.freeContext(session->scaler);
		session->scaler = NULL;
	}
	pthread_mutex_unlock(&session->lock);
}

#pragma mark - Properties

static bool is_known_property(CFStringRef key)
{
	const CFStringRef known[] = {
		kVTPixelTransferPropertyKey_ScalingMode,
		kVTPixelTransferPropertyKey_DestinationCleanAperture,
		kVTPixelTransferPropertyKey_DestinationPixelAspectRatio,
		kVTPixelTransferPropertyKey_DownsamplingMode,
		kVTPixelTransferPropertyKey_DestinationColorPrimaries,
		kVTPixelTransferPropertyKey_DestinationTransferFunction,
		kVTPixelTransferPropertyKey_DestinationICCProfile,
		kVTPixelTransferPropertyKey_DestinationYCbCrMatrix,
		kVTPixelTransferPropertyKey_RealTime,
	};
	for (size_t i = 0; i < sizeof(known) / sizeof(known[0]); i++) {
		if (CFEqual(key, known[i]))
			return true;
	}
	return false;
}

OSStatus VTPixelTransferSessionSetPropertyInternal(VTSessionRef ref, CFStringRef key, CFTypeRef value)
{
	VTPixelTransferSessionRef session = (VTPixelTransferSessionRef) ref;
	if (!is_known_property(key))
		return kVTPropertyNotSupportedErr;
	pthread_mutex_lock(&session->lock);
	OSStatus status = noErr;
	if (session->invalidated)
		status = kVTInvalidSessionErr;
	else if (value == NULL)
		CFDictionaryRemoveValue(session->properties, key);
	else
		CFDictionarySetValue(session->properties, key, value);
	pthread_mutex_unlock(&session->lock);
	return status;
}

OSStatus VTPixelTransferSessionSetPropertiesInternal(VTSessionRef ref, CFDictionaryRef dictionary)
{
	CFIndex count = CFDictionaryGetCount(dictionary);
	const void *keys[count > 0 ? count : 1];
	const void *values[count > 0 ? count : 1];
	CFDictionaryGetKeysAndValues(dictionary, keys, values);
	for (CFIndex i = 0; i < count; i++) {
		OSStatus status = VTPixelTransferSessionSetPropertyInternal(ref, (CFStringRef) keys[i], values[i]);
		if (status != noErr)
			return status;
	}
	return noErr;
}

OSStatus VTPixelTransferSessionCopyPropertyInternal(VTSessionRef ref, CFStringRef key, CFAllocatorRef allocator, void *valueOut)
{
	VTPixelTransferSessionRef session = (VTPixelTransferSessionRef) ref;
	(void) allocator;
	if (!is_known_property(key))
		return kVTPropertyNotSupportedErr;
	pthread_mutex_lock(&session->lock);
	CFTypeRef value = CFDictionaryGetValue(session->properties, key);
	if (value == NULL && CFEqual(key, kVTPixelTransferPropertyKey_ScalingMode))
		value = kVTScalingMode_Normal;
	if (value == NULL && CFEqual(key, kVTPixelTransferPropertyKey_RealTime))
		value = kCFBooleanFalse;
	*(CFTypeRef *) valueOut = value ? CFRetain(value) : NULL;
	pthread_mutex_unlock(&session->lock);
	return noErr;
}

OSStatus VTPixelTransferSessionCopySupportedPropertyDictionaryInternal(VTSessionRef ref, CFDictionaryRef *dictionaryOut)
{
	(void) ref;
	const CFStringRef keys[] = {
		kVTPixelTransferPropertyKey_ScalingMode,
		kVTPixelTransferPropertyKey_DestinationCleanAperture,
		kVTPixelTransferPropertyKey_DestinationPixelAspectRatio,
		kVTPixelTransferPropertyKey_DownsamplingMode,
		kVTPixelTransferPropertyKey_DestinationColorPrimaries,
		kVTPixelTransferPropertyKey_DestinationTransferFunction,
		kVTPixelTransferPropertyKey_DestinationICCProfile,
		kVTPixelTransferPropertyKey_DestinationYCbCrMatrix,
		kVTPixelTransferPropertyKey_RealTime,
	};
	const size_t count = sizeof(keys) / sizeof(keys[0]);
	CFMutableDictionaryRef result = CFDictionaryCreateMutable(NULL, count, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	for (size_t i = 0; i < count; i++) {
		CFDictionaryRef empty = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
		CFDictionarySetValue(result, keys[i], empty);
		CFRelease(empty);
	}
	*dictionaryOut = result;
	return noErr;
}

#pragma mark - Transfers

typedef struct {
	uint8_t *planes[4];
	int strides[4];
} Picture;

static void picture_of_buffer(CVPixelBufferRef buffer, Picture *picture)
{
	memset(picture, 0, sizeof(*picture));
	if (CVPixelBufferIsPlanar(buffer)) {
		size_t count = CVPixelBufferGetPlaneCount(buffer);
		for (size_t i = 0; i < count && i < 4; i++) {
			picture->planes[i] = CVPixelBufferGetBaseAddressOfPlane(buffer, i);
			picture->strides[i] = (int) CVPixelBufferGetBytesPerRowOfPlane(buffer, i);
		}
	} else {
		picture->planes[0] = CVPixelBufferGetBaseAddress(buffer);
		picture->strides[0] = (int) CVPixelBufferGetBytesPerRow(buffer);
	}
}

// Same format and size: the rows are copied as they are.
static void copy_rows(CVPixelBufferRef source, CVPixelBufferRef destination)
{
	Picture from, to;
	picture_of_buffer(source, &from);
	picture_of_buffer(destination, &to);
	bool planar = CVPixelBufferIsPlanar(source);
	size_t count = planar ? CVPixelBufferGetPlaneCount(source) : 1;
	for (size_t i = 0; i < count && i < 4; i++) {
		size_t rows = planar ? CVPixelBufferGetHeightOfPlane(source, i) : CVPixelBufferGetHeight(source);
		size_t bytes = from.strides[i] < to.strides[i] ? from.strides[i] : to.strides[i];
		for (size_t row = 0; row < rows; row++)
			memcpy(to.planes[i] + row * to.strides[i], from.planes[i] + row * from.strides[i], bytes);
	}
}

// Paints the whole destination black (opaque), for the bars of Letterbox.
static void fill_black(CVPixelBufferRef buffer, const PixelFormatInfo *info)
{
	Picture picture;
	picture_of_buffer(buffer, &picture);
	size_t width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer);
	uint8_t luma = info->fullRange ? 0 : 16;
	size_t chromaRows = (height + (1 << info->chromaShiftY) - 1) >> info->chromaShiftY;
	switch (info->avFormat) {
	case AV_PIX_FMT_NV12:
		for (size_t r = 0; r < height; r++)
			memset(picture.planes[0] + r * picture.strides[0], luma, width);
		for (size_t r = 0; r < chromaRows; r++)
			memset(picture.planes[1] + r * picture.strides[1], 128, (width + 1) & ~(size_t) 1);
		break;
	case AV_PIX_FMT_YUV420P:
		for (size_t r = 0; r < height; r++)
			memset(picture.planes[0] + r * picture.strides[0], luma, width);
		for (size_t r = 0; r < chromaRows; r++) {
			memset(picture.planes[1] + r * picture.strides[1], 128, (width + 1) / 2);
			memset(picture.planes[2] + r * picture.strides[2], 128, (width + 1) / 2);
		}
		break;
	case AV_PIX_FMT_UYVY422:
	case AV_PIX_FMT_YUYV422: {
		uint8_t pattern[4];
		if (info->avFormat == AV_PIX_FMT_UYVY422) {
			pattern[0] = 128; pattern[1] = luma; pattern[2] = 128; pattern[3] = luma;
		} else {
			pattern[0] = luma; pattern[1] = 128; pattern[2] = luma; pattern[3] = 128;
		}
		for (size_t r = 0; r < height; r++)
			for (size_t x = 0; x + 1 < width + 1; x += 2)
				memcpy(picture.planes[0] + r * picture.strides[0] + x * 2, pattern, 4);
		break;
	}
	default: {
		size_t bpp = (info->avFormat == AV_PIX_FMT_RGB24 || info->avFormat == AV_PIX_FMT_BGR24) ? 3 : 4;
		size_t alphaIndex = (info->avFormat == AV_PIX_FMT_ARGB || info->avFormat == AV_PIX_FMT_ABGR) ? 0 : 3;
		for (size_t r = 0; r < height; r++) {
			uint8_t *row = picture.planes[0] + r * picture.strides[0];
			memset(row, 0, width * bpp);
			if (bpp == 4)
				for (size_t x = 0; x < width; x++)
					row[x * 4 + alphaIndex] = 255;
		}
		break;
	}
	}
}

// Moves the picture's plane pointers to pixel (x, y), which is a multiple of the chroma subsampling.
static void offset_picture(Picture *picture, const PixelFormatInfo *info, int x, int y)
{
	switch (info->avFormat) {
	case AV_PIX_FMT_NV12:
		picture->planes[0] += (size_t) y * picture->strides[0] + x;
		picture->planes[1] += (size_t) (y >> 1) * picture->strides[1] + x;
		break;
	case AV_PIX_FMT_YUV420P:
		picture->planes[0] += (size_t) y * picture->strides[0] + x;
		picture->planes[1] += (size_t) (y >> 1) * picture->strides[1] + (x >> 1);
		picture->planes[2] += (size_t) (y >> 1) * picture->strides[2] + (x >> 1);
		break;
	case AV_PIX_FMT_UYVY422:
	case AV_PIX_FMT_YUYV422:
		picture->planes[0] += (size_t) y * picture->strides[0] + x * 2;
		break;
	case AV_PIX_FMT_RGB24:
	case AV_PIX_FMT_BGR24:
		picture->planes[0] += (size_t) y * picture->strides[0] + x * 3;
		break;
	default:
		picture->planes[0] += (size_t) y * picture->strides[0] + x * 4;
		break;
	}
}

static void set_destination_attachments(VTPixelTransferSessionRef session, CVPixelBufferRef source,
	const PixelFormatInfo *sourceInfo, CVPixelBufferRef destination, const PixelFormatInfo *destinationInfo)
{
	if (!destinationInfo->yuv) {
		CFTypeRef opaque = CVBufferGetAttachment(source, kCVImageBufferAlphaChannelIsOpaque, NULL);
		if (!sourceInfo->hasAlpha || (opaque != NULL && CFEqual(opaque, kCFBooleanTrue)))
			CVBufferSetAttachment(destination, kCVImageBufferAlphaChannelIsOpaque, kCFBooleanTrue, kCVAttachmentMode_ShouldPropagate);
	}
	// macOS attaches the matrix (to Y'CbCr destinations) but not the primaries.
	CFTypeRef matrix = CFDictionaryGetValue(session->properties, kVTPixelTransferPropertyKey_DestinationYCbCrMatrix);
	if (matrix != NULL && destinationInfo->yuv)
		CVBufferSetAttachment(destination, kCVImageBufferYCbCrMatrixKey, matrix, kCVAttachmentMode_ShouldPropagate);
}

OSStatus VTPixelTransferSessionTransferImage(VTPixelTransferSessionRef session, CVPixelBufferRef sourceBuffer,
	CVPixelBufferRef destinationBuffer)
{
	if (session == NULL || CFGetTypeID(session) != VTPixelTransferSessionGetTypeID())
		return kVTInvalidSessionErr;
	if (sourceBuffer == NULL || destinationBuffer == NULL)
		return kVTParameterErr;

	OSType sourceFormat = CVPixelBufferGetPixelFormatType(sourceBuffer);
	OSType destinationFormat = CVPixelBufferGetPixelFormatType(destinationBuffer);
	const PixelFormatInfo *sourceInfo = pixel_format_info(sourceFormat);
	const PixelFormatInfo *destinationInfo = pixel_format_info(destinationFormat);
	int sourceWidth = (int) CVPixelBufferGetWidth(sourceBuffer), sourceHeight = (int) CVPixelBufferGetHeight(sourceBuffer);
	int destinationWidth = (int) CVPixelBufferGetWidth(destinationBuffer), destinationHeight = (int) CVPixelBufferGetHeight(destinationBuffer);

	pthread_mutex_lock(&session->lock);
	if (session->invalidated) {
		pthread_mutex_unlock(&session->lock);
		return kVTInvalidSessionErr;
	}

	CFTypeRef sourceMatrix = CVBufferGetAttachment(sourceBuffer, kCVImageBufferYCbCrMatrixKey, NULL);
	CFTypeRef destinationMatrix = CFDictionaryGetValue(session->properties, kVTPixelTransferPropertyKey_DestinationYCbCrMatrix);
	int sourceColorspace = sws_colorspace_for_matrix(sourceMatrix);
	int destinationColorspace = destinationMatrix ? sws_colorspace_for_matrix(destinationMatrix) : sourceColorspace;
	// A matrix only means something for a Y'CbCr side; between RGB and Y'CbCr the Y'CbCr side's is used.
	if (sourceInfo != NULL && !sourceInfo->yuv)
		sourceColorspace = destinationColorspace;
	if (destinationInfo != NULL && !destinationInfo->yuv)
		destinationColorspace = sourceColorspace;
	CFTypeRef scalingMode = CFDictionaryGetValue(session->properties, kVTPixelTransferPropertyKey_ScalingMode);
	bool letterbox = scalingMode != NULL && CFEqual(scalingMode, kVTScalingMode_Letterbox);

	OSStatus status = noErr;
	CVPixelBufferLockBaseAddress(sourceBuffer, kCVPixelBufferLock_ReadOnly);
	CVPixelBufferLockBaseAddress(destinationBuffer, 0);

	if (sourceFormat == destinationFormat && sourceWidth == destinationWidth && sourceHeight == destinationHeight
	    && sourceColorspace == destinationColorspace) {
		copy_rows(sourceBuffer, destinationBuffer);
	} else if (sourceInfo == NULL || destinationInfo == NULL) {
		fprintf(stderr, "VideoToolbox: VTPixelTransferSession cannot convert '%.4s' to '%.4s'\n",
		        (const char *) &(OSType){ CFSwapInt32HostToBig(sourceFormat) },
		        (const char *) &(OSType){ CFSwapInt32HostToBig(destinationFormat) });
		status = kVTPixelTransferNotSupportedErr;
	} else if (!load_swscale()) {
		status = kVTPixelTransferNotSupportedErr;
	} else {
		Picture from, to;
		picture_of_buffer(sourceBuffer, &from);
		picture_of_buffer(destinationBuffer, &to);
		int width = destinationWidth, height = destinationHeight;
		if (letterbox && (int64_t) sourceWidth * destinationHeight != (int64_t) sourceHeight * destinationWidth) {
			// Fit the source inside the destination, keeping its aspect ratio, on an even grid.
			if ((int64_t) sourceWidth * destinationHeight > (int64_t) sourceHeight * destinationWidth)
				height = (int) ((int64_t) destinationWidth * sourceHeight / sourceWidth);
			else
				width = (int) ((int64_t) destinationHeight * sourceWidth / sourceHeight);
			width = (width + 1) & ~1;
			height = (height + 1) & ~1;
			if (width > destinationWidth) width = destinationWidth;
			if (height > destinationHeight) height = destinationHeight;
			fill_black(destinationBuffer, destinationInfo);
			offset_picture(&to, destinationInfo, ((destinationWidth - width) / 2) & ~1, ((destinationHeight - height) / 2) & ~1);
		}
		session->scaler = sws.getCachedContext(session->scaler, sourceWidth, sourceHeight, sourceInfo->avFormat,
		                                       width, height, destinationInfo->avFormat, SWS_BILINEAR, NULL, NULL, NULL);
		if (session->scaler == NULL) {
			status = kVTPixelTransferNotSupportedErr;
		} else {
			sws.setColorspaceDetails(session->scaler, sws.getCoefficients(sourceColorspace), sourceInfo->fullRange,
			                         sws.getCoefficients(destinationColorspace), destinationInfo->fullRange, 0, 1 << 16, 1 << 16);
			if (sws.scale(session->scaler, (const uint8_t *const *) from.planes, from.strides, 0, sourceHeight, to.planes, to.strides) <= 0)
				status = kVTPixelTransferNotSupportedErr;
		}
	}

	CVPixelBufferUnlockBaseAddress(destinationBuffer, 0);
	CVPixelBufferUnlockBaseAddress(sourceBuffer, kCVPixelBufferLock_ReadOnly);
	if (status == noErr && destinationInfo != NULL)
		set_destination_attachments(session, sourceBuffer, sourceInfo ? sourceInfo : destinationInfo, destinationBuffer, destinationInfo);
	pthread_mutex_unlock(&session->lock);
	return status;
}
