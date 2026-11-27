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

// An IOSurface's values belong to the surface: a value set through one handle is seen through a handle looked
// up from a Mach port, whether it was set before or after the lookup, and the other way round; removing one
// removes it everywhere (macOS 27.2.1). Microsoft Teams' video engine tags the frames it sends its renderer
// with values, which the renderer reads from its own handle. Prints PASS/FAIL lines; the exit code is the
// number of failures.

#include <IOSurface/IOSurface.h>
#include <stdio.h>

static int failures;
#define CHECK(cond, ...) do { if (cond) printf("PASS: "); else { printf("FAIL: "); failures++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static IOSurfaceRef createSurface(void)
{
	int width = 64, height = 48, bytesPerElement = 4;
	OSType format = 'BGRA';
	CFNumberRef w = CFNumberCreate(NULL, kCFNumberIntType, &width);
	CFNumberRef h = CFNumberCreate(NULL, kCFNumberIntType, &height);
	CFNumberRef b = CFNumberCreate(NULL, kCFNumberIntType, &bytesPerElement);
	CFNumberRef f = CFNumberCreate(NULL, kCFNumberSInt32Type, &format);
	const void *keys[] = { kIOSurfaceWidth, kIOSurfaceHeight, kIOSurfaceBytesPerElement, kIOSurfacePixelFormat };
	const void *values[] = { w, h, b, f };
	CFDictionaryRef properties = CFDictionaryCreate(NULL, keys, values, 4, &kCFTypeDictionaryKeyCallBacks,
		&kCFTypeDictionaryValueCallBacks);
	IOSurfaceRef surface = IOSurfaceCreate(properties);
	CFRelease(properties);
	CFRelease(w); CFRelease(h); CFRelease(b); CFRelease(f);
	return surface;
}

static int hasValue(IOSurfaceRef surface, CFStringRef key, CFTypeRef expected)
{
	CFTypeRef value = IOSurfaceCopyValue(surface, key);
	int same = value != NULL && expected != NULL && CFEqual(value, expected);
	if (value)
		CFRelease(value);
	return same;
}

int main(void)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	IOSurfaceRef surface = createSurface();
	CHECK(surface != NULL, "a surface is created");
	if (surface == NULL)
		return failures;

	IOSurfaceSetValue(surface, CFSTR("Before"), CFSTR("set before the port"));
	mach_port_t port = IOSurfaceCreateMachPort(surface);
	IOSurfaceRef lookedUp = IOSurfaceLookupFromMachPort(port);
	CHECK(lookedUp != NULL, "the surface is looked up from its Mach port");
	if (lookedUp == NULL)
		return failures;

	CHECK(hasValue(lookedUp, CFSTR("Before"), CFSTR("set before the port")), "the looked-up handle sees a value set before");
	IOSurfaceSetValue(surface, CFSTR("After"), CFSTR("x"));
	CHECK(hasValue(lookedUp, CFSTR("After"), CFSTR("x")), "and one set afterwards on the original");
	IOSurfaceSetValue(lookedUp, CFSTR("FromLookup"), CFSTR("y"));
	CHECK(hasValue(surface, CFSTR("FromLookup"), CFSTR("y")), "the original sees a value set on the looked-up handle");

	int number = 1014;
	CFNumberRef width = CFNumberCreate(NULL, kCFNumberIntType, &number);
	const void *keys[] = { CFSTR("Width"), CFSTR("Name") };
	const void *values[] = { width, CFSTR("frame") };
	CFDictionaryRef several = CFDictionaryCreate(NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks,
		&kCFTypeDictionaryValueCallBacks);
	IOSurfaceSetValues(surface, several);
	CHECK(hasValue(lookedUp, CFSTR("Width"), width) && hasValue(lookedUp, CFSTR("Name"), CFSTR("frame")),
	      "values set together are seen through the other handle");
	CFDictionaryRef all = IOSurfaceCopyAllValues(lookedUp);
	CHECK(all != NULL && CFDictionaryContainsKey(all, CFSTR("Before")) && CFDictionaryContainsKey(all, CFSTR("Width")),
	      "IOSurfaceCopyAllValues of the other handle has them");
	if (all)
		CFRelease(all);

	IOSurfaceRemoveValue(lookedUp, CFSTR("After"));
	CFTypeRef removed = IOSurfaceCopyValue(surface, CFSTR("After"));
	CHECK(removed == NULL, "a value removed through one handle is gone from the other");
	if (removed)
		CFRelease(removed);

	CFRelease(several);
	CFRelease(width);
	CFRelease(lookedUp);
	mach_port_deallocate(mach_task_self(), port);
	CFRelease(surface);
	printf(failures ? "FAILED %d\n" : "ALL PASSED\n", failures);
	return failures;
}
