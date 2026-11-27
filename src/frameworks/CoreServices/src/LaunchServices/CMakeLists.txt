set(SUBFRAMEWORK_VERSION "A")

# LSHostOpenBus.c talks to the host's libdbus-1 (through the wrapper in
# src/native) and needs its headers.
find_package(PkgConfig REQUIRED)
pkg_check_modules(PC_DBUS REQUIRED dbus-1)
include_directories(${PC_DBUS_INCLUDE_DIRS})

generate_sdk_subframework(LaunchServices
	BASE_PATH ${coreservices_sdk_path}
	VERSION ${SUBFRAMEWORK_VERSION}
	HEADER "../../include/LaunchServices"
)

add_framework(LaunchServices
	FAT
	CURRENT_VERSION
	VERSION ${SUBFRAMEWORK_VERSION}
	PARENT "CoreServices"

	SOURCES
		IconsCore.c
		LaunchServices.c
		LaunchServices.cpp
		LSApplicationProxy.m
		LSBundleProxy.m
		LSApplicationWorkspace.m
		LSRunning.m
		constants.c
		LSHostOpen.c
		LSHostOpenURL.c
		LSHostOpenBus.c
		LSInfo.m
		LSOpen.m
		UTType.m

	DEPENDENCIES
		CoreFoundation
		Foundation
		cxx
		icucore
		system
		bsm.0
		CarbonCore
		AE
		FMDB
		darling_dbus_loader
)

add_subdirectory(launchservicesd)

# Programs built against the macOS SDK bind NSUserActivity to CoreServices, which on
# macOS exports it through LaunchServices. Darling implements the class in Foundation, so
# LaunchServices re-exports Foundation's class instead of defining a second one. The
# names are those of the Objective-C 2 runtime (x86_64, arm64); i386 has no such symbols.
foreach(arch x86_64 arm64)
	if (arch IN_LIST DARLING_ARCHS)
		set_property(TARGET LaunchServices APPEND_STRING PROPERTY LINK_FLAGS
			" -Xarch_${arch} -Wl,-reexported_symbols_list,${CMAKE_CURRENT_SOURCE_DIR}/reexport_foundation_objc2.exp")
	endif()
endforeach()
