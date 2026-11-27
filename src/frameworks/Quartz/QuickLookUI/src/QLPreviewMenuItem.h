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

#import <AppKit/AppKit.h>
#import <QuickLookUI/QLPreviewItem.h>

// Private: the Quick Look item of an immediate-action (force click) menu, which
// +[NSMenuItem standardQuickLookMenuItem] returns. The delegate protocol and the
// properties follow WebKit's open source (Source/WebCore/PAL/pal/spi/mac/QuickLookMacSPI.h);
// the class hierarchy, the title and the action were observed on macOS 27.

typedef NS_ENUM(NSInteger, QLPreviewStyle) {
    QLPreviewStyleStandaloneWindow,
    QLPreviewStylePopover
};

@protocol QLPreviewMenuItemDelegate <NSObject>
@optional
- (NSView *) menuItem: (NSMenuItem *) menuItem viewAtScreenPoint: (NSPoint) screenPoint;
- (id<QLPreviewItem>) menuItem: (NSMenuItem *) menuItem previewItemAtPoint: (NSPoint) point;
- (NSRectEdge) menuItem: (NSMenuItem *) menuItem preferredEdgeForPoint: (NSPoint) point;
- (void) menuItemDidClose: (NSMenuItem *) menuItem;
- (NSRect) menuItem: (NSMenuItem *) menuItem itemFrameForPoint: (NSPoint) point;
- (NSSize) menuItem: (NSMenuItem *) menuItem maxSizeForPoint: (NSPoint) point;
@end

@interface QLPreviewMenuItem : NSMenuItem

@property (weak) id<QLPreviewMenuItemDelegate> delegate;
@property QLPreviewStyle previewStyle;
@property NSUInteger deepClickPhase;

- (void) close;

@end
