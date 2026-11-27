project(libaks)

include_directories(${CMAKE_CURRENT_SOURCE_DIR}/include)

# The keychain key lives in the desktop's secret store, reached over the session bus
# through Darling's libdbus wrapper (src/libdarlingdbus).
add_darling_static_library(aks SOURCES libaks.c aks_secret_service.c)
target_link_libraries(aks darling_dbus_loader)
