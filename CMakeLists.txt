cmake_minimum_required(VERSION 3.26)
project(earth LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_executable(earth main.cpp renderer_d3d11.cpp)
target_link_libraries(earth PRIVATE d3d11 d3dcompiler dxgi dxguid windowscodecs ole32 user32 gdi32)
if(MINGW)
  target_link_options(earth PRIVATE -municode -static)
endif()

add_custom_command(TARGET earth POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
          ${CMAKE_CURRENT_SOURCE_DIR}/shaders.hlsl $<TARGET_FILE_DIR:earth>/shaders.hlsl)

option(EARTH_FETCH_8K "Also download the 8k textures" OFF)
set(EARTH_SIZES 2k)
if(EARTH_FETCH_8K)
  list(APPEND EARTH_SIZES 8k)
endif()

find_package(Python3 REQUIRED COMPONENTS Interpreter)

add_custom_target(assets ALL
  COMMAND Python3::Interpreter ${CMAKE_CURRENT_SOURCE_DIR}/scripts/fetch-assets.py
          --out ${CMAKE_CURRENT_SOURCE_DIR}/assets --sizes ${EARTH_SIZES}
  COMMAND ${CMAKE_COMMAND} -E copy_directory_if_different
          ${CMAKE_CURRENT_SOURCE_DIR}/assets $<TARGET_FILE_DIR:earth>/assets
  USES_TERMINAL
  VERBATIM)
add_dependencies(assets earth)