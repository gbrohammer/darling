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

@implementation AVCaptureOutput {
	NSMutableArray<AVCaptureConnection *> *_connections;
}

- (instancetype) init {
	if (!(self = [super init]))
		return nil;
	_connections = [NSMutableArray new];
	return self;
}

- (void) dealloc {
	[_connections release];
	[super dealloc];
}

- (NSArray<AVCaptureConnection *> *) connections {
	@synchronized (_connections) {
		return [[_connections copy] autorelease];
	}
}

- (AVCaptureConnection *) connectionWithMediaType: (AVMediaType) mediaType {
	for (AVCaptureConnection *connection in [self connections]) {
		for (AVCaptureInputPort *port in connection.inputPorts) {
			if ([port.mediaType isEqualToString: mediaType])
				return connection;
		}
	}
	return nil;
}

- (BOOL) _acceptsMediaType: (AVMediaType) mediaType {
	return NO;
}

- (void) _addConnection: (AVCaptureConnection *) connection {
	@synchronized (_connections) {
		[_connections addObject: connection];
	}
}

- (void) _removeConnection: (AVCaptureConnection *) connection {
	@synchronized (_connections) {
		[_connections removeObjectIdenticalTo: connection];
	}
}

- (void) _startCapturing {
}

- (void) _stopCapturing {
}

@end
