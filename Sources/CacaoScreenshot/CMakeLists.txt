# The screenshot tools: the overlay for the screenshot shortcuts, and what
# the screenshot portal runs.

file(GLOB sources CONFIGURE_DEPENDS *.swift)

cacao_shell_add_executable(CacaoScreenshot ${sources})

target_link_libraries(CacaoScreenshot PRIVATE
  ArgumentParser
  CacaoShellKit
  Cacao
  CacaoSDL
  DBus
  # The PNGs, through Cairo.
  Silica
  SilicaCairo)
