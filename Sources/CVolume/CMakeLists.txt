# The menu bar's client of the sound server. Linked into the menu bar, so
# it isn't installed.

find_package(PkgConfig REQUIRED)
pkg_check_modules(PULSE REQUIRED libpulse)

add_library(CVolume STATIC
  volume.c)

target_include_directories(CVolume
  PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/include
  PRIVATE
    ${PULSE_INCLUDE_DIRS})

# The library alone: its pkg-config file also asks for -pthread, which the
# Swift compiler, linking the menu bar, doesn't take.
target_link_libraries(CVolume PRIVATE
  ${PULSE_LINK_LIBRARIES})
