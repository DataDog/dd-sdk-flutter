cmake_minimum_required(VERSION 3.14)
set(PROJECT_NAME "datadog_flutter_plugin_desktop")
project(${PROJECT_NAME} LANGUAGES CXX)
cmake_policy(VERSION 3.14...3.25)

# dd-sdk-cpp build options
set(DD_BUILD_SHARED ON CACHE BOOL "" FORCE)
set(DD_CRASH_MODE "noop" CACHE STRING "" FORCE)
set(DD_HTTP_USE_SYSTEM_LIBCURL OFF CACHE BOOL "" FORCE)

include(FetchContent)
FetchContent_Declare(dd-sdk-cpp
  GIT_REPOSITORY https://github.com/DataDog/dd-sdk-cpp.git
  GIT_TAG        fd3cbd2891ac5be213c7d58174d61811193211b1 # 0.10.0
  GIT_CONFIG     core.longpaths=true)
FetchContent_MakeAvailable(dd-sdk-cpp)

FetchContent_GetProperties(dd-sdk-cpp SOURCE_DIR _DD_SRC_DIR)

# Flutter builds with UNICODE defined, so <windows.h> renames
# WindowsFilesystem::CreateDirectory to CreateDirectoryW, and the unqualified
# Win32 call inside it resolves to the member. Qualify the call. Fails if the
# file or call is not found, so the patch can't silently stop applying.
set(_FS_WIN "${_DD_SRC_DIR}/src/core/datadog/impl/core/storage/filesystem_windows.cpp")
set(_FS_CALL "const BOOL result = CreateDirectoryW(path.Get(), nullptr);")
set(_FS_PATCHED_CALL "const BOOL result = ::CreateDirectoryW(path.Get(), nullptr);")
if(NOT EXISTS "${_FS_WIN}")
  message(FATAL_ERROR "dd-sdk-cpp patch target not found: ${_FS_WIN}")
endif()
file(READ "${_FS_WIN}" _FS_CONTENT)
string(FIND "${_FS_CONTENT}" "${_FS_PATCHED_CALL}" _FS_PATCHED_POS)
if(_FS_PATCHED_POS EQUAL -1)
  string(FIND "${_FS_CONTENT}" "${_FS_CALL}" _FS_CALL_POS)
  if(_FS_CALL_POS EQUAL -1)
    message(FATAL_ERROR "dd-sdk-cpp patch no longer applies to ${_FS_WIN}")
  endif()
  string(REPLACE "${_FS_CALL}" "${_FS_PATCHED_CALL}" _FS_CONTENT "${_FS_CONTENT}")
  file(WRITE "${_FS_WIN}" "${_FS_CONTENT}")
endif()

set(PLUGIN_NAME "${PROJECT_NAME}_plugin")

# Shim DLL: bridges C SDK callbacks (diagnostics, RUM context) to Dart. Dart
# loads this by path at runtime via DynamicLibrary.open(). Flutter's
# runner CMake copies it to the output dir automatically alongside ddsdkcpp.dll.
add_library(${PLUGIN_NAME} SHARED
  "${CMAKE_CURRENT_SOURCE_DIR}/../src/plugin_stub.cpp"
)

target_link_libraries(${PLUGIN_NAME} PRIVATE ddsdkcpp)

set_target_properties(${PLUGIN_NAME} PROPERTIES
  CXX_STANDARD 17
  CXX_STANDARD_REQUIRED ON
  VS_GLOBAL_TrackFileAccess "false"
)

target_link_options(${PLUGIN_NAME} PRIVATE /INCREMENTAL:NO)

# FFI plugins must explicitly list all DLLs — the runner's generated_plugins.cmake
# only appends bundled_libraries for FFI plugins, not $<TARGET_FILE:${plugin}_plugin>.
set(${PROJECT_NAME}_bundled_libraries
  "$<TARGET_FILE:ddsdkcpp>"
  "$<TARGET_FILE:${PLUGIN_NAME}>"
  PARENT_SCOPE
)
