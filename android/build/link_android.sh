#!/bin/bash
set -e
NDK=/root/askink/build/ndk_extract/android-ndk-r23c
TC=$NDK/toolchains/llvm/prebuilt/linux-x86_64
SYS=$TC/sysroot
LIBA=/root/askink/build/skia-prebuilt/out/Release-arm64
OUT=/root/askink/build/out_android
API=21
OBJS=$(ls $OUT/obj/*.o)
clang++-19 --target=aarch64-linux-android$API --sysroot=$SYS -shared -nostdlib++ \
  -Wl,--gc-sections -Wl,-s -Wl,-z,max-page-size=16384 \
  -o $OUT/libskija.so $OBJS \
  -L/root/askink/build/fakelib \
  -Wl,--start-group \
  $LIBA/libskparagraph.a $LIBA/libskshaper.a $LIBA/libsvg.a $LIBA/libsksg.a \
  $LIBA/libskottie.a $LIBA/libskresources.a $LIBA/libskia.a $LIBA/libicu.a $LIBA/libharfbuzz.a \
  $LIBA/libfreetype2.a $LIBA/libpng.a $LIBA/libzlib.a $LIBA/libjpeg.a \
  $LIBA/libwebp.a $LIBA/libexpat.a $LIBA/libcpu-features.a \
  -Wl,--end-group \
  $SYS/usr/lib/aarch64-linux-android/libc++_static.a \
  $SYS/usr/lib/aarch64-linux-android/libc++abi.a \
  $TC/lib64/clang/12.0.9/lib/linux/libclang_rt.builtins-aarch64-android.a \
  $TC/lib64/clang/12.0.9/lib/linux/aarch64/libunwind.a \
  -landroid -llog -lEGL -lGLESv2 -lm -ldl -ljnigraphics
echo "linked: $(stat -c%s $OUT/libskija.so) bytes"
