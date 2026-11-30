project(ScreenCaptureKit)

remove_sdk_framework(ScreenCaptureKit)

set(DYLIB_COMPAT_VERSION "1.0.0")
set(DYLIB_CURRENT_VERSION "1.0.0")

set(FRAMEWORK_VERSION "A")

generate_sdk_framework(ScreenCaptureKit
    VERSION ${FRAMEWORK_VERSION}
    HEADER "include/ScreenCaptureKit"
)

# The framework exists only for 64-bit processes on macOS, so no 32-bit slice is built.
set(DARLING_LIB_64BIT_ONLY TRUE)

# Streams come from the desktop's screen cast portal (D-Bus, through the dbus wrapper of the host's libdbus-1)
# as PipeWire video (the host's libpipewire, looked up at run time; its headers and SPA's header-only C are
# needed to build), converted by the host's swscale (looked up at run time).
find_package(PkgConfig REQUIRED)
pkg_check_modules(PC_DBUS REQUIRED dbus-1)
pkg_check_modules(PIPEWIRE REQUIRED libpipewire-0.3)
find_package(FFmpeg REQUIRED)
include_directories(
    ${PC_DBUS_INCLUDE_DIRS}
    ${PIPEWIRE_INCLUDE_DIRS}
    ${FFMPEG_INCLUDE_DIR}
    # DarlingSessionBusAddress.h: the session bus address rules Darling's portal clients share
    ${CMAKE_SOURCE_DIR}/src/external/cocotron/CoreGraphics/WaylandSupport
)

add_framework(ScreenCaptureKit
    CURRENT_VERSION
    VERSION ${FRAMEWORK_VERSION}

    SOURCES
        src/ScreenCaptureKit.m
        src/SCKPortal.m
        src/SCKCapture.m

    DEPENDENCIES
        system
        objc
        Foundation
        CoreFoundation
        CoreGraphics
        CoreMedia
        CoreVideo
        IOSurface
        dbus
)
