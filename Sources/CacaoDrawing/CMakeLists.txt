# The desktop's own vector drawings: reading them, drawing them at a size,
# and cursor files.
#
# Static, and not installed: the cursor theme tool runs while the shell is
# built, before any of its libraries are where a program finds them.

file(GLOB sources CONFIGURE_DEPENDS *.swift)

add_library(CacaoDrawing STATIC ${sources})

set_target_properties(CacaoDrawing PROPERTIES
  Swift_MODULE_NAME CacaoDrawing
  INTERFACE_INCLUDE_DIRECTORIES ${CMAKE_Swift_MODULE_DIRECTORY})
