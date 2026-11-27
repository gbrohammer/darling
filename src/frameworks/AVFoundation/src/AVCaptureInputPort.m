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

@implementation AVCaptureInputPort {
	AVCaptureInput *_input; // not retained: the input owns its ports
	AVMediaType _mediaType;
	CMFormatDescriptionRef _formatDescription;
	BOOL _enabled;
}

- (instancetype) _initWithInput: (AVCaptureInput *) input mediaType: (AVMediaType) mediaType
              formatDescription: (CMFormatDescriptionRef) formatDescription {
	if (!(self = [super init]))
		return nil;
	_input = input;
	_mediaType = [mediaType copy];
	_formatDescription = formatDescription ? (CMFormatDescriptionRef) CFRetain(formatDescription) : NULL;
	_enabled = YES;
	return self;
}

- (void) dealloc {
	[_mediaType release];
	if (_formatDescription)
		CFRelease(_formatDescription);
	[super dealloc];
}

- (AVCaptureInput *) input {
	return _input;
}

- (AVMediaType) mediaType {
	return _mediaType;
}

- (CMFormatDescriptionRef) formatDescription {
	return _formatDescription;
}

- (BOOL) isEnabled {
	return _enabled;
}

- (void) setEnabled: (BOOL) enabled {
	_enabled = enabled;
}

@end
