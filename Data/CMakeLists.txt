# The session's data files: the portal backend's registration and D-Bus
# activation, and the sessions: on CacaoWindowServer, and on sway as a
# fallback.

# The settings service starts on demand under either name: the portal
# backend's, when xdg-desktop-portal first needs it, and its own, when the
# Settings app or the shell changes a setting.
foreach(service
    org.freedesktop.impl.portal.desktop.cacao
    org.pureswift.Cacao.Settings)
  configure_file(${service}.service.in
    ${CMAKE_CURRENT_BINARY_DIR}/${service}.service
    @ONLY)
  install(FILES
      ${CMAKE_CURRENT_BINARY_DIR}/${service}.service
    DESTINATION ${CMAKE_INSTALL_DATADIR}/dbus-1/services)
endforeach()

install(FILES
    cacao.portal
  DESTINATION ${CMAKE_INSTALL_DATADIR}/xdg-desktop-portal/portals)
install(FILES
    cacao-portals.conf
  DESTINATION ${CMAKE_INSTALL_DATADIR}/xdg-desktop-portal)

# The programs that may capture the screens and read the clipboard.
configure_file(screen-capture.allow
  ${CMAKE_CURRENT_BINARY_DIR}/screen-capture.allow
  @ONLY)
install(FILES
    ${CMAKE_CURRENT_BINARY_DIR}/screen-capture.allow
  DESTINATION ${CMAKE_INSTALL_DATADIR}/cacao)

# Screenshot, among the apps: the screenshot toolbar.
if(CACAO_SHELL_BUILD_APPS AND CMAKE_SYSTEM_NAME STREQUAL Linux)
  configure_file(org.pureswift.Cacao.Screenshot.desktop.in
    ${CMAKE_CURRENT_BINARY_DIR}/org.pureswift.Cacao.Screenshot.desktop
    @ONLY)
  install(FILES
      ${CMAKE_CURRENT_BINARY_DIR}/org.pureswift.Cacao.Screenshot.desktop
    DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
endif()

# The session on CacaoWindowServer, and on sway as a fallback.
install(FILES
    cacao.desktop
    cacao-sway.desktop
  DESTINATION ${CMAKE_INSTALL_DATADIR}/wayland-sessions)
install(PROGRAMS
    cacao-session
  DESTINATION ${CMAKE_INSTALL_BINDIR})
# cacao-session --sway looks for it here, under /usr.
install(FILES
    sway/config
  DESTINATION ${CMAKE_INSTALL_DATADIR}/cacao/sway)

# The login screen as greetd's greeter, in a window server of its own.
if(CACAO_SHELL_BUILD_APPS AND CMAKE_SYSTEM_NAME STREQUAL Linux)
  install(PROGRAMS
      cacao-greeter
    DESTINATION ${CMAKE_INSTALL_BINDIR})
endif()

# The lock screen's PAM service. Without it the lock screen asks as logging
# in at a console does. PAM reads /etc/pam.d whatever the prefix: the full
# path is /etc under a /usr prefix, where the relative one is /usr/etc.
if(CACAO_SHELL_BUILD_APPS AND CMAKE_SYSTEM_NAME STREQUAL Linux)
  install(FILES
      cacao-lockscreen.pam
    DESTINATION ${CMAKE_INSTALL_FULL_SYSCONFDIR}/pam.d
    RENAME cacao-lockscreen)
endif()

# The cursor theme, drawn from the drawings in cursors by CacaoCursorTheme.
# The tool is built for the system the shell runs on, so a cross build
# can't run it and leaves the theme out.
if(CMAKE_CROSSCOMPILING)
  message(STATUS "Cross compiling, so the Cacao cursor theme isn't made")
else()
  file(GLOB cursor_drawings CONFIGURE_DEPENDS cursors/*.svg)
  set(cursor_theme ${CMAKE_CURRENT_BINARY_DIR}/icons/Cacao)
  add_custom_command(
    OUTPUT ${cursor_theme}/index.theme
    COMMAND CacaoCursorTheme ${CMAKE_CURRENT_SOURCE_DIR}/cursors ${cursor_theme}
    DEPENDS CacaoCursorTheme cursors/cursors.conf ${cursor_drawings}
    COMMENT "Drawing the Cacao cursor theme"
    VERBATIM)
  add_custom_target(CacaoCursors ALL
    DEPENDS ${cursor_theme}/index.theme)
  install(DIRECTORY ${cursor_theme}
    DESTINATION ${CMAKE_INSTALL_DATADIR}/icons)
endif()
