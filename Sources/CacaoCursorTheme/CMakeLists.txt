# Makes the cursor theme from the drawings in Data/cursors. It runs while
# the shell is built, so it isn't installed.

file(GLOB sources CONFIGURE_DEPENDS *.swift)

add_executable(CacaoCursorTheme ${sources})

target_link_libraries(CacaoCursorTheme PRIVATE
  CacaoDrawing)
