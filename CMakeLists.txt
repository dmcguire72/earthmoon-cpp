cmake_minimum_required(VERSION 3.26)
project(earth LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(EMSCRIPTEN)
  include(FetchContent)
  set(DAWN_TAG v20251002.162335)
  FetchContent_Declare(emdawnwebgpu
    URL https://github.com/google/dawn/releases/download/${DAWN_TAG}/emdawnwebgpu_pkg-${DAWN_TAG}.zip
    URL_HASH SHA256=5c8c3f0d1f115ad476068dbd65a85347103717138bc686ae08de9f98fcc93d9a)
  FetchContent_MakeAvailable(emdawnwebgpu)
  set(PORT --use-port=${emdawnwebgpu_SOURCE_DIR}/emdawnwebgpu.port.py)

  add_executable(earth main_web.cpp renderer_webgpu.cpp)
  set_target_properties(earth PROPERTIES SUFFIX ".html")
  target_compile_options(earth PRIVATE ${PORT} -fexceptions)
  target_link_options(earth PRIVATE ${PORT} -fexceptions
    --shell-file=${CMAKE_CURRENT_SOURCE_DIR}/web/shell.html
    --embed-file=${CMAKE_CURRENT_SOURCE_DIR}/shaders.wgsl@/shaders.wgsl)
  set_property(TARGET earth APPEND PROPERTY LINK_DEPENDS
    ${CMAKE_CURRENT_SOURCE_DIR}/web/shell.html ${CMAKE_CURRENT_SOURCE_DIR}/shaders.wgsl)
else()
  include(FetchContent)
  set(BUILD_SHARED_LIBS OFF)
  set(CPR_USE_SYSTEM_CURL OFF)
  FetchContent_Declare(cpr GIT_REPOSITORY https://github.com/libcpr/cpr.git GIT_TAG 1.11.2)
  FetchContent_MakeAvailable(cpr)

  FetchContent_Declare(cspice
    URL https://naif.jpl.nasa.gov/pub/naif/toolkit//C/PC_Windows_VisualC_64bit/packages/cspice.zip
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE)
  FetchContent_MakeAvailable(cspice)
  file(GLOB CSPICE_SOURCES ${cspice_SOURCE_DIR}/src/cspice/*.c)
  if(NOT CSPICE_SOURCES)
    message(FATAL_ERROR "no CSPICE sources in ${cspice_SOURCE_DIR}/src/cspice")
  endif()
  add_library(cspice STATIC ${CSPICE_SOURCES})
  target_include_directories(cspice PUBLIC ${cspice_SOURCE_DIR}/include)

  set_target_properties(cspice PROPERTIES C_STANDARD 90)
  if(MINGW)
    target_compile_definitions(cspice PRIVATE MSDOS OMIT_BLANK_CC NON_UNIX_STDIO _ACRTIMP=)
  else()
    target_compile_definitions(cspice PRIVATE _COMPLEX_DEFINED MSDOS OMIT_BLANK_CC NON_ANSI_STDIO)
  endif()
  if(MSVC)
    target_compile_options(cspice PRIVATE /w)
  else()
    target_compile_options(cspice PRIVATE -w)
  endif()

  add_executable(earth main.cpp renderer_d3d11.cpp maptiles.cpp loading_window.cpp shader_compiler.cpp starfield.cpp ephemeris.cpp export.cpp)
  target_compile_definitions(earth PRIVATE EARTH_SPICE)
  target_link_libraries(earth PRIVATE cpr::cpr cspice d3d11 d3dcompiler shell32 dxgi dxguid windowscodecs ole32 user32 gdi32 comctl32 dwmapi)
  if(MSVC)
    target_sources(earth PRIVATE earth.manifest)
  endif()
  if(MINGW)
    enable_language(RC)
    target_sources(earth PRIVATE earth.rc)
    target_link_options(earth PRIVATE -municode -static)
  endif()

  add_custom_target(shaders ALL
    COMMAND ${CMAKE_COMMAND} -E copy_directory_if_different
            ${CMAKE_CURRENT_SOURCE_DIR}/shaders $<TARGET_FILE_DIR:earth>/shaders
    VERBATIM)
  add_dependencies(shaders earth)
endif()

option(EARTH_FETCH_8K "Also download the 8k textures" OFF)
set(EARTH_SIZES 2k)
if(EARTH_FETCH_8K)
  list(APPEND EARTH_SIZES 8k)
endif()

set(ASSET_ARGS
  --out ${CMAKE_CURRENT_SOURCE_DIR}/assets 
  --sizes ${EARTH_SIZES}
)

if(EMSCRIPTEN)
  list(APPEND ASSET_ARGS --web)
endif()

find_package(Python3 REQUIRED COMPONENTS Interpreter)

add_custom_target(assets ALL
  COMMAND Python3::Interpreter ${CMAKE_CURRENT_SOURCE_DIR}/scripts/fetch-assets.py ${ASSET_ARGS}
  COMMAND ${CMAKE_COMMAND} -E copy_directory_if_different
          ${CMAKE_CURRENT_SOURCE_DIR}/assets $<TARGET_FILE_DIR:earth>/assets
  USES_TERMINAL
  VERBATIM)
add_dependencies(assets earth)