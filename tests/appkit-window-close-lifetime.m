// CFLAGS: -framework AppKit
// Closing and freeing windows the way Microsoft Teams' sign-in window (OneAuth, a WKWebView
// in a window run as a modal session) does. Observed on macOS 27.2.1:
//  - performClose: on the window of a modal session asks the delegate and closes the window;
//    the session keeps running (the app stops it), NSApp.modalWindow is still the window.
//  - NSWindow's delegate is weak: once the delegate is freed, -delegate is nil and the window
//    does not message it.
//  - When a window is freed, its views are told they leave the window and may call back into
//    the window (WebKit unregisters its separator tracking adapter, asks for the undo manager).
//  - +[NSMenuItem standardQuickLookMenuItem] returns a new QLPreviewMenuItem (an NSMenuItem
//    subclass) titled "Preview", with action _openPreview and itself as target.
// Built without ARC so that the delegate and the window are freed at known points.
// Expected output: PASS, exit 0 (also on macOS). Needs a display (X11 under Darling).
#import <AppKit/AppKit.h>
#include <stdio.h>

static int closes;

@interface Delegate : NSObject <NSWindowDelegate>
@end
@implementation Delegate
- (BOOL) windowShouldClose: (NSWindow *) window { return YES; }
- (void) windowWillClose: (NSNotification *) note { closes++; }
- (NSUndoManager *) windowWillReturnUndoManager: (NSWindow *) window { return nil; }
@end

static int callbacks, viewDeallocs;

// Calls back into its window as it leaves it.
@interface CallbackView : NSView
@end
@implementation CallbackView
- (void) viewWillMoveToWindow: (NSWindow *) newWindow {
    NSWindow *window = [self window];
    if (window != nil && newWindow == nil) {
        [self undoManager];
        [window title];
        [window delegate];
        callbacks++;
    }
    [super viewWillMoveToWindow: newWindow];
}
- (void) dealloc {
    viewDeallocs++;
    [super dealloc];
}
@end

static NSWindow *newWindow(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect: NSMakeRect(100, 100, 200, 100)
                                                   styleMask: NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                     backing: NSBackingStoreBuffered
                                                       defer: NO];
    [window setReleasedWhenClosed: NO];
    return window;
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy: NSApplicationActivationPolicyAccessory];

        // performClose: in a modal session (in a pool of its own: reading the weak delegate
        // autoreleases it, which would keep it alive past its release below)
        Delegate *delegate = [Delegate new];
        NSWindow *window;
        @autoreleasepool {
        window = newWindow();
        [window setDelegate: delegate];
        NSModalSession session = [NSApp beginModalSessionForWindow: window];
        [NSApp runModalSession: session];
        [window performClose: nil];
        NSModalResponse response = [NSApp runModalSession: session];
        if (closes != 1 || [window isVisible] || [NSApp modalWindow] != window || response != NSModalResponseContinue) {
            printf("FAIL: performClose: closes %d visible %d modal %d response %ld\n", closes, [window isVisible],
                   [NSApp modalWindow] == window, (long) response);
            return 1;
        }
        [NSApp endModalSession: session];
        }

        // a window that outlives its delegate, with a view that calls back as the window goes
        @autoreleasepool {
            CallbackView *view = [[CallbackView alloc] initWithFrame: NSMakeRect(0, 0, 50, 50)];
            [[window contentView] addSubview: view];
            [view release];
            [delegate release];
            if ([window delegate] != nil) {
                printf("FAIL: delegate not nil after it was freed\n");
                return 1;
            }
            [view undoManager];
            [window release];
        }
        // AppKit may free the window a little later, from the event loop (Darling does)
        @autoreleasepool {
            NSDate *until = [NSDate dateWithTimeIntervalSinceNow: 0.3];
            while ([until timeIntervalSinceNow] > 0)
                [NSApp nextEventMatchingMask: NSEventMaskAny untilDate: until inMode: NSDefaultRunLoopMode dequeue: YES];
        }
        if (viewDeallocs != 1 || callbacks > 1) {
            printf("FAIL: %d view callbacks, %d view deallocations after the window was released\n", callbacks, viewDeallocs);
            return 1;
        }

        // Quick Look menu item
        NSMenuItem *item = [NSMenuItem performSelector: @selector(standardQuickLookMenuItem)];
        Class itemClass = NSClassFromString(@"QLPreviewMenuItem");
        if (item == nil || itemClass == nil || ![item isKindOfClass: itemClass] || [itemClass superclass] != [NSMenuItem class] ||
            ![[item title] isEqualToString: @"Preview"] || [item action] != NSSelectorFromString(@"_openPreview") ||
            [item target] != item) {
            printf("FAIL: standardQuickLookMenuItem %s [%s] action %s\n", item ? object_getClassName(item) : "nil",
                   [[item title] UTF8String], item ? sel_getName([item action]) : "-");
            return 1;
        }
        if ([NSMenuItem performSelector: @selector(standardQuickLookMenuItem)] == item) {
            printf("FAIL: same Quick Look item twice\n");
            return 1;
        }
        printf("PASS\n");
    }
    return 0;
}
