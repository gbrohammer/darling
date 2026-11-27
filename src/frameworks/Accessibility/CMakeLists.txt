project(Accessibility)

remove_sdk_framework(Accessibility)

set(DYLIB_COMPAT_VERSION "1.0.0")
set(DYLIB_CURRENT_VERSION "1.0.0")

set(FRAMEWORK_VERSION "A")

generate_sdk_framework(Accessibility
    VERSION ${FRAMEWORK_VERSION}
    HEADER "include/Accessibility"
)

# The framework exists only for 64-bit processes on macOS, so no 32-bit slice is built.
set(DARLING_LIB_64BIT_ONLY TRUE)

# The target "Accessibility" is already src/libaccessibility (/usr/lib/libAccessibility.dylib).
add_framework(Accessibility
	CURRENT_VERSION
	VERSION ${FRAMEWORK_VERSION}
	TARGET_NAME Accessibility_framework

	SOURCES
		src/AXCustomContent.m
		src/AXSettings.m

	DEPENDENCIES
		system
		objc
		Foundation
)
