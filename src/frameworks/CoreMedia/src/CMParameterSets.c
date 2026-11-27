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

// Video format descriptions made from H.264 and HEVC parameter sets, as a decoder of a received stream needs
// them (video calls get SPS/PPS in band). As on macOS 27.2.1 (tests/src/coremedia_parameter_sets.c, every
// expectation observed there):
// - The description holds the sets in an avcC / hvcC sample description extension atom (ISO/IEC 14496-15),
//   whose header comes from the SPS: profile, level, chroma format and bit depths, and for HEVC the
//   profile/tier/level bytes, the temporal layers and the minimum spatial segmentation.
// - Its dimensions are the SPS's picture size less the conformance (cropping) window.
// - Its extensions are CVFieldCount and the chroma locations (Left); from the SPS's VUI the YCbCr matrix,
//   the pixel aspect ratio and FullRangeVideo (H.264 only with a video signal type; HEVC always, with
//   BitsPerComponent). macOS takes no primaries or transfer function from the VUI.
// - NAL unit header lengths are 1, 2 or 4; another, or no PPS (or SPS), is
//   kCMFormatDescriptionBridgeError_InvalidParameter (H.264) / kCMFormatDescriptionError_InvalidParameter
//   (HEVC without one of the three kinds).

#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#pragma mark - Bit reading

typedef struct {
	uint8_t *data; // the RBSP: the NAL unit's payload without emulation prevention bytes
	size_t size;
	size_t bit;
	bool overrun;
} BitReader;

// The RBSP of a NAL unit from headerBytes on (emulation prevention bytes 0x000003 dropped).
static bool readerInit(BitReader *r, const uint8_t *nal, size_t size, size_t headerBytes)
{
	memset(r, 0, sizeof(*r));
	if (size <= headerBytes)
		return false;
	r->data = malloc(size);
	if (r->data == NULL)
		return false;
	int zeros = 0;
	for (size_t i = headerBytes; i < size; i++) {
		if (zeros >= 2 && nal[i] == 3) {
			zeros = 0;
			continue;
		}
		zeros = nal[i] == 0 ? zeros + 1 : 0;
		r->data[r->size++] = nal[i];
	}
	return true;
}

static void readerFree(BitReader *r)
{
	free(r->data);
	r->data = NULL;
}

static uint32_t bits(BitReader *r, int n)
{
	uint32_t value = 0;
	for (int i = 0; i < n; i++) {
		if (r->bit >= r->size * 8) {
			r->overrun = true;
			return 0;
		}
		value = (value << 1) | ((r->data[r->bit / 8] >> (7 - r->bit % 8)) & 1);
		r->bit++;
	}
	return value;
}

static uint32_t ue(BitReader *r)
{
	int zeros = 0;
	while (bits(r, 1) == 0 && !r->overrun && zeros < 32)
		zeros++;
	if (zeros >= 32) {
		r->overrun = true;
		return 0;
	}
	return ((1u << zeros) - 1) + bits(r, zeros);
}

static int32_t se(BitReader *r)
{
	uint32_t v = ue(r);
	return (v & 1) ? (int32_t)((v + 1) / 2) : -(int32_t)(v / 2);
}

#pragma mark - Video usability information

typedef struct {
	bool aspectRatio;
	uint32_t sarWidth, sarHeight;
	bool signalType;
	bool fullRange;
	bool colourDescription;
	uint8_t matrix;
	uint32_t minSpatialSegmentation; // HEVC
} VUI;

// The sample aspect ratios of aspect_ratio_idc 1 to 16 (H.264 table E-1, H.265 table E-1).
static const uint8_t kSampleAspectRatios[17][2] = {
	{ 0, 0 }, { 1, 1 }, { 12, 11 }, { 10, 11 }, { 16, 11 }, { 40, 33 }, { 24, 11 }, { 20, 11 }, { 32, 11 },
	{ 80, 33 }, { 18, 11 }, { 15, 11 }, { 64, 33 }, { 160, 99 }, { 4, 3 }, { 3, 2 }, { 2, 1 },
};

