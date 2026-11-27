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

#import "QLPreviewMenuItem.h"
#import <objc/runtime.h>

@implementation QLPreviewMenuItem {
    id _delegate; // weak, through objc_storeWeak
}

@synthesize previewStyle = _previewStyle;
@synthesize deepClickPhase = _deepClickPhase;

- (instancetype) init {
    self = [super initWithTitle: @"Preview" action: @selector(_openPreview) keyEquivalent: @""];
    if (self != nil)
        [self setTarget: self];
    return self;
}

- (void) dealloc {
    objc_storeWeak(&_delegate, nil);
    [super dealloc];
}

- (id) copyWithZone: (NSZone *) zone {
    QLPreviewMenuItem *copy = [super copyWithZone: zone];
    if ([copy target] == self)
        [copy setTarget: copy];
    copy->_delegate = nil;
    objc_storeWeak(&copy->_delegate, [self delegate]);
    copy->_previewStyle = _previewStyle;
    copy->_deepClickPhase = _deepClickPhase;
    return copy;
}

- (id<QLPreviewMenuItemDelegate>) delegate {
    return objc_loadWeak(&_delegate);
}

- (void) setDelegate: (id<QLPreviewMenuItemDelegate>) delegate {
    objc_storeWeak(&_delegate, delegate);
}

// Shows the item under the mouse. Darling has no Quick Look panel: the item's file or
// page is handed to the desktop's default application instead (NSWorkspace, which
// goes through LaunchServices to the Linux desktop).
- (void) _openPreview {
    id<QLPreviewMenuItemDelegate> delegate = [self delegate];
    NSPoint screenPoint = [NSEvent mouseLocation];
    NSPoint point = screenPoint;
    if ([delegate respondsToSelector: @selector(menuItem:viewAtScreenPoint:)]) {
        NSView *view = [delegate menuItem: self viewAtScreenPoint: screenPoint];
        NSWindow *window = [view window];
        if (window != nil) {
            NSRect rect = [window convertRectFromScreen: NSMakeRect(screenPoint.x, screenPoint.y, 0, 0)];
            point = [view convertPoint: rect.origin fromView: nil];
        }
    }
    id<QLPreviewItem> item = nil;
    if ([delegate respondsToSelector: @selector(menuItem:previewItemAtPoint:)])
        item = [delegate menuItem: self previewItemAtPoint: point];
    NSURL *url = [item previewItemURL];
    if (url == nil) {
        NSLog(@"QLPreviewMenuItem: nothing to preview (no preview item URL)");
    } else if (![[NSWorkspace sharedWorkspace] openURL: url]) {
        NSLog(@"QLPreviewMenuItem: the desktop could not open %@", url);
    }
    [self close];
}

// Ends the preview; the delegate is told the item closed.
- (void) close {
    id<QLPreviewMenuItemDelegate> delegate = [self delegate];
    if ([delegate respondsToSelector: @selector(menuItemDidClose:)])
        [delegate menuItemDidClose: self];
}

@end
