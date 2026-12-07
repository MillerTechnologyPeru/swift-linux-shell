# The lock screen's check of a password, through PAM. Linked into the lock
# screen, so it isn't installed.

find_library(PAM_LIBRARY pam REQUIRED)
find_path(PAM_INCLUDE_DIR security/pam_appl.h REQUIRED)

add_library(CPAM STATIC
  pam.c)

target_include_directories(CPAM
  PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/include
  PRIVATE
    ${PAM_INCLUDE_DIR})

target_link_libraries(CPAM PRIVATE
  ${PAM_LIBRARY})
