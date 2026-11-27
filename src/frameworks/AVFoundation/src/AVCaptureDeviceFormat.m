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
#import <CoreVideo/CVPixelBuffer.h>

// A capture mode of a camera. Its frames come out as '420v' (what the frame converter delivers by default),
// whatever the camera sends (uncompressed or JPEG); outputs ask for other pixel formats in their video settings.
@implementation AVCaptureDeviceFormat {
	AVCaptureCameraMode *_cameraMode;
	CMVideoFormatDescriptionRef _description;
	NSArray<AVFrameRateRange *> *_ranges;
}

+ (instancetype) _formatWithMode: (AVCaptureCameraMode *) mode {
	AVCaptureDeviceFormat *format = [[[self alloc] init] autorelease];
	format->_cameraMode = [mode retain];
	CMVideoFormatDescriptionCreate(kCFAllocatorDefault, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, mode.width,
	                               mode.height, NULL, &format->_description);
	// One range per rate, highest first, as macOS lists a USB camera's discrete rates.
	NSMutableArray *ranges = [NSMutableArray array];
	for (NSNumber *rate in [mode allRates])
		[ranges addObject: [AVFrameRateRange _rangeWithMinRate: [rate doubleValue] maxRate: [rate doubleValue]]];
	format->_ranges = [ranges copy];
	return format;
}

- (void) dealloc {
	[_cameraMode release];
	if (_description)
		CFRelease(_description);
	[_ranges release];
	[super dealloc];
}

- (AVCaptureCameraMode *) _mode {
	return _cameraMode;
}

- (AVMediaType) mediaType {
	return AVMediaTypeVideo;
}

- (CMFormatDescriptionRef) formatDescription {
	return _description;
}

- (NSArray<AVFrameRateRange *> *) videoSupportedFrameRateRanges {
	return _ranges;
}

- (CMVideoDimensions) highResolutionStillImageDimensions {
	return (CMVideoDimensions) {_cameraMode.width, _cameraMode.height};
}

- (CGFloat) videoMaxZoomFactor {
	return 1;
}

- (BOOL) isVideoBinned {
	return NO;
}

- (float) videoFieldOfView {
	return 0;
}

- (BOOL) isEqual: (id) other {
	if (![other isKindOfClass: [AVCaptureDeviceFormat class]])
		return NO;
	AVCaptureCameraMode *mode = [other _mode];
	return mode.width == _cameraMode.width && mode.height == _cameraMode.height;
}

- (NSUInteger) hash {
	return (NSUInteger) _cameraMode.width * 31 + (NSUInteger) _cameraMode.height;
}

// As macOS describes a format: <AVCaptureDeviceFormat: 0x... 'vide'/'420v' 1280x 720, { 5-30 fps}, ...>
- (NSString *) description {
	NSMutableArray *rates = [NSMutableArray array];
	for (AVFrameRateRange *range in _ranges)
		[rates addObject: [NSString stringWithFormat: @"%.0f", range.maxFrameRate]];
	return [NSString stringWithFormat: @"<AVCaptureDeviceFormat: %p 'vide'/'420v' %4dx%4d, { %@ fps}>", self,
	                                   _cameraMode.width, _cameraMode.height, [rates componentsJoinedByString: @","]];
}

@end
