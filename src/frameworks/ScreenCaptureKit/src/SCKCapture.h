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
#import <CoreGraphics/CGGeometry.h>
#import <CoreVideo/CoreVideo.h>

@class SCKPortalSession, SCKPortalStream;

// Where the shared content goes in a frame of the size asked for, as macOS places it (macOS 27.2.1): a display
// fills the frame, keeping its aspect ratio, centred; a window keeps its size at the top left when it fits and
// scalesToFit is off, and is scaled down to fit at the top left otherwise. Coordinates are even, for 4:2:0
// formats. Returns the scale of the content in the frame.
CGFloat SCKPlaceContent(int sourceWidth, int sourceHeight, int frameWidth, int frameHeight, BOOL window,
                        BOOL scalesToFit, int *x, int *y, int *width, int *height);

// What a frame shows: the pixel buffer and where the content is in it.
typedef void (^SCKFrameHandler)(CVPixelBufferRef image, CGRect placed, CGFloat contentScale, int sourceWidth,
                                int sourceHeight);

// The frames of one portal stream, read from PipeWire and converted to the pixel format and size asked for.
@interface SCKCapture : NSObject
- (instancetype) initWithSession: (SCKPortalSession *) session stream: (SCKPortalStream *) stream window: (BOOL) window;
// Connects to the stream and waits until it runs. The handler is called on the capture's own thread.
- (BOOL) startWithHandler: (SCKFrameHandler) handler error: (NSError **) error;
// The frame size and pixel format; 0 keeps the source's size. Takes effect with the next frame.
- (void) setWidth: (size_t) width height: (size_t) height pixelFormat: (OSType) pixelFormat scalesToFit: (BOOL) scalesToFit;
- (void) stop;
// Called once, on another thread, when the stream ends by itself: the user stopped sharing in the desktop, or
// the source went away.
@property (copy) void (^stopHandler)(void);
@end
