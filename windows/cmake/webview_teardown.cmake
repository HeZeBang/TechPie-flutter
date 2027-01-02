# In version 0.6.0 the WebView manager owns a static compositor. Releasing
# it at DLL detach can call a dispatcher that Windows has already shut down.
# Use a build-local copy to release it with the last manager on its UI thread.
function(techpie_webview_teardown)
  set(plugin flutter_inappwebview_windows_plugin)
  if(NOT TARGET ${plugin})
    return()
  endif()
  get_target_property(root ${plugin} SOURCE_DIR)
  file(STRINGS "${root}/../pubspec.yaml" current_version REGEX "^version: 0[.]6[.]0$")
  if(NOT current_version)
    return()
  endif()
  get_target_property(sources ${plugin} SOURCES)
  set(relative "in_app_webview/in_app_webview_manager.cpp")
  set(original "${root}/${relative}")
  if(NOT EXISTS "${original}" OR NOT "${relative}" IN_LIST sources)
    return()
  endif()
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${original}")
  file(READ "${original}" source)
  set(start "    if (!rohelper_) {")
  set(stop "    UnregisterClass(windowClass_.lpszClassName, nullptr);")
  string(FIND "${source}" "${start}" has_start)
  string(FIND "${source}" "${stop}" has_stop)
  if(has_start EQUAL -1 OR has_stop EQUAL -1)
    message(WARNING "WebView source changed; skipping the 0.6.0 teardown workaround")
    return()
  endif()
  string(REPLACE "${start}" "    ++liveWebViewManagers;\n${start}" source "${source}")
  string(REPLACE "${stop}" "${stop}
    if (--liveWebViewManagers == 0) {
      valid_ = false;
      compositor_ = nullptr;
      graphics_context_.reset();
      dispatcher_queue_controller_ = nullptr;
      rohelper_.reset();
    }" source "${source}")
  set(output "${CMAKE_CURRENT_BINARY_DIR}/webview-teardown.cpp")
  file(GENERATE OUTPUT "${output}" CONTENT "static unsigned liveWebViewManagers = 0;\n${source}")
  list(REMOVE_ITEM sources "${relative}")
  set_property(TARGET ${plugin} PROPERTY SOURCES ${sources} "${output}")
  target_include_directories(${plugin} PRIVATE "${root}/in_app_webview")
endfunction()

techpie_webview_teardown()