// The start of vui_parameters(), common to H.264 and HEVC: aspect ratio, overscan, video signal type.
static void readVUIStart(BitReader *r, VUI *vui)
{
	if (bits(r, 1)) { // aspect_ratio_info_present_flag
		uint32_t idc = bits(r, 8);
		if (idc == 255) {
			vui->sarWidth = bits(r, 16);
			vui->sarHeight = bits(r, 16);
			vui->aspectRatio = vui->sarWidth != 0 && vui->sarHeight != 0;
		} else if (idc >= 1 && idc <= 16) {
			vui->sarWidth = kSampleAspectRatios[idc][0];
			vui->sarHeight = kSampleAspectRatios[idc][1];
			vui->aspectRatio = true;
		}
	}
	if (bits(r, 1)) // overscan_info_present_flag
		bits(r, 1);
	if (bits(r, 1)) { // video_signal_type_present_flag
		vui->signalType = true;
		bits(r, 3); // video_format
		vui->fullRange = bits(r, 1);
		if (bits(r, 1)) { // colour_description_present_flag
			vui->colourDescription = true;
			bits(r, 8); // colour_primaries
			bits(r, 8); // transfer_characteristics
			vui->matrix = (uint8_t) bits(r, 8);
		}
	}
}

#pragma mark - H.264

typedef struct {
	uint8_t profile, compatibility, level;
	uint32_t chromaFormat, bitDepthLuma, bitDepthChroma;
	int32_t width, height;
	bool frameMbsOnly;
	VUI vui;
} H264SPS;

static void skipScalingList(BitReader *r, int size)
{
	int32_t last = 8, next = 8;
	for (int i = 0; i < size && !r->overrun; i++) {
		if (next != 0)
			next = (last + se(r) + 256) % 256;
		last = next == 0 ? last : next;
	}
}

static bool parseH264SPS(const uint8_t *nal, size_t size, H264SPS *sps)
{
	memset(sps, 0, sizeof(*sps));
	BitReader r;
	if (size < 4 || (nal[0] & 0x1f) != 7 || !readerInit(&r, nal, size, 1))
		return false;
	sps->profile = (uint8_t) bits(&r, 8);
	sps->compatibility = (uint8_t) bits(&r, 8);
	sps->level = (uint8_t) bits(&r, 8);
	ue(&r); // seq_parameter_set_id
	sps->chromaFormat = 1;
	switch (sps->profile) {
	case 100: case 110: case 122: case 244: case 44: case 83: case 86: case 118: case 128: case 138: case 139: case 134: case 135:
		sps->chromaFormat = ue(&r);
		if (sps->chromaFormat == 3)
			bits(&r, 1); // separate_colour_plane_flag
		sps->bitDepthLuma = ue(&r);
		sps->bitDepthChroma = ue(&r);
		bits(&r, 1); // qpprime_y_zero_transform_bypass_flag
		if (bits(&r, 1)) { // seq_scaling_matrix_present_flag
			for (int i = 0; i < (sps->chromaFormat != 3 ? 8 : 12); i++)
				if (bits(&r, 1))
					skipScalingList(&r, i < 6 ? 16 : 64);
		}
		break;
	default:
		break;
	}
	ue(&r); // log2_max_frame_num_minus4
	uint32_t pocType = ue(&r);
	if (pocType == 0) {
		ue(&r);
	} else if (pocType == 1) {
		bits(&r, 1);
		se(&r);
		se(&r);
		uint32_t cycle = ue(&r);
		for (uint32_t i = 0; i < cycle && !r.overrun; i++)
			se(&r);
	}
	ue(&r); // max_num_ref_frames
	bits(&r, 1); // gaps_in_frame_num_value_allowed_flag
	uint32_t widthMbs = ue(&r) + 1, heightMapUnits = ue(&r) + 1;
	sps->frameMbsOnly = bits(&r, 1);
	if (!sps->frameMbsOnly)
		bits(&r, 1); // mb_adaptive_frame_field_flag
	bits(&r, 1); // direct_8x8_inference_flag
	uint32_t cropLeft = 0, cropRight = 0, cropTop = 0, cropBottom = 0;
	if (bits(&r, 1)) {
		cropLeft = ue(&r);
		cropRight = ue(&r);
		cropTop = ue(&r);
		cropBottom = ue(&r);
	}
	if (bits(&r, 1)) // vui_parameters_present_flag
		readVUIStart(&r, &sps->vui);
	bool ok = !r.overrun || sps->vui.signalType || sps->vui.aspectRatio; // a VUI cut short still told what it had
	readerFree(&r);

	uint32_t cropUnitX = sps->chromaFormat == 1 || sps->chromaFormat == 2 ? 2 : 1;
	uint32_t cropUnitY = (sps->chromaFormat == 1 ? 2 : 1) * (2 - sps->frameMbsOnly);
	sps->width = (int32_t)(widthMbs * 16 - cropUnitX * (cropLeft + cropRight));
	sps->height = (int32_t)((2 - sps->frameMbsOnly) * heightMapUnits * 16 - cropUnitY * (cropTop + cropBottom));
	return ok && sps->width > 0 && sps->height > 0;
}

