/*
 This file is part of Darling.

 Copyright (C) 2017 Lubos Dolezel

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

#include <Foundation/Foundation.h>
#import <CoreMedia/CMTime.h>

@class AVCaptureInputPort, AVCaptureOutput;
@interface AVCaptureConnection : NSObject
- (instancetype) initWithInputPorts: (NSArray<AVCaptureInputPort *> *) ports output: (AVCaptureOutput *) output;
@property (readonly) NSArray<AVCaptureInputPort *> *inputPorts;
@property (readonly) AVCaptureOutput *output;
@property (getter=isEnabled) BOOL enabled;
@property (readonly, getter=isActive) BOOL active;
@property (readonly, getter=isVideoMinFrameDurationSupported) BOOL supportsVideoMinFrameDuration;
@property CMTime videoMinFrameDuration;
@property (readonly, getter=isVideoMaxFrameDurationSupported) BOOL supportsVideoMaxFrameDuration;
@property CMTime videoMaxFrameDuration;
@property (readonly, getter=isVideoMirroringSupported) BOOL supportsVideoMirroring;
@property BOOL automaticallyAdjustsVideoMirroring;
@property (getter=isVideoMirrored) BOOL videoMirrored;
@end
