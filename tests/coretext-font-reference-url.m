// CFLAGS: -framework CoreText -framework CoreFoundation -framework Foundation
// Every installed font has a reference URL (kCTFontReferenceURLAttribute), the URL of
// its file: the system UI font, a font made by name, and the fallback fonts
// CTFontCreateForString picks for other scripts. WebKit reads it for each font a page
// draws with and passes it to CFURLGetString without a NULL check (a web process
// crashed on Microsoft's sign-in page). Observed on macOS 27.2.1.
// Expected output: PASS, exit 0 (also on macOS).
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#include <stdio.h>

// Private (declared in WebKit's Source/WebCore/PAL/pal/spi/cocoa/CoreTextSPI.h).
extern const CFStringRef kCTFontReferenceURLAttribute;

static int failures;

static void checkFont(const char *what, CTFontRef font) {
    if (font == NULL) { printf("FAIL: %s: no font\n", what); failures++; return; }
    CFURLRef url = CTFontCopyAttribute(font, kCTFontReferenceURLAttribute);
    CFStringRef name = CTFontCopyPostScriptName(font);
    if (url == NULL || CFGetTypeID(url) != CFURLGetTypeID() || !CFURLCopyFileSystemPath(url, kCFURLPOSIXPathStyle)) {
        printf("FAIL: %s (%s): no reference URL\n", what, [(NSString *) name UTF8String]);
        failures++;
    }
    if (url) CFRelease(url);
    if (name) CFRelease(name);
}

int main(void) {
    @autoreleasepool {
        CTFontRef system = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 13, NULL);
        checkFont("system UI font", system);
        CTFontRef helvetica = CTFontCreateWithName(CFSTR("Helvetica"), 13, NULL);
        checkFont("Helvetica", helvetica);
        NSString *samples[] = { @"مرحبا", @"你好", @"Привет" };
        const char *names[] = { "Arabic fallback", "Chinese fallback", "Cyrillic fallback" };
        for (int i = 0; i < 3; i++) {
            CTFontRef fallback = CTFontCreateForString(system, (CFStringRef) samples[i], CFRangeMake(0, [samples[i] length]));
            checkFont(names[i], fallback);
            if (fallback) CFRelease(fallback);
        }
        // A copy with a weight variation (WebKit makes one for each font-weight a page
        // uses): it has the URL too, and keeps the PostScript name of the font it was made
        // from (macOS 27.2.1: .SFNS-Regular at wght 600 is still .SFNS-Regular).
        // The first variable font among the system font and fonts Linux distributions ship.
        CTFontRef variable = NULL;
        CTFontRef candidates[] = { system, CTFontCreateWithName(CFSTR("Adwaita Sans"), 13, NULL),
                                   CTFontCreateWithName(CFSTR("Inter"), 13, NULL), CTFontCreateWithName(CFSTR("Cantarell"), 13, NULL) };
        for (int i = 0; i < 4 && variable == NULL; i++) {
            CFArrayRef axes = CTFontCopyVariationAxes(candidates[i]);
            if (axes != NULL && CFArrayGetCount(axes) > 0)
                variable = candidates[i];
            if (axes) CFRelease(axes);
        }
        if (variable == NULL) {
            printf("FAIL: no variable font to test with\n");
            failures++;
            variable = system;
        }
        CFStringRef baseName = CTFontCopyPostScriptName(variable);
        for (int weight = 300; weight <= 700; weight += 200) {
            NSDictionary *attributes = @{ (id) kCTFontVariationAttribute: @{ @(0x77676874): @(weight) } };
            CTFontDescriptorRef descriptor = CTFontDescriptorCreateWithAttributes((CFDictionaryRef) attributes);
            CTFontRef variant = CTFontCreateCopyWithAttributes(variable, 13, NULL, descriptor);
            checkFont("variable font with a weight variation", variant);
            CFStringRef name = variant ? CTFontCopyPostScriptName(variant) : NULL;
            if (name == NULL || !CFEqual(name, baseName)) {
                printf("FAIL: variation copy is named %s, not %s\n", [(NSString *) name UTF8String], [(NSString *) baseName UTF8String]);
                failures++;
            }
            if (name) CFRelease(name);
            if (variant) CFRelease(variant);
            CFRelease(descriptor);
        }
        CFRelease(baseName);
        CFRelease(system);
        CFRelease(helvetica);
    }
    if (failures == 0) printf("PASS\n");
    return failures != 0;
}
