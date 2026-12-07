# The dock, the app grid and launcher entries.

file(GLOB sources CONFIGURE_DEPENDS *.swift)

cacao_shell_add_executable(CacaoDock PARSE_AS_LIBRARY ${sources})

target_link_libraries(CacaoDock PRIVATE
  CacaoShellKit
  CacaoDrawing
  Cacao
  CacaoSDL
  CacaoDBusMenu
  DBus)

# The compositor's window list, polled from the app's loop, and minimize
# targets and Exposé over the dock protocol.
if(CMAKE_SYSTEM_NAME STREQUAL Linux)
  target_link_libraries(CacaoDock PRIVATE
    CToplevelList
    CDockClient
    CacaoHost)
endif()