#pragma mark - HEVC

typedef struct {
	uint8_t profileTierLevel[12]; // general_profile_space .. general_level_idc
	uint32_t maxSubLayers;
	bool temporalIdNesting;
	uint32_t chromaFormat, bitDepthLuma, bitDepthChroma;
	int32_t width, height;
	VUI vui;
} HEVCSPS;

static void skipSubLayerHRD(BitReader *r, uint32_t count, bool subPicParams)
{
	for (uint32_t i = 0; i <= count && !r->overrun; i++) {
		ue(r);
		ue(r);
		if (subPicParams) {
			ue(r);
			ue(r);
		}
		bits(r, 1);
	}
}

static void skipHRD(BitReader *r, bool commonInfo, uint32_t maxSubLayersMinus1)
{
	bool nal = false, vcl = false, subPic = false;
	if (commonInfo) {
		nal = bits(r, 1);
		vcl = bits(r, 1);
		if (nal || vcl) {
			subPic = bits(r, 1);
			if (subPic) {
				bits(r, 8);
				bits(r, 5);
				bits(r, 1);
				bits(r, 5);
			}
			bits(r, 4);
			bits(r, 4);
			if (subPic)
				bits(r, 4);
			bits(r, 5);
			bits(r, 5);
			bits(r, 5);
		}
	}
	for (uint32_t i = 0; i <= maxSubLayersMinus1 && !r->overrun; i++) {
		bool fixedGeneral = bits(r, 1), fixedWithin = true, lowDelay = false;
		if (!fixedGeneral)
			fixedWithin = bits(r, 1);
		if (fixedWithin)
			ue(r);
		else
			lowDelay = bits(r, 1);
		uint32_t cpbCount = 0;
		if (!lowDelay)
			cpbCount = ue(r);
		if (nal)
			skipSubLayerHRD(r, cpbCount, subPic);
		if (vcl)
			skipSubLayerHRD(r, cpbCount, subPic);
	}
}

