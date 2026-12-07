#!/bin/bash
set -e
NDK=/root/askink/build/ndk_extract/android-ndk-r23c
TC=$NDK/toolchains/llvm/prebuilt/linux-x86_64
SYS=$TC/sysroot
SKIA=/root/askink/build/skia-prebuilt
SKIJA=/root/askink/build/skija-0.93.0
JDK=/usr/lib/jvm/java-21-openjdk-arm64
CXX=clang++-19
API=21
OUT=/root/askink/build/out_android
mkdir -p $OUT/obj

INCS="-I$SKIJA/platform/cc -I$SKIA -I$SKIA/include/config -I$SKIA/include/core -I$SKIA/include/pathops -I$SKIA/include/svg -I$SKIA/include/utils -I$SKIA/include/codec -I$SKIA/include/effects -I$SKIA/include/gpu -I$SKIA/src/gpu -I$SKIA/third_party/skcms -I$SKIA/include/third_party/skcms -I$SKIA/modules/skshaper/include -I$SKIA/modules/skparagraph/include -I$SKIA/modules/svg/include -I$SKIA/modules/skottie/include -I$SKIA/modules/sksg/include -I$SKIA/third_party/externals/icu/source/common -I$SKIA/third_party/icu -I$SKIA/third_party/externals/freetype/include -I$SKIA/third_party/externals/harfbuzz/src -I$JDK/include -I$JDK/include/linux"

DEFS="-DSKIJA_ANDROID_GL_BRIDGE -DSK_INTERNAL -DSK_GAMMA_SRGB -DSK_GAMMA_APPLY_TO_A8 -DSK_SCALAR_TO_FLOAT_EXCLUDED -DSK_ALLOW_STATIC_GLOBAL_INITIALIZERS=1 -DSK_SUPPORT_OPENCL=0 -DSK_FORCE_DISTANCE_FIELD_TEXT=0 -DSK_SUPPORT_GPU=1 -DSK_GL -DSK_SHAPER_HARFBUZZ_AVAILABLE -DSK_UNICODE_AVAILABLE -DU_DISABLE_RENAMING -DU_USING_ICU_NAMESPACE=0 -DSK_USING_THIRD_PARTY_ICU -DU_COMMON_IMPLEMENTATION -DU_STATIC_IMPLEMENTATION -DU_ENABLE_DYLOAD=0 -DU_I18N_IMPLEMENTATION -DU_NOEXCEPT= -DPNG_INTEL_SSE -DPNG_SET_OPTION_SUPPORTED -DNDEBUG"

CFLAGS="--target=aarch64-linux-android$API --sysroot=$SYS -fPIC -O2 -fno-exceptions -fno-rtti -std=c++14 -fvisibility=hidden -fvisibility-inlines-hidden"

JOBS=${JOBS:-4}
compile() {
  src=$1
  obj=$OUT/obj/$(echo "$src" | sed 's|/|_|g').o
  [ -f "$obj" ] && return 0
  $CXX $CFLAGS $INCS $DEFS -c "$src" -o "$obj" 2>>$OUT/compile.log || { echo "FAIL $src"; return 1; }
}
export -f compile
export CXX CFLAGS INCS DEFS OUT
