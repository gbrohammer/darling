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

// The standard About panel with options that leave some keys out: each missing one falls back to the bundle's
// value instead of raising. Microsoft Teams' About menu item passes options without "Copyright", and the panel
// set a nil string value (NSInvalidArgumentException, Teams aborted). Also -[NSMenu menuBarHeight], which the
// About panel of Teams' WebView (Microsoft Edge) uses. Needs a display.
// Prints PASS/FAIL lines; the exit code is the number of failures.

#import <AppKit/AppKit.h>
#include <stdio.h>

static int failures;
#define CHECK(cond, ...) do { if (cond) printf("PASS: "); else { printf("FAIL: "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static void collect(NSView *view, NSMutableArray *texts)
{
	for (NSView *sub in [view subviews]) {
		if ([sub isKindOfClass: [NSTextField class]])
			[texts addObject: [(NSTextField *) sub stringValue]];
		collect(sub, texts);
	}
}

static BOOL show(NSDictionary *options)
{
	@try {
		[NSApp orderFrontStandardAboutPanelWithOptions: options];
		return YES;
	} @catch (NSException *e) {
		printf("  %s: %s\n", [[e name] UTF8String], [[e reason] UTF8String]);
		return NO;
	}
}

int main(void)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	@autoreleasepool {
		[NSApplication sharedApplication];
		CHECK(show(@{ @"ApplicationVersion": @"1.0" }), "options without Copyright");
		CHECK(show(@{ @"Copyright": @"(c) test" }), "options without a version");
		NSAttributedString *credits = [[NSAttributedString alloc] initWithString: @"credits"];
		CHECK(show(@{ @"Credits": credits, @"ApplicationName": @"Test" }), "options with Credits only");
		CHECK(show(@{}), "empty options");
		CHECK(show(nil), "no options");
		// The texts, as macOS 27.2.1 shows them for an app with CFBundleShortVersionString = CFBundleVersion = 1.2 and
		// NSHumanReadableCopyright (this test's Info.plist when run as a bundle; skipped without one).
		NSString *shortVersion = [[NSBundle mainBundle] objectForInfoDictionaryKey: @"CFBundleShortVersionString"];
		NSString *copyright = [[NSBundle mainBundle] objectForInfoDictionaryKey: @"NSHumanReadableCopyright"];
		if (shortVersion && copyright) {
			show(@{ @"Version": @"" });
			NSMutableArray *texts = [NSMutableArray array];
			for (NSWindow *w in [NSApp windows])
				collect([w contentView], texts);
			NSString *plain = [NSString stringWithFormat: @"Version %@", shortVersion];
			CHECK([texts containsObject: plain], "Version = \"\" shows \"%s\" without a build", [plain UTF8String]);
			CHECK([texts containsObject: copyright], "the copyright line is Info.plist's NSHumanReadableCopyright");
		} else {
			printf("SKIP: texts (no Info.plist)\n");
		}
		// Microsoft Edge's About panel asks the main menu for the menu bar height (macOS: 30 there, 0 for others).
		NSMenu *main = [[NSMenu alloc] initWithTitle: @"Main"], *other = [[NSMenu alloc] initWithTitle: @"Other"];
		[NSApp setMainMenu: main];
		CHECK([main menuBarHeight] > 0 && [other menuBarHeight] == 0, "menuBarHeight: main menu %.1f, another %.1f",
		      [main menuBarHeight], [other menuBarHeight]);
	}
	printf(failures ? "FAILED %d\n" : "ALL PASSED\n", failures);
	return failures;
}
