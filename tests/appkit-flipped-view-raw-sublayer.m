// CFLAGS: -framework AppKit -framework QuartzCore
// Sublayers that an application adds to the layer of a flipped layer-backed view are in a
// top-down space, as WebKit's layer tree in its flipped hosting view expects: a sublayer at
// (0,0) is at the view's top-left, +y goes down. Points of a 10x10 sublayer at (0,0) converted
// to the content view's layer, values observed on macOS 27.2.1 (there the view layers are
// geometryFlipped where their flipping differs from the superview's; Darling places view
// layers itself and flips only the other sublayers, so geometryFlipped is not compared).
// Expected output: PASS, exit 0 (also on macOS). Needs a display (X11 under Darling).
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include <stdio.h>

@interface Flipped : NSView
@end
@implementation Flipped
- (BOOL) isFlipped { return YES; }
@end

static int failures;

static void checkSublayer(const char *what, NSView *host, CALayer *root, CGPoint top, CGPoint below) {
    CALayer *sub = [CALayer layer];
    sub.anchorPoint = CGPointZero;
    sub.position = CGPointZero;
    sub.bounds = CGRectMake(0, 0, 10, 10);
    [host.layer addSublayer: sub];
    CGPoint p = [sub convertPoint: CGPointMake(0, 0) toLayer: root];
    CGPoint q = [sub convertPoint: CGPointMake(0, 10) toLayer: root];
    if (!CGPointEqualToPoint(p, top) || !CGPointEqualToPoint(q, below)) {
        printf("FAIL %s: (0,0)->(%g,%g) (0,10)->(%g,%g), expected (%g,%g) (%g,%g)\n", what, p.x, p.y, q.x, q.y,
               top.x, top.y, below.x, below.y);
        failures++;
    }
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *w = [[NSWindow alloc] initWithContentRect: NSMakeRect(0, 0, 400, 300)
                                                  styleMask: NSWindowStyleMaskBorderless
                                                    backing: NSBackingStoreBuffered
                                                      defer: NO];
        NSView *content = [[NSView alloc] initWithFrame: NSMakeRect(0, 0, 400, 300)];
        content.wantsLayer = YES;
        w.contentView = content;
        [w orderFront: nil];
        Flipped *outer = [[Flipped alloc] initWithFrame: NSMakeRect(50, 20, 300, 200)];
        outer.wantsLayer = YES;
        [content addSubview: outer];
        Flipped *inner = [[Flipped alloc] initWithFrame: NSMakeRect(10, 30, 200, 100)];
        inner.wantsLayer = YES;
        [outer addSubview: inner];
        NSView *plain = [[NSView alloc] initWithFrame: NSMakeRect(10, 30, 200, 100)];
        plain.wantsLayer = YES;
        [outer addSubview: plain];
        // WebKit's way: a hosting view given its own layer, then wantsLayer
        Flipped *hosting = [[Flipped alloc] initWithFrame: NSMakeRect(10, 30, 200, 100)];
        hosting.layer = [CALayer layer];
        hosting.wantsLayer = YES;
        [outer addSubview: hosting];
        [w displayIfNeeded];
        CALayer *root = content.layer;

        checkSublayer("plain content view", content, root, CGPointMake(0, 0), CGPointMake(0, 10));
        checkSublayer("flipped view in a plain one", outer, root, CGPointMake(50, 220), CGPointMake(50, 210));
        checkSublayer("flipped view in a flipped one", inner, root, CGPointMake(60, 190), CGPointMake(60, 180));
        checkSublayer("plain view in a flipped one", plain, root, CGPointMake(60, 90), CGPointMake(60, 100));
        checkSublayer("hosting layer of a flipped view in a flipped one", hosting, root, CGPointMake(60, 190), CGPointMake(60, 180));
        if (failures == 0)
            printf("PASS\n");
    }
    return failures != 0;
}
