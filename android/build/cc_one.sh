#!/bin/bash
NDK=/root/askink/build/ndk_extract/android-ndk-r23c
SYS=$NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot
SKIA=/root/askink/build/skia-prebuilt
SKIJA=/root/askink/build/skija-0.93.0
JDK=/usr/lib/jvm/java-21-openjdk-arm64
OUT=/root/askink/build/out_android
mkdir -p $OUT/obj
src=$1
obj=$OUT/obj/$(echo "$src" | sed 's|/|_|g').o
clang++-19 --target=aarch64-linux-android21 --sysroot=$SYS -fPIC -O2 -fno-exceptions -fno-rtti -std=c++14 -fvisibility=hidden \
 -I$SKIJA/platform/cc -I$SKIA -I$SKIA/include/config -I$SKIA/include/core -I$SKIA/include/pathops -I$SKIA/include/svg -I$SKIA/include/utils -I$SKIA/include/codec -I$SKIA/include/effects -I$SKIA/include/gpu -I$SKIA/src/gpu -I$SKIA/third_party/skcms -I$SKIA/include/third_party/skcms -I$SKIA/modules/skshaper/include -I$SKIA/modules/skparagraph/include -I$SKIA/modules/svg/include -I$SKIA/modules/skottie/include -I$SKIA/modules/skresources/include -I$SKIA/modules/sksg/include -I$SKIA/third_party/externals/icu/source/common -I$SKIA/third_party/icu -I$SKIA/third_party/externals/freetype/include -I$SKIA/third_party/externals/harfbuzz/src -I$JDK/include -I$JDK/include/linux \
 -DSKIJA_ANDROID_GL_BRIDGE -DSKIJA_SHAPER_0936 -DSK_INTERNAL -DSK_GAMMA_SRGB -DSK_GAMMA_APPLY_TO_A8 -DSK_SCALAR_TO_FLOAT_EXCLUDED -DSK_ALLOW_STATIC_GLOBAL_INITIALIZERS=1 -DSK_SUPPORT_OPENCL=0 -DSK_FORCE_DISTANCE_FIELD_TEXT=0 -DSK_SUPPORT_GPU=1 -DSK_GL -DSK_SHAPER_HARFBUZZ_AVAILABLE -DSK_UNICODE_AVAILABLE -DU_DISABLE_RENAMING -DU_USING_ICU_NAMESPACE=0 -DSK_USING_THIRD_PARTY_ICU -DU_COMMON_IMPLEMENTATION -DU_STATIC_IMPLEMENTATION -DU_ENABLE_DYLOAD=0 -DU_I18N_IMPLEMENTATION -DU_NOEXCEPT= -DPNG_INTEL_SSE -DPNG_SET_OPTION_SUPPORTED -DNDEBUG \
 -c "$src" -o "$obj" 2>&1 | grep -E 'error|Error' | head -5
