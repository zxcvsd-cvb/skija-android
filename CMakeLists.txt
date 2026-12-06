cmake_minimum_required(VERSION 3.22)
project(skija_android CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# ---------------------------------------------------------------------------
# 输入
#   SKIJA_DIR : JetBrains/skija 源码根（提供 platform/cc/*.cc，含全部 JNI 符号）
#   SKIA_DIR  : Skia 源码根（提供 include/ 与 out/<outdir>/*.a）
#   SKIA_OUT  : Skia 静态库所在目录
#   JDK_HOME  : 需要 jni.h（NDK 里也有，但用 JDK 的更省事）
# ---------------------------------------------------------------------------
get_filename_component(PROJECT_ROOT "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)

if(NOT DEFINED SKIJA_DIR)
    set(SKIJA_DIR "${PROJECT_ROOT}/third_party/skija")
endif()
if(NOT DEFINED SKIA_DIR)
    set(SKIA_DIR "${PROJECT_ROOT}/third_party/skia")
endif()
if(NOT DEFINED SKIA_OUT)
    set(SKIA_OUT "${SKIA_DIR}/out/android-arm64")
endif()

message(STATUS "SKIJA_DIR = ${SKIJA_DIR}")
message(STATUS "SKIA_DIR  = ${SKIA_DIR}")
message(STATUS "SKIA_OUT  = ${SKIA_OUT}")

if(NOT EXISTS "${SKIJA_DIR}/platform/cc")
    message(FATAL_ERROR "缺少 ${SKIJA_DIR}/platform/cc，先跑 scripts/01_fetch.sh")
endif()
if(NOT EXISTS "${SKIA_OUT}/libskia.a")
    message(FATAL_ERROR "缺少 ${SKIA_OUT}/libskia.a，先跑 scripts/02_build_skia.sh")
endif()

# ---------------------------------------------------------------------------
# 源文件：Skija JNI 层全量（与官方 platform/CMakeLists.txt 一致）
#   cc/ + cc/impl/ + cc/paragraph/ + cc/shaper/ + cc/svg/ + cc/skottie/ + cc/sksg/
# ---------------------------------------------------------------------------
file(GLOB_RECURSE SKIJA_SOURCES CONFIGURE_DEPENDS "${SKIJA_DIR}/platform/cc/*.cc")
list(LENGTH SKIJA_SOURCES _count)
if(_count EQUAL 0)
    message(FATAL_ERROR "没有找到任何 .cc")
endif()
message(STATUS "Skija JNI 源文件: ${_count}")

add_library(skija SHARED ${SKIJA_SOURCES})

# ---------------------------------------------------------------------------
# 宏定义：逐一对应官方 platform/CMakeLists.txt 里的 add_definitions(...)
# 这些不是可选项，少一个就可能在链接期炸（尤其是 ICU 那几个 U_* 宏）
# ---------------------------------------------------------------------------
target_compile_definitions(skija PRIVATE
        # 官方原样
        FT2_BUILD_LIBRARY
        FT_CONFIG_MODULES_H=<include/freetype-android/ftmodule.h>
        FT_CONFIG_OPTIONS_H=<include/freetype-android/ftoption.h>
        PNG_INTEL_SSE
        PNG_SET_OPTION_SUPPORTED
        SK_GL
        SK_SHAPER_HARFBUZZ_AVAILABLE
        SK_UNICODE_AVAILABLE
        SK_USING_THIRD_PARTY_ICU
        # ICU：skia/third_party/icu/BUILD.gn
        U_DISABLE_RENAMING
        U_USING_ICU_NAMESPACE=0
        U_COMMON_IMPLEMENTATION
        U_STATIC_IMPLEMENTATION
        U_ENABLE_DYLOAD=0
        U_I18N_IMPLEMENTATION
        U_NOEXCEPT=
        _XOPEN_SOURCE=0
        # Linux 分支的补充（FindSkia.cmake 里给 skia::skia 的接口宏）
        SK_INTERNAL
        SK_GAMMA_SRGB
        SK_GAMMA_APPLY_TO_A8
        SK_SCALAR_TO_FLOAT_EXCLUDED
        SK_ALLOW_STATIC_GLOBAL_INITIALIZERS=1
        SK_SUPPORT_OPENCL=0
        SK_FORCE_DISTANCE_FIELD_TEXT=0
        SK_SUPPORT_GPU=1
        # Android
        SK_BUILD_FOR_ANDROID=1)

if(CMAKE_BUILD_TYPE STREQUAL "Release")
    target_compile_definitions(skija PRIVATE NDEBUG)
endif()

target_compile_options(skija PRIVATE
        -fPIC
        -fvisibility=hidden
        -fvisibility-inlines-hidden
        -ffunction-sections
        -fdata-sections
        -Os
        -Wno-unused-parameter
        -Wno-deprecated-declarations
        -Wno-unused-variable
        -Wno-macro-redefined)

# ---------------------------------------------------------------------------
# jni.h
#   由 03_build_skija.sh 通过 -DSKIJA_JNI_INCLUDE=... 传入。
#   注意：不能用 CMAKE_CXX_FLAGS 传，那会覆盖 toolchain 的默认 flags。
# ---------------------------------------------------------------------------
if(DEFINED SKIJA_JNI_INCLUDE AND EXISTS "${SKIJA_JNI_INCLUDE}/jni.h")
    message(STATUS "jni.h = ${SKIJA_JNI_INCLUDE}/jni.h")
    set(_jni_dirs "${SKIJA_JNI_INCLUDE}")
    # JDK 的 jni_md.h 在 include/linux 下；NDK 的在同一目录
    if(EXISTS "${SKIJA_JNI_INCLUDE}/linux/jni_md.h")
        list(APPEND _jni_dirs "${SKIJA_JNI_INCLUDE}/linux")
    endif()
elseif(DEFINED JAVA_HOME AND EXISTS "${JAVA_HOME}/include/jni.h")
    message(STATUS "jni.h = ${JAVA_HOME}/include/jni.h")
    set(_jni_dirs "${JAVA_HOME}/include" "${JAVA_HOME}/include/linux")
else()
    message(FATAL_ERROR
        "找不到 jni.h。请设置 JAVA_HOME（含 include/jni.h），"
        "或传 -DSKIJA_JNI_INCLUDE=<目录>")
endif()

# ---------------------------------------------------------------------------
# include 路径：照抄官方 FindSkia.cmake 的 target_include_directories(skia ...)
# ---------------------------------------------------------------------------
target_include_directories(skija PRIVATE
        ${_jni_dirs}
        "${SKIJA_DIR}/platform/cc"
        "${SKIA_DIR}"
        "${SKIA_DIR}/include"
        "${SKIA_DIR}/include/config"
        "${SKIA_DIR}/include/core"
        "${SKIA_DIR}/include/codec"
        "${SKIA_DIR}/include/effects"
        "${SKIA_DIR}/include/gpu"
        "${SKIA_DIR}/include/pathops"
        "${SKIA_DIR}/include/utils"
        "${SKIA_DIR}/include/svg"
        "${SKIA_DIR}/src/gpu"
        "${SKIA_DIR}/modules/skshaper/include"
        "${SKIA_DIR}/modules/skparagraph/include"
        "${SKIA_DIR}/modules/svg/include"
        "${SKIA_DIR}/modules/skottie/include"
        "${SKIA_DIR}/modules/sksg/include"
        "${SKIA_DIR}/third_party/skcms"
        "${SKIA_DIR}/third_party/externals/freetype/include"
        "${SKIA_DIR}/third_party/externals/harfbuzz/src"
        "${SKIA_DIR}/include/third_party/skcms")

# ---------------------------------------------------------------------------
# 链接 Skia 静态库
#   用 --start-group/--end-group 规避 .a 顺序问题（静态库互相引用很多）
# ---------------------------------------------------------------------------
file(GLOB SKIA_STATIC_LIBS "${SKIA_OUT}/*.a")
list(LENGTH SKIA_STATIC_LIBS _libs)
message(STATUS "Skia 静态库: ${_libs}")
if(_libs EQUAL 0)
    message(FATAL_ERROR "${SKIA_OUT} 下没有 .a")
endif()

# 官方还要外部 freetype/harfbuzz（Linux 版动态链接 system freetype）。
# Android 上 Skia 自己已经编进 libskia.a，这里只在存在时补外部静态库。
set(EXTRA_LIBS "")
foreach(_n freetype harfbuzz)
    file(GLOB _f "${SKIA_OUT}/lib${_n}*.a")
    if(_f)
        list(APPEND EXTRA_LIBS ${_f})
    endif()
endforeach()

# ---------------------------------------------------------------------------
# 系统库
#   find_library 在交叉编译下常常找不到 EGL/GLESv2（它们只在 NDK sysroot 里）。
#   这里直接从 NDK sysroot 拿绝对路径，找不到再回退 find_library。
# ---------------------------------------------------------------------------
function(find_ndk_lib out_var libname)
    file(GLOB _found
        "${NDK_SYSROOT}/usr/lib/${ANDROID_ABI}/${libname}.so"
        "${NDK_SYSROOT}/usr/lib/${ANDROID_ABI}/${ANDROID_API}/${libname}.so"
        "${NDK_SYSROOT}/usr/lib/${ANDROID_ABI}/*/${libname}.so")
    if(_found)
        list(GET _found 0 _first)
        set(${out_var} "${_first}" PARENT_SCOPE)
    else()
        find_library(${out_var}_FOUND_ANY ${libname})
        if(${out_var}_FOUND_ANY)
            set(${out_var} "${${out_var}_FOUND_ANY}" PARENT_SCOPE)
        else()
            message(STATUS "  警告：找不到 ${libname}，交给链接器按 -l${libname} 解析")
            set(${out_var} "-l${libname}" PARENT_SCOPE)
        endif()
    endif()
endfunction()

# NDK sysroot：从 toolchain 推算
if(NOT DEFINED NDK_SYSROOT)
    if(DEFINED CMAKE_SYSROOT AND EXISTS "${CMAKE_SYSROOT}")
        set(NDK_SYSROOT "${CMAKE_SYSROOT}")
    else()
        # .../toolchains/llvm/prebuilt/<host>/sysroot
        get_filename_component(_tc_dir "${CMAKE_CXX_COMPILER}" DIRECTORY)
        get_filename_component(_tc_dir2 "${_tc_dir}" DIRECTORY)
        if(EXISTS "${_tc_dir2}/sysroot")
            set(NDK_SYSROOT "${_tc_dir2}/sysroot")
        endif()
    endif()
endif()
message(STATUS "NDK_SYSROOT = ${NDK_SYSROOT}")

find_ndk_lib(EGL_LIB     EGL)
find_ndk_lib(GLES_LIB    GLESv2)
find_ndk_lib(ANDROID_LIB android)
find_ndk_lib(LOG_LIB     log)
find_ndk_lib(Z_LIB       z)

message(STATUS "EGL     = ${EGL_LIB}")
message(STATUS "GLESv2  = ${GLES_LIB}")
message(STATUS "android = ${ANDROID_LIB}")
message(STATUS "log     = ${LOG_LIB}")
message(STATUS "z       = ${Z_LIB}")

target_link_libraries(skija PRIVATE
        -Wl,--start-group
        ${SKIA_STATIC_LIBS}
        ${EXTRA_LIBS}
        -Wl,--end-group
        ${EGL_LIB}
        ${GLES_LIB}
        ${ANDROID_LIB}
        ${LOG_LIB}
        ${Z_LIB}
        dl
        m)

target_link_options(skija PRIVATE
        -Wl,-z,max-page-size=16384
        -Wl,--gc-sections
        -Wl,--exclude-libs,ALL
        -Wl,-soname,libskija.so)

# 注意：不要加 -Wl,--no-undefined。
#   Skia 静态库之间、以及与 libc++/ICU 之间会有一些弱符号/内联符号，
#   强制 --no-undefined 很容易在链接期假失败。
#   真正的符号完整性交给 scripts/05_verify.sh 检查。

set_target_properties(skija PROPERTIES
        OUTPUT_NAME "skija"
        PREFIX "lib"
        SUFFIX ".so"
        LIBRARY_OUTPUT_DIRECTORY "${PROJECT_ROOT}/out/lib")
