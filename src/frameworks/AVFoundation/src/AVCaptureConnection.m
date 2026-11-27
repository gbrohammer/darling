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

@implementation AVCaptureConnection {
	NSArray<AVCaptureInputPort *> *_inputPorts;
	AVCaptureOutput *_output; // not retained: the output owns its connections
	BOOL _enabled;
	BOOL _automaticallyAdjustsVideoMirroring;
	BOOL _videoMirrored;
	CMTime _videoMinFrameDuration, _videoMaxFrameDuration;
}

- (instancetype) initWithInputPorts: (NSArray<AVCaptureInputPort *> *) ports output: (AVCaptureOutput *) output {
	if (!(self = [super init]))
		return nil;
	_inputPorts = [ports copy];
	_output = output;
	_enabled = YES;
	_automaticallyAdjustsVideoMirroring = YES;
	_videoMinFrameDuration = kCMTimeInvalid;
	_videoMaxFrameDuration = kCMTimeInvalid;
	return self;
}

- (void) dealloc {
	[_inputPorts release];
	[super dealloc];
}

- (NSArray<AVCaptureInputPort *> *) inputPorts {
	return _inputPorts;
}

- (AVCaptureOutput *) output {
	return _output;
}

- (BOOL) isEnabled {
	return _enabled;
}

- (void) setEnabled: (BOOL) enabled {
	_enabled = enabled;
}

- (BOOL) isActive {
	return _enabled;
}

- (BOOL) isVideoMinFrameDurationSupported {
	return YES;
}

- (BOOL) isVideoMaxFrameDurationSupported {
	return YES;
}

- (CMTime) videoMinFrameDuration {
	return _videoMinFrameDuration;
}

// The deprecated way to set the frame rate: it sets the device's.
- (void) setVideoMinFrameDuration: (CMTime) duration {
	_videoMinFrameDuration = duration;
	for (AVCaptureInputPort *port in _inputPorts) {
		if ([port.input isKindOfClass: [AVCaptureDeviceInput class]])
			[[(AVCaptureDeviceInput *) port.input device] setActiveVideoMinFrameDuration: duration];
	}
}

- (CMTime) videoMaxFrameDuration {
	return _videoMaxFrameDuration;
}

- (void) setVideoMaxFrameDuration: (CMTime) duration {
	_videoMaxFrameDuration = duration;
}

- (BOOL) isVideoMirroringSupported {
	return YES;
}

- (BOOL) automaticallyAdjustsVideoMirroring {
	return _automaticallyAdjustsVideoMirroring;
}

- (void) setAutomaticallyAdjustsVideoMirroring: (BOOL) flag {
	_automaticallyAdjustsVideoMirroring = flag;
}

- (BOOL) isVideoMirrored {
	return _videoMirrored;
}

- (void) setVideoMirrored: (BOOL) mirrored {
	_videoMirrored = mirrored;
}

@end