static bool parseHEVCSPS(const uint8_t *nal, size_t size, HEVCSPS *sps)
{
	memset(sps, 0, sizeof(*sps));
	BitReader r;
	if (size < 15 || ((nal[0] >> 1) & 0x3f) != 33 || !readerInit(&r, nal, size, 2))
		return false;
	bits(&r, 4); // sps_video_parameter_set_id
	uint32_t maxSubLayersMinus1 = bits(&r, 3);
	sps->maxSubLayers = maxSubLayersMinus1 + 1;
	sps->temporalIdNesting = bits(&r, 1);
	for (int i = 0; i < 12; i++)
		sps->profileTierLevel[i] = (uint8_t) bits(&r, 8);
	bool subProfile[8] = { false }, subLevel[8] = { false };
	for (uint32_t i = 0; i < maxSubLayersMinus1; i++) {
		subProfile[i] = bits(&r, 1);
		subLevel[i] = bits(&r, 1);
	}
	if (maxSubLayersMinus1 > 0)
		for (uint32_t i = maxSubLayersMinus1; i < 8; i++)
			bits(&r, 2);
	for (uint32_t i = 0; i < maxSubLayersMinus1; i++) {
		if (subProfile[i]) {
			bits(&r, 32);
			bits(&r, 32);
			bits(&r, 24);
		}
		if (subLevel[i])
			bits(&r, 8);
	}
	ue(&r); // sps_seq_parameter_set_id
	sps->chromaFormat = ue(&r);
	if (sps->chromaFormat == 3)
		bits(&r, 1);
	uint32_t width = ue(&r), height = ue(&r);
	uint32_t left = 0, right = 0, top = 0, bottom = 0;
	if (bits(&r, 1)) { // conformance_window_flag
		left = ue(&r);
		right = ue(&r);
		top = ue(&r);
		bottom = ue(&r);
	}
	sps->bitDepthLuma = ue(&r);
	sps->bitDepthChroma = ue(&r);
	uint32_t log2MaxPoc = ue(&r) + 4;
	bool subLayerOrdering = bits(&r, 1);
	for (uint32_t i = subLayerOrdering ? 0 : maxSubLayersMinus1; i <= maxSubLayersMinus1; i++) {
		ue(&r);
		ue(&r);
		ue(&r);
	}
	ue(&r); // log2_min_luma_coding_block_size_minus3
	ue(&r); // log2_diff_max_min_luma_coding_block_size
	ue(&r); // log2_min_luma_transform_block_size_minus2
	ue(&r); // log2_diff_max_min_luma_transform_block_size
	ue(&r); // max_transform_hierarchy_depth_inter
	ue(&r); // max_transform_hierarchy_depth_intra
	if (bits(&r, 1)) { // scaling_list_enabled_flag
		if (bits(&r, 1)) { // sps_scaling_list_data_present_flag
			for (int sizeId = 0; sizeId < 4; sizeId++) {
				for (int matrixId = 0; matrixId < 6; matrixId += sizeId == 3 ? 3 : 1) {
					if (!bits(&r, 1)) {
						ue(&r);
					} else {
						int coefficients = 1 << (4 + (sizeId << 1));
						if (coefficients > 64)
							coefficients = 64;
						if (sizeId > 1)
							se(&r);
						for (int i = 0; i < coefficients; i++)
							se(&r);
					}
				}
			}
		}
	}
	bits(&r, 1); // amp_enabled_flag
	bits(&r, 1); // sample_adaptive_offset_enabled_flag
	if (bits(&r, 1)) { // pcm_enabled_flag
		bits(&r, 4);
		bits(&r, 4);
		ue(&r);
		ue(&r);
		bits(&r, 1);
	}
	// The short-term reference picture sets: with inter prediction, a set's size depends on the one it is
	// predicted from.
	uint32_t numSets = ue(&r);
	uint32_t deltaPocs[65] = { 0 };
	for (uint32_t i = 0; i < numSets && i < 64 && !r.overrun; i++) {
		bool interPredicted = i != 0 && bits(&r, 1);
		if (interPredicted) {
			bits(&r, 1); // delta_rps_sign
			ue(&r); // abs_delta_rps_minus1
			uint32_t count = 0;
			for (uint32_t j = 0; j <= deltaPocs[i - 1]; j++) {
				bool used = bits(&r, 1);
				bool useDelta = used || bits(&r, 1);
				if (useDelta)
					count++;
			}
			deltaPocs[i] = count;
		} else {
			uint32_t negative = ue(&r), positive = ue(&r);
			for (uint32_t j = 0; j < negative + positive && !r.overrun; j++) {
				ue(&r);
				bits(&r, 1);
			}
			deltaPocs[i] = negative + positive;
		}
	}
	if (bits(&r, 1)) { // long_term_ref_pics_present_flag
		uint32_t count = ue(&r);
		for (uint32_t i = 0; i < count && !r.overrun; i++) {
			bits(&r, (int) log2MaxPoc);
			bits(&r, 1);
		}
	}
	bits(&r, 1); // sps_temporal_mvp_enabled_flag
	bits(&r, 1); // strong_intra_smoothing_enabled_flag
	if (bits(&r, 1)) { // vui_parameters_present_flag
		readVUIStart(&r, &sps->vui);
		if (bits(&r, 1)) { // chroma_loc_info_present_flag
			ue(&r);
			ue(&r);
		}
		bits(&r, 1); // neutral_chroma_indication_flag
		bits(&r, 1); // field_seq_flag
		bits(&r, 1); // frame_field_info_present_flag
		if (bits(&r, 1)) { // default_display_window_flag
			ue(&r);
			ue(&r);
			ue(&r);
			ue(&r);
		}
		if (bits(&r, 1)) { // vui_timing_info_present_flag
			bits(&r, 32);
			bits(&r, 32);
			if (bits(&r, 1))
				ue(&r);
			if (bits(&r, 1))
				skipHRD(&r, true, maxSubLayersMinus1);
		}
		if (bits(&r, 1)) { // bitstream_restriction_flag
			bits(&r, 1);
			bits(&r, 1);
			bits(&r, 1);
			sps->vui.minSpatialSegmentation = ue(&r);
		}
	}
	bool ok = width > 0 && height > 0;
	readerFree(&r);
	uint32_t subWidth = sps->chromaFormat == 1 || sps->chromaFormat == 2 ? 2 : 1;
	uint32_t subHeight = sps->chromaFormat == 1 ? 2 : 1;
	sps->width = (int32_t)(width - subWidth * (left + right));
	sps->height = (int32_t)(height - subHeight * (top + bottom));
	return ok && sps->width > 0 && sps->height > 0;
}

