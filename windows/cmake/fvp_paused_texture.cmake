# The patch synchronizes paused texture copies and restores decoded seek frames.
if(NOT TARGET fvp_plugin)
  return()
endif()

find_package(Git REQUIRED)
get_target_property(fvp_source_dir fvp_plugin SOURCE_DIR)
get_target_property(fvp_sources fvp_plugin SOURCES)
set(fvp_patch "${CMAKE_CURRENT_LIST_DIR}/fvp_paused_texture.patch")
set(fvp_patch_dir "${CMAKE_CURRENT_BINARY_DIR}/fvp-paused-texture")
set(fvp_patched_source "${fvp_patch_dir}/fvp_plugin.cpp")
set(fvp_patched_callbacks "${fvp_patch_dir}/callbacks.cpp")

# Work on a build-directory copy because the plugin symlink points to Pub's cache.
file(MAKE_DIRECTORY "${fvp_patch_dir}")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${fvp_patch}")
configure_file("${fvp_source_dir}/fvp_plugin.cpp" "${fvp_patched_source}" COPYONLY)
configure_file("${fvp_source_dir}/../lib/src/callbacks.cpp" "${fvp_patched_callbacks}" COPYONLY)
execute_process(
  COMMAND "${CMAKE_COMMAND}" -E env "GIT_CEILING_DIRECTORIES=${CMAKE_CURRENT_BINARY_DIR}"
          "${GIT_EXECUTABLE}" apply --no-index "${fvp_patch}"
  WORKING_DIRECTORY "${fvp_patch_dir}"
  RESULT_VARIABLE fvp_patch_result
  ERROR_VARIABLE fvp_patch_error)
if(NOT fvp_patch_result EQUAL 0)
  message(FATAL_ERROR "Unable to apply the Windows FVP texture patch: ${fvp_patch_error}")
endif()

list(REMOVE_ITEM fvp_sources "fvp_plugin.cpp")
list(REMOVE_ITEM fvp_sources "../lib/src/callbacks.cpp")
list(APPEND fvp_sources "${fvp_patched_source}" "${fvp_patched_callbacks}")
set_property(TARGET fvp_plugin PROPERTY SOURCES "${fvp_sources}")
target_include_directories(fvp_plugin PRIVATE
  "${fvp_source_dir}"
  "${fvp_source_dir}/../lib/src"
  "${CMAKE_CURRENT_LIST_DIR}")
