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

@implementation AVCaptureDeviceInput {
	AVCaptureDevice *_device;
	NSArray<AVCaptureInputPort *> *_ports;
}

+ (instancetype) deviceInputWithDevice: (AVCaptureDevice *) device error: (NSError **) outError {
	return [[[self alloc] initWithDevice: device error: outError] autorelease];
}

- (instancetype) initWithDevice: (AVCaptureDevice *) device error: (NSError **) outError {
	if (!(self = [super init]))
		return nil;
	if (![device hasMediaType: AVMediaTypeVideo] || !device.connected) {
		if (outError)
			*outError = [NSError errorWithDomain: @"AVFoundationErrorDomain" code: -11814 // AVErrorDeviceNotConnected
			                            userInfo: @{NSLocalizedDescriptionKey : @"Cannot Record"}];
		[self release];
		return nil;
	}
	_device = [device retain];
	AVCaptureInputPort *port = [[AVCaptureInputPort alloc] _initWithInput: self mediaType: AVMediaTypeVideo
	                                                    formatDescription: [device.activeFormat formatDescription]];
	_ports = [@[port] retain];
	[port release];
	return self;
}

- (void) dealloc {
	[_device release];
	[_ports release];
	[super dealloc];
}

- (AVCaptureDevice *) device {
	return _device;
}

- (NSArray<AVCaptureInputPort *> *) ports {
	return _ports;
}

- (NSString *) description {
	return [NSString stringWithFormat: @"<AVCaptureDeviceInput: %p [%@]>", self, _device.localizedName];
}

@end
