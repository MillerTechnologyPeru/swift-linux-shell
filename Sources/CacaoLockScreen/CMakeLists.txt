# The lock screen.

file(GLOB sources CONFIGURE_DEPENDS *.swift)

cacao_shell_add_executable(CacaoLockScreen PARSE_AS_LIBRARY ${sources})

target_link_libraries(CacaoLockScreen PRIVATE
  CPAM
  CacaoShellKit
  Cacao
  CacaoSDL
  DBus)
