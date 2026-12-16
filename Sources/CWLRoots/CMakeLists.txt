# The thin C shim over wlroots. Linked into the compositor, so it isn't
# installed. wlroots 0.20 or 0.18 builds it; the calls that differ are behind
# CWL_WLR_AT_LEAST in server.h.

find_package(PkgConfig REQUIRED)
pkg_search_module(WLROOTS REQUIRED IMPORTED_TARGET wlroots-0.20 wlroots-0.18)
pkg_check_modules(WAYLAND_SERVER REQUIRED IMPORTED_TARGET wayland-server)
pkg_check_modules(XKBCOMMON REQUIRED IMPORTED_TARGET xkbcommon)
# wlroots' own way to mice and touchpads, set directly by the settings.
pkg_check_modules(LIBINPUT REQUIRED IMPORTED_TARGET libinput)
# The damage a screenshot asks a screen for.
pkg_check_modules(PIXMAN REQUIRED IMPORTED_TARGET pixman-1)

set(sources
  animation.c
  appmenu.c
  blur.c
  capture.c
  clipboard.c
  corners.c
  dock.c
  expose.c
  fade.c
  idle.c
  layer.c
  lock.c
  pointers.c
  protocols.c
  screens.c
  server.c
  shadow.c
  snapshot.c
  software.c
  spaces.c
  status_item.c
  text_input.c
  titlebar.c
  toplevel.c
  xwayland.c)

# Adds the shim as a static library.
function(cwlroots_add_library name)
  add_library(${name} STATIC ${sources})
  target_compile_definitions(${name} PRIVATE
    WLR_USE_UNSTABLE
    # Where the programs that may capture the screens are listed.
    CWL_DATADIR="${CMAKE_INSTALL_FULL_DATADIR}")
  # The public header includes nothing from wlroots, so Swift sees only it.
  target_include_directories(${name}
    PUBLIC
      ${CMAKE_CURRENT_SOURCE_DIR}/include
    PRIVATE
      ${CMAKE_CURRENT_SOURCE_DIR})
  # What comes before wlroots to the linker.
  target_link_libraries(${name} PRIVATE ${ARGN})
  target_link_libraries(${name} PRIVATE
    CShellProtocols
    PkgConfig::WLROOTS
    PkgConfig::WAYLAND_SERVER
    PkgConfig::XKBCOMMON
    PkgConfig::LIBINPUT
    PkgConfig::PIXMAN
    # The shadow's falloff.
    m)
endfunction()

cwlroots_add_library(CWLRoots)

# The same on SceneFX, for CacaoWindowServerEffects. SceneFX has the scene
# API's names, so it's linked before wlroots: the first of the two is the one
# used.
if(CACAO_SHELL_SCENEFX)
  pkg_check_modules(SCENEFX REQUIRED IMPORTED_TARGET scenefx-0.5)
  # Whether there is a GPU is asked of EGL.
  pkg_check_modules(EGL REQUIRED IMPORTED_TARGET egl)
  pkg_check_modules(GBM REQUIRED IMPORTED_TARGET gbm)
  cwlroots_add_library(CWLRootsEffects PkgConfig::SCENEFX PkgConfig::EGL PkgConfig::GBM)
  target_compile_definitions(CWLRootsEffects PRIVATE CACAO_SCENEFX)
endif()
