# The login screen.

file(GLOB sources CONFIGURE_DEPENDS *.swift)

cacao_shell_add_executable(CacaoLogin PARSE_AS_LIBRARY ${sources})

target_link_libraries(CacaoLogin PRIVATE
  CacaoShellKit
  Cacao
  CacaoSDL
  DBus)
