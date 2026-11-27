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

// What the capture classes (camera devices, sessions, inputs, outputs) know of each other.

#import <AVFoundation/AVCaptureDevice.h>
#import <AVFoundation/AVCaptureDeviceFormat.h>
#import <AVFoundation/AVFrameRateRange.h>
#import <AVFoundation/AVCaptureSession.h>
#import <AVFoundation/AVCaptureDeviceInput.h>
#import <AVFoundation/AVCaptureVideoDataOutput.h>
#import <AVFoundation/AVCaptureConnection.h>
#import "AVCaptureCameraBackend.h"

// Posted by a device when its active format or frame rate changed, so that running sessions apply it.
extern NSString *const AVCaptureDeviceActiveFormatDidChangeInternalNotification;

@interface AVCaptureDevice (Camera)
- (AVCaptureCameraInfo *) _camera;
// The frame rate the device captures at now: from the active minimum frame duration, else the format's highest.
- (double) _activeFrameRate;
@end

@interface AVFrameRateRange (Camera)
+ (instancetype) _rangeWithMinRate: (double) minRate maxRate: (double) maxRate;
@end

@interface AVCaptureDeviceFormat (Camera)
+ (instancetype) _formatWithMode: (AVCaptureCameraMode *) mode;
- (AVCaptureCameraMode *) _mode;
@end

@interface AVCaptureInputPort (Camera)
- (instancetype) _initWithInput: (AVCaptureInput *) input mediaType: (AVMediaType) mediaType
              formatDescription: (CMFormatDescriptionRef) formatDescription;
@end

@interface AVCaptureOutput (Camera)
- (BOOL) _acceptsMediaType: (AVMediaType) mediaType;
- (void) _addConnection: (AVCaptureConnection *) connection;
- (void) _removeConnection: (AVCaptureConnection *) connection;
// The session started (or reconfigured) and the output is to deliver what its connection brings; or stopped.
- (void) _startCapturing;
- (void) _stopCapturing;
@end
