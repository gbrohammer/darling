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

// The desktop's screen cast portal (org.freedesktop.portal.ScreenCast): the user picks what to share in the
// desktop's own dialog, and the portal hands out a PipeWire node per shared source. This is what a Wayland
// desktop lets an application capture; ScreenCaptureKit's streams and picker are built on it.

// The source types the portal can share (its SelectSources "types" bits).
enum {
	SCKPortalSourceMonitor = 1,
	SCKPortalSourceWindow = 2,
	SCKPortalSourceVirtual = 4,
};

// One shared source: its PipeWire node and what the portal says about it.
@interface SCKPortalStream : NSObject
@property (readonly) uint32_t nodeID;
@property (readonly) uint32_t sourceType;  // SCKPortalSource*, 0 when the portal does not say
@property (readonly) CGRect frame;         // position and size, in the compositor's logical pixels; empty if unknown
@end

@interface SCKPortalSession : NSObject
// Shows the desktop's dialog and waits for the user's choice: blocks, so never on the main thread. Returns nil
// with an SCStreamErrorDomain error when the user cancels (SCStreamErrorUserDeclined, as macOS answers without
// permission) or the portal is not there or fails (SCStreamErrorFailedToStart).
+ (instancetype) startWithSourceTypes: (uint32_t) types
                       cursorEmbedded: (BOOL) cursor
                                error: (NSError **) error;
// Every display the user allows, remembered by the desktop (persist_mode 2 and a restore token kept per
// application): the dialog comes the first time, later sessions are restored without asking.
+ (instancetype) startRememberedDisplaysWithCursorEmbedded: (BOOL) cursor error: (NSError **) error;
@property (readonly) NSArray<SCKPortalStream *> *streams;
// A new connection to the PipeWire remote that serves the streams (the caller closes it), or -1.
- (int) copyPipeWireDescriptor;
// Ends the session: the desktop stops sharing. Also done when the session is released.
- (void) close;
@end

NSError *SCKError(NSInteger code, NSString *description);
