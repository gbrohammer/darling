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

// The cameras of the desktop: the video sources of PipeWire, the desktop's media server, which AVFoundation's
// capture devices stand for. The host's libpipewire is reached through Darling's wrapper of it
// (/usr/lib/native/libpipewire.dylib, optional); without it there are no cameras.

#import <Foundation/Foundation.h>

// A capture mode of a camera: a frame size and the frame rates it delivers it at, uncompressed (from a raw
// format of the camera) or as JPEG pictures (MJPEG). Rates are frames per second, highest first.
@interface AVCaptureCameraMode : NSObject
@property (nonatomic) int width;
@property (nonatomic) int height;
@property (nonatomic, copy) NSArray<NSNumber *> *rawRates;
@property (nonatomic, copy) NSArray<NSNumber *> *mjpgRates;
@property (nonatomic) uint32_t rawFormat; // the SPA video format of the raw rates (YUY2, NV12, ...)
- (double) maxRate;
- (NSArray<NSNumber *> *) allRates;
@end

@interface AVCaptureCameraInfo : NSObject
@property (nonatomic, copy) NSString *uniqueID;     // as macOS: 0x<location><vendor><product>; stable for a camera on a port
@property (nonatomic, copy) NSString *localizedName;
@property (nonatomic, copy) NSString *modelID;
@property (nonatomic, copy) NSString *manufacturer;
@property (nonatomic) BOOL usb;
@property (nonatomic) uint32_t serial;              // the node's object.serial, what a stream targets
@property (nonatomic, copy) NSArray<AVCaptureCameraMode *> *modes; // largest first
@end

// A frame as the camera delivers it: packed or planar pixels in the raw format of the mode (stride bytes per
// row of the first plane), or one JPEG picture. hostTime is mach_absolute_time() when it arrived. Called on
// the backend's thread; the data is valid during the call only.
typedef void (^AVCaptureCameraFrameHandler)(const uint8_t *data, size_t size, int stride, BOOL mjpg,
                                             uint32_t rawFormat, int width, int height, uint64_t hostTime);

@interface AVCaptureCameraStream : NSObject
// Stops the frames; when it returns, the handler is not called any more.
- (void) stop;
@end

// Posted (on the main queue) when cameras come or go after the first enumeration; userInfo has the infos
// under "added" and the unique IDs under "removed".
extern NSString *const AVCaptureCameraBackendCamerasChangedNotification;

@interface AVCaptureCameraBackend : NSObject
// nil when PipeWire cannot be reached.
+ (instancetype) sharedBackend;
// The cameras now; the first call waits (briefly) for the media server's answer.
- (NSArray<AVCaptureCameraInfo *> *) cameras;
- (AVCaptureCameraStream *) startStreamForCamera: (AVCaptureCameraInfo *) camera
                                           width: (int) width
                                          height: (int) height
                                             fps: (double) fps
                                         handler: (AVCaptureCameraFrameHandler) handler;
@end
