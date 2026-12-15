# The compositor: window policy in Swift over the CWLRoots shim.

file(GLOB sources CONFIGURE_DEPENDS *.swift)

# Adds the compositor over one of the shims.
function(add_window_server name shim)
  cacao_shell_add_executable(${name} ${sources})

  target_link_libraries(${name} PRIVATE
    CacaoShellKit
    ${shim}
    DBus
    # Title bars, drawn as Cacao draws its own.
    CacaoTokens
    CacaoRender
    CacaoDBus
    Silica
    SilicaCairo)
endfunction()

add_window_server(CacaoWindowServer CWLRoots)

# The one with rounded corners and blur, which CacaoWindowServer runs where
# there is OpenGL ES to draw them with: see EffectsServer.swift.
if(CACAO_SHELL_SCENEFX)
  add_window_server(CacaoWindowServerEffects CWLRootsEffects)
endif()
