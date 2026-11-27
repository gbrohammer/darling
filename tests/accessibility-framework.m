// Copyright (C) 2026 Darling Developers
//
// Accessibility.framework:
// - AXCustomContent holds a label and a value, as plain or attributed strings,
//   and an importance; it is copyable and securely codable:
//   https://developer.apple.com/documentation/accessibility/axcustomcontent
// - AXAnimatedImagesEnabled and AXPrefersNonBlinkingTextInsertionIndicator give
//   the user's settings; Darling has no way to change them, so they report the
//   macOS defaults (animated images play, the insertion point blinks):
//   https://developer.apple.com/documentation/accessibility/axanimatedimagesenabled()
//   https://developer.apple.com/documentation/accessibility/axprefersnonblinkingtextinsertionindicator()
// (Chromium's ui/accessibility/platform/ax_platform_node_cocoa.mm and
// ui/native_theme/os_settings_provider_mac.mm use them.)

#import <Accessibility/Accessibility.h>
#include <stdio.h>

static int failures;
#define CHECK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); failures++; } } while (0)

int main(void)
{
	@autoreleasepool {
		AXCustomContent *content = [AXCustomContent customContentWithLabel:@"Description" value:@"A red button"];
		CHECK([content.label isEqualToString:@"Description"]);
		CHECK([content.value isEqualToString:@"A red button"]);
		CHECK([content.attributedLabel.string isEqualToString:@"Description"]);
		CHECK([content.attributedValue.string isEqualToString:@"A red button"]);
		CHECK(content.importance == AXCustomContentImportanceDefault);

		content.importance = AXCustomContentImportanceHigh;
		AXCustomContent *copy = [[content copy] autorelease];
		// a copy is the object itself, as on macOS 27.2.1
		CHECK(copy == content && copy.importance == AXCustomContentImportanceHigh);
		AXCustomContent *same = [AXCustomContent customContentWithLabel:@"Description" value:@"A red button"];
		same.importance = AXCustomContentImportanceHigh;
		CHECK([same isEqual:content]);

		NSAttributedString *label = [[[NSAttributedString alloc] initWithString:@"L"] autorelease];
		NSAttributedString *value = [[[NSAttributedString alloc] initWithString:@"V"] autorelease];
		AXCustomContent *attributed = [AXCustomContent customContentWithAttributedLabel:label attributedValue:value];
		CHECK([attributed.label isEqualToString:@"L"] && [attributed.value isEqualToString:@"V"]);

		CHECK([AXCustomContent supportsSecureCoding]);
		NSError *error = nil;
		NSData *data = [NSKeyedArchiver archivedDataWithRootObject:content requiringSecureCoding:YES error:&error];
		CHECK(data != nil);
		AXCustomContent *decoded = data ? [NSKeyedUnarchiver unarchivedObjectOfClass:[AXCustomContent class]
			fromData:data error:&error] : nil;
		CHECK([decoded isEqual:content]);

		CHECK(AXAnimatedImagesEnabled());
		CHECK(!AXPrefersNonBlinkingTextInsertionIndicator());
		// the notification names as observed on macOS 27.2.1
		CHECK([AXAnimatedImagesEnabledDidChangeNotification
			isEqualToString:@"com.apple.accessibility.reduce.motion.autoplay.animated.images.status"]);
		CHECK([AXPrefersNonBlinkingTextInsertionIndicatorDidChangeNotification
			isEqualToString:@"com.apple.accessibility.non.blinking.cursor.status"]);
	}
	printf(failures ? "FAILED\n" : "PASSED\n");
	return failures != 0;
}
