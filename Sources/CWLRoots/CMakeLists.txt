# The thin C shim over wlroots. Linked into the compositor, so it isn't
# installed. wlroots 0.20 or 0.18 builds it; the calls that differ are behind
# CWL_WLR_AT_LEAST in server.h.

find_package(PkgConfig REQUIRED)
pkg_search_module(WLROOTS REQUIRED IMPORTED_TARGET wlroots-0.20 wlroots-0.18)
pkg_check_modules(WAYLAND_SERVER REQUIRED IMPORTED_TARGET wayland-server)
pkg_check_modules(XKBCOMMON REQUIRED IMPORTED_TARGET xkbcommon)
# wlroots' own way to mice and touchpads, set directly by the settings.
pkg_check_modules(LIBINPUT REQUIRED IMPORTED_TARGET libinput)

add_library(CWLRoots STATIC
  animation.c
  appmenu.c
  blur.c
  capture.c
  corners.c
  dock.c
  expose.c
  idle.c
  layer.c
  lock.c
  pointers.c
  protocols.c
  screens.c
  server.c
  shadow.c
  snapshot.c
  spaces.c
  status_item.c
  text_input.c
  titlebar.c
  toplevel.c
  xwayland.c)

target_compile_definitions(CWLRoots PRIVATE
  WLR_USE_UNSTABLE)

# The public header includes nothing from wlroots, so Swift sees only it.
target_include_directories(CWLRoots
  PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/include
  PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR})

# SceneFX has the scene API's names, so it's linked before wlroots: the
# first of the two is the one used.
if(CACAO_SHELL_SCENEFX)
  pkg_check_modules(SCENEFX REQUIRED IMPORTED_TARGET scenefx-0.3)
  target_compile_definitions(CWLRoots PRIVATE CACAO_SCENEFX)
  target_link_libraries(CWLRoots PRIVATE PkgConfig::SCENEFX)
endif()

target_link_libraries(CWLRoots PRIVATE
  CShellProtocols
  PkgConfig::WLROOTS
  PkgConfig::WAYLAND_SERVER
  PkgConfig::XKBCOMMON
  PkgConfig::LIBINPUT
  # The shadow's falloff.
  m)
