// CFLAGS: -fobjc-arc -framework AppKit
// +[NSMenuItem writingToolsItems] (macOS 15): one "Writing Tools" item with a submenu whose
// items send showWritingTools:; each call returns new items. Microsoft Teams builds its Edit
// menu with it. Observed on macOS 27.2.1 (there the submenu has 15 items; Darling has no
// Writing Tools and offers "Show Writing Tools" only).
// Expected output: PASS, exit 0 (also on macOS).
#import <AppKit/AppKit.h>
#include <stdio.h>

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSArray<NSMenuItem *> *items = [NSMenuItem writingToolsItems];
        if (items.count != 1) { printf("FAIL: %lu items\n", (unsigned long)items.count); return 1; }
        NSMenuItem *item = items[0];
        if (![item.title isEqualToString:@"Writing Tools"] || item.isSeparatorItem || item.submenu == nil) {
            printf("FAIL: item [%s] submenu %p\n", item.title.UTF8String, (__bridge void *)item.submenu);
            return 1;
        }
        NSMenuItem *first = item.submenu.itemArray.firstObject;
        if (![first.title isEqualToString:@"Show Writing Tools"] || first.action != @selector(showWritingTools:)) {
            printf("FAIL: first submenu item [%s]\n", first.title.UTF8String);
            return 1;
        }
        if ([NSMenuItem writingToolsItems][0] == item) { printf("FAIL: same item twice\n"); return 1; }
        printf("PASS\n");
    }
    return 0;
}
