# The dock's client of the private dock protocol. Linked into the dock, so
# it isn't installed.

find_package(PkgConfig REQUIRED)
pkg_check_modules(WAYLAND_CLIENT REQUIRED IMPORTED_TARGET wayland-client)

add_library(CDockClient STATIC
  client.c)

target_include_directories(CDockClient
  PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/include
  PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR})

target_link_libraries(CDockClient PRIVATE
  PkgConfig::WAYLAND_CLIENT)
