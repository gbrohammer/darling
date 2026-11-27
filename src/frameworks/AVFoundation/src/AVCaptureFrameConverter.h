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

#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>

// Turns the frames of a camera (uncompressed, or JPEG pictures) into pixel buffers of the pixel format and size
// an output asks for, with the host's FFmpeg (avcodec decodes the pictures, swscale converts and scales). One
// converter per stream, used on one thread at a time.
@interface AVCaptureFrameConverter : NSObject
// The pixel formats an output can ask for, in the order macOS lists them.
+ (NSArray<NSNumber *> *) availablePixelFormats;
// The pixel buffer, or NULL when the frame cannot be converted. pixelFormat 0 is the default ('420v'); an
// output size of 0 is the frame's.
- (CVPixelBufferRef) copyPixelBufferFromData: (const uint8_t *) data
                                        size: (size_t) size
                                      stride: (int) stride
                                        mjpg: (BOOL) mjpg
                                   rawFormat: (uint32_t) rawFormat
                                       width: (int) width
                                      height: (int) height
                                 pixelFormat: (OSType) pixelFormat
                                 outputWidth: (int) outputWidth
                                outputHeight: (int) outputHeight CF_RETURNS_RETAINED;
@end