#pragma mark - Descriptions

static CFStringRef matrixName(uint8_t matrix)
{
	switch (matrix) {
	case 1: return kCVImageBufferYCbCrMatrix_ITU_R_709_2;
	case 5: case 6: return kCVImageBufferYCbCrMatrix_ITU_R_601_4;
	case 7: return kCVImageBufferYCbCrMatrix_SMPTE_240M_1995;
	case 9: case 10: return kCVImageBufferYCbCrMatrix_ITU_R_2020;
	default: return NULL;
	}
}

static void setNumber(CFMutableDictionaryRef dict, CFStringRef key, CFNumberType type, const void *value)
{
	CFNumberRef number = CFNumberCreate(NULL, type, value);
	CFDictionarySetValue(dict, key, number);
	CFRelease(number);
}

// The extensions every such description has, and those its VUI gives.
static CFMutableDictionaryRef newExtensions(CFStringRef atomName, CFDataRef atom, const VUI *vui, bool interlaced,
	bool alwaysFullRange, int bitsPerComponent)
{
	CFMutableDictionaryRef extensions = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks,
		&kCFTypeDictionaryValueCallBacks);
	CFMutableDictionaryRef atoms = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks,
		&kCFTypeDictionaryValueCallBacks);
	CFDictionarySetValue(atoms, atomName, atom);
	CFDictionarySetValue(extensions, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms, atoms);
	CFRelease(atoms);
	int32_t fieldCount = interlaced ? 2 : 1;
	setNumber(extensions, kCMFormatDescriptionExtension_FieldCount, kCFNumberSInt32Type, &fieldCount);
	CFDictionarySetValue(extensions, kCMFormatDescriptionExtension_ChromaLocationTopField, kCVImageBufferChromaLocation_Left);
	CFDictionarySetValue(extensions, kCMFormatDescriptionExtension_ChromaLocationBottomField, kCVImageBufferChromaLocation_Left);
	if (bitsPerComponent > 0) {
		int8_t value = (int8_t) bitsPerComponent;
		setNumber(extensions, kCMFormatDescriptionExtension_BitsPerComponent, kCFNumberSInt8Type, &value);
	}
	if (vui->signalType || alwaysFullRange)
		CFDictionarySetValue(extensions, kCMFormatDescriptionExtension_FullRangeVideo, vui->fullRange ? kCFBooleanTrue : kCFBooleanFalse);
	if (vui->colourDescription && matrixName(vui->matrix) != NULL)
		CFDictionarySetValue(extensions, kCMFormatDescriptionExtension_YCbCrMatrix, matrixName(vui->matrix));
	if (vui->aspectRatio) {
		CFMutableDictionaryRef ratio = CFDictionaryCreateMutable(NULL, 2, &kCFTypeDictionaryKeyCallBacks,
			&kCFTypeDictionaryValueCallBacks);
		int32_t h = (int32_t) vui->sarWidth, v = (int32_t) vui->sarHeight;
		setNumber(ratio, kCMFormatDescriptionKey_PixelAspectRatioHorizontalSpacing, kCFNumberSInt32Type, &h);
		setNumber(ratio, kCMFormatDescriptionKey_PixelAspectRatioVerticalSpacing, kCFNumberSInt32Type, &v);
		CFDictionarySetValue(extensions, kCMFormatDescriptionExtension_PixelAspectRatio, ratio);
		CFRelease(ratio);
	}
	return extensions;
}

static bool validNALLength(int length)
{
	return length == 1 || length == 2 || length == 4;
}

