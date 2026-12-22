# lumiarc.dll: libarchive with xz, zstd and zlib-ng, from the sources lumi's own lumicompress.dll is built from
# (lumi\third_party\src\compress: LUMI_COMPRESS). Nothing is fetched. build.ps1 runs this.
cmake_minimum_required(VERSION 3.20)
project(lumiarc LANGUAGES C CXX)
set(LUMI_COMPRESS "${CMAKE_CURRENT_SOURCE_DIR}/../../../lumi/third_party/src/compress" CACHE PATH "")
add_subdirectory("${LUMI_COMPRESS}" compress EXCLUDE_FROM_ALL)
add_library(lumiarc SHARED lumiarc.cpp)
target_compile_features(lumiarc PRIVATE cxx_std_17)
target_compile_options(lumiarc PRIVATE /utf-8)
target_include_directories(lumiarc PRIVATE "${LUMI_COMPRESS}/third_party/libarchive/libarchive")
target_link_libraries(lumiarc PRIVATE archive_static liblzma lumi_zstd zlibstatic)