OSStatus CMVideoFormatDescriptionCreateFromH264ParameterSets(CFAllocatorRef allocator, size_t parameterSetCount,
	const uint8_t *const *parameterSetPointers, const size_t *parameterSetSizes, int NALUnitHeaderLength,
	CMFormatDescriptionRef *formatDescriptionOut)
{
	if (formatDescriptionOut == NULL || parameterSetPointers == NULL || parameterSetSizes == NULL)
		return kCMFormatDescriptionBridgeError_InvalidParameter;
	*formatDescriptionOut = NULL;
	if (!validNALLength(NALUnitHeaderLength) || parameterSetCount < 2)
		return kCMFormatDescriptionBridgeError_InvalidParameter;

	size_t spsCount = 0, ppsCount = 0, total = 0;
	const uint8_t *firstSPS = NULL;
	size_t firstSPSSize = 0;
	for (size_t i = 0; i < parameterSetCount; i++) {
		if (parameterSetPointers[i] == NULL || parameterSetSizes[i] < 1 || parameterSetSizes[i] > 0xffff)
			return kCMFormatDescriptionBridgeError_InvalidParameter;
		int type = parameterSetPointers[i][0] & 0x1f;
		if (type == 7) {
			if (spsCount++ == 0) {
				firstSPS = parameterSetPointers[i];
				firstSPSSize = parameterSetSizes[i];
			}
		} else if (type == 8) {
			ppsCount++;
		} else {
			return kCMFormatDescriptionBridgeError_InvalidParameter;
		}
		total += 2 + parameterSetSizes[i];
	}
	H264SPS sps;
	if (spsCount == 0 || spsCount > 31 || ppsCount == 0 || ppsCount > 255 || !parseH264SPS(firstSPS, firstSPSSize, &sps))
		return kCMFormatDescriptionBridgeError_InvalidParameter;

	// avcC (ISO/IEC 14496-15 5.3.3.1), with the chroma and bit depth fields of the high profiles.
	bool highProfile = sps.profile != 66 && sps.profile != 77 && sps.profile != 88;
	CFMutableDataRef avcC = CFDataCreateMutable(NULL, 0);
	uint8_t header[6] = { 1, firstSPS[1], firstSPS[2], firstSPS[3], (uint8_t)(0xfc | (NALUnitHeaderLength - 1)),
		(uint8_t)(0xe0 | spsCount) };
	CFDataAppendBytes(avcC, header, sizeof(header));
	for (int kind = 7; kind <= 8; kind++) {
		if (kind == 8) {
			uint8_t count = (uint8_t) ppsCount;
			CFDataAppendBytes(avcC, &count, 1);
		}
		for (size_t i = 0; i < parameterSetCount; i++) {
			if ((parameterSetPointers[i][0] & 0x1f) != kind)
				continue;
			uint8_t length[2] = { (uint8_t)(parameterSetSizes[i] >> 8), (uint8_t) parameterSetSizes[i] };
			CFDataAppendBytes(avcC, length, 2);
			CFDataAppendBytes(avcC, parameterSetPointers[i], (CFIndex) parameterSetSizes[i]);
		}
	}
	if (highProfile) {
		uint8_t extension[4] = { (uint8_t)(0xfc | (sps.chromaFormat & 3)), (uint8_t)(0xf8 | (sps.bitDepthLuma & 7)),
			(uint8_t)(0xf8 | (sps.bitDepthChroma & 7)), 0 };
		CFDataAppendBytes(avcC, extension, sizeof(extension));
	}
	(void) total;

	CFMutableDictionaryRef extensions = newExtensions(CFSTR("avcC"), avcC, &sps.vui, !sps.frameMbsOnly, false, 0);
	CFRelease(avcC);
	OSStatus status = CMVideoFormatDescriptionCreate(allocator, kCMVideoCodecType_H264, sps.width, sps.height, extensions,
		formatDescriptionOut);
	CFRelease(extensions);
	return status;
}

OSStatus CMVideoFormatDescriptionCreateFromHEVCParameterSets(CFAllocatorRef allocator, size_t parameterSetCount,
	const uint8_t *const *parameterSetPointers, const size_t *parameterSetSizes, int NALUnitHeaderLength,
	CFDictionaryRef extensions, CMFormatDescriptionRef *formatDescriptionOut)
{
	if (formatDescriptionOut == NULL || parameterSetPointers == NULL || parameterSetSizes == NULL)
		return kCMFormatDescriptionError_InvalidParameter;
	*formatDescriptionOut = NULL;
	if (!validNALLength(NALUnitHeaderLength))
		return kCMFormatDescriptionBridgeError_InvalidParameter;

	size_t counts[3] = { 0 };
	const uint8_t *firstSPS = NULL;
	size_t firstSPSSize = 0;
	for (size_t i = 0; i < parameterSetCount; i++) {
		if (parameterSetPointers[i] == NULL || parameterSetSizes[i] < 2 || parameterSetSizes[i] > 0xffff)
			return kCMFormatDescriptionError_InvalidParameter;
		int type = (parameterSetPointers[i][0] >> 1) & 0x3f;
		if (type < 32 || type > 34)
			continue; // other NAL units (SEI) have no place in the description
		if (type == 33 && counts[1] == 0) {
			firstSPS = parameterSetPointers[i];
			firstSPSSize = parameterSetSizes[i];
		}
		counts[type - 32]++;
	}
	HEVCSPS sps;
	if (counts[0] == 0 || counts[1] == 0 || counts[2] == 0 || !parseHEVCSPS(firstSPS, firstSPSSize, &sps))
		return kCMFormatDescriptionError_InvalidParameter;

	// hvcC (ISO/IEC 14496-15 8.3.3.1).
	CFMutableDataRef hvcC = CFDataCreateMutable(NULL, 0);
	uint8_t header[23];
	header[0] = 1;
	memcpy(header + 1, sps.profileTierLevel, 12);
	uint32_t segmentation = sps.vui.minSpatialSegmentation & 0xfff;
	header[13] = (uint8_t)(0xf0 | (segmentation >> 8));
	header[14] = (uint8_t) segmentation;
	header[15] = 0xfc; // parallelismType 0 (unknown)
	header[16] = (uint8_t)(0xfc | (sps.chromaFormat & 3));
	header[17] = (uint8_t)(0xf8 | (sps.bitDepthLuma & 7));
	header[18] = (uint8_t)(0xf8 | (sps.bitDepthChroma & 7));
	header[19] = 0; // avgFrameRate
	header[20] = 0;
	header[21] = (uint8_t)(((sps.maxSubLayers & 7) << 3) | (sps.temporalIdNesting ? 4 : 0) | (NALUnitHeaderLength - 1));
	header[22] = 3; // numOfArrays
	CFDataAppendBytes(hvcC, header, sizeof(header));
	for (int type = 32; type <= 34; type++) {
		uint8_t array[3] = { (uint8_t)(0x80 | type), (uint8_t)(counts[type - 32] >> 8), (uint8_t) counts[type - 32] };
		CFDataAppendBytes(hvcC, array, sizeof(array));
		for (size_t i = 0; i < parameterSetCount; i++) {
			if (((parameterSetPointers[i][0] >> 1) & 0x3f) != type)
				continue;
			uint8_t length[2] = { (uint8_t)(parameterSetSizes[i] >> 8), (uint8_t) parameterSetSizes[i] };
			CFDataAppendBytes(hvcC, length, 2);
			CFDataAppendBytes(hvcC, parameterSetPointers[i], (CFIndex) parameterSetSizes[i]);
		}
	}

	CFMutableDictionaryRef all = newExtensions(CFSTR("hvcC"), hvcC, &sps.vui, false, true, (int)(sps.bitDepthLuma + 8));
	CFRelease(hvcC);
	// The caller's extensions are added to the ones the sets give.
	if (extensions != NULL) {
		CFIndex count = CFDictionaryGetCount(extensions);
		const void **keys = malloc(sizeof(void *) * (size_t)(count ? count : 1));
		const void **values = malloc(sizeof(void *) * (size_t)(count ? count : 1));
		if (keys && values) {
			CFDictionaryGetKeysAndValues(extensions, keys, values);
			for (CFIndex i = 0; i < count; i++)
				CFDictionarySetValue(all, keys[i], values[i]);
		}
		free(keys);
		free(values);
	}
	OSStatus status = CMVideoFormatDescriptionCreate(allocator, kCMVideoCodecType_HEVC, sps.width, sps.height, all,
		formatDescriptionOut);
	CFRelease(all);
	return status;
}

// The parameter sets of the hvcC atom, in the order of its arrays (VPS, SPS, PPS).
OSStatus CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(CMFormatDescriptionRef videoDesc, size_t parameterSetIndex,
	const uint8_t **parameterSetPointerOut, size_t *parameterSetSizeOut, size_t *parameterSetCountOut,
	int *NALUnitHeaderLengthOut)
{
	CFDictionaryRef atoms = videoDesc ? (CFDictionaryRef) CMFormatDescriptionGetExtension(videoDesc,
		kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) : NULL;
	if (atoms == NULL || CFGetTypeID(atoms) != CFDictionaryGetTypeID())
		return kCMFormatDescriptionError_InvalidParameter;
	CFDataRef hvcC = CFDictionaryGetValue(atoms, CFSTR("hvcC"));
	if (hvcC == NULL || CFGetTypeID(hvcC) != CFDataGetTypeID() || CFDataGetLength(hvcC) < 23)
		return kCMFormatDescriptionError_InvalidParameter;
	const uint8_t *p = CFDataGetBytePtr(hvcC), *end = p + CFDataGetLength(hvcC);
	int nalLength = (p[21] & 3) + 1;
	unsigned arrays = p[22];
	p += 23;
	const uint8_t *sets[64];
	size_t sizes[64], count = 0;
	for (unsigned a = 0; a < arrays; a++) {
		if (end - p < 3)
			return kCMFormatDescriptionError_InvalidParameter;
		unsigned n = ((unsigned) p[1] << 8) | p[2];
		p += 3;
		for (unsigned i = 0; i < n; i++) {
			if (end - p < 2)
				return kCMFormatDescriptionError_InvalidParameter;
			size_t size = ((size_t) p[0] << 8) | p[1];
			p += 2;
			if ((size_t)(end - p) < size || count == 64)
				return kCMFormatDescriptionError_InvalidParameter;
			sets[count] = p;
			sizes[count++] = size;
			p += size;
		}
	}
	if (parameterSetCountOut != NULL)
		*parameterSetCountOut = count;
	if (NALUnitHeaderLengthOut != NULL)
		*NALUnitHeaderLengthOut = nalLength;
	if (parameterSetPointerOut == NULL && parameterSetSizeOut == NULL)
		return noErr;
	if (parameterSetIndex >= count)
		return kCMFormatDescriptionBridgeError_InvalidParameter;
	if (parameterSetPointerOut != NULL)
		*parameterSetPointerOut = sets[parameterSetIndex];
	if (parameterSetSizeOut != NULL)
		*parameterSetSizeOut = sizes[parameterSetIndex];
	return noErr;
}

// A block buffer here is always one contiguous block, so the range is copied into a new one (macOS may instead
// refer to the source when it is contiguous; either way the result is contiguous and holds the same bytes).
OSStatus CMBlockBufferCreateContiguous(CFAllocatorRef structureAllocator, CMBlockBufferRef sourceBuffer,
	CFAllocatorRef blockAllocator, const CMBlockBufferCustomBlockSource *customBlockSource, size_t offsetToData,
	size_t dataLength, CMBlockBufferFlags flags, CMBlockBufferRef *blockBufferOut)
{
	if (blockBufferOut == NULL || sourceBuffer == NULL)
		return kCMBlockBufferBadPointerParameterErr;
	*blockBufferOut = NULL;
	size_t available = CMBlockBufferGetDataLength(sourceBuffer);
	if (offsetToData > available)
		return kCMBlockBufferBadOffsetParameterErr;
	if (dataLength == 0)
		dataLength = available - offsetToData;
	if (dataLength > available - offsetToData)
		return kCMBlockBufferBadLengthParameterErr;
	CMBlockBufferRef buffer = NULL;
	OSStatus status = CMBlockBufferCreateWithMemoryBlock(structureAllocator, NULL, dataLength, blockAllocator,
		customBlockSource, 0, dataLength, kCMBlockBufferAssureMemoryNowFlag | (flags & ~kCMBlockBufferAlwaysCopyDataFlag), &buffer);
	if (status != kCMBlockBufferNoErr)
		return status;
	if (dataLength > 0) {
		char *destination = NULL;
		status = CMBlockBufferGetDataPointer(buffer, 0, NULL, NULL, &destination);
		if (status == kCMBlockBufferNoErr)
			status = CMBlockBufferCopyDataBytes(sourceBuffer, offsetToData, dataLength, destination);
		if (status != kCMBlockBufferNoErr) {
			CFRelease(buffer);
			return status;
		}
	}
	*blockBufferOut = buffer;
	return kCMBlockBufferNoErr;
}
