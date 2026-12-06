#!/usr/bin/env bash
# 交叉编译 libskija.so（Skija 的 JNI 层）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TP="$ROOT/third_party"
SKIJA="$TP/skija"
SKIA="$TP/skia"
BUILD="$ROOT/build"
OUT="$ROOT/out"

: "${NDK:?请先 export NDK=/path/to/android-ndk-r26d}"

# ---------------------------------------------------------------------------
# 找 jni.h
#   NDK 里自带 jni.h（sysroot/usr/include/jni.h），但版本较老且与 JDK 的略有差异。
#   优先用 JDK 的；找不到再退回 NDK 的。
# ---------------------------------------------------------------------------
JNI_INCLUDE=""
if [ -n "${JAVA_HOME:-}" ] && [ -f "$JAVA_HOME/include/jni.h" ]; then
  JNI_INCLUDE="$JAVA_HOME/include"
else
  # 从 javac 反推
  if command -v javac >/dev/null 2>&1; then
    JH="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
    if [ -f "$JH/include/jni.h" ]; then
      JAVA_HOME="$JH"
      export JAVA_HOME
      JNI_INCLUDE="$JH/include"
    fi
  fi
fi

if [ -z "$JNI_INCLUDE" ]; then
  NDK_JNI="$(find "$NDK/toolchains/llvm/prebuilt" -name jni.h -path '*/sysroot/*' 2>/dev/null | head -1)"
  if [ -n "$NDK_JNI" ]; then
    JNI_INCLUDE="$(dirname "$NDK_JNI")"
    echo "  使用 NDK 自带的 jni.h: $JNI_INCLUDE"
  else
    echo "找不到 jni.h（JDK 或 NDK 都没有）"
    exit 1
  fi
fi

SKIA_OUT_NAME="${SKIA_OUT_NAME:-android-arm64}"
SKIA_OUT="$SKIA/out/$SKIA_OUT_NAME"
[ -f "$SKIA_OUT/libskia.a" ]   || { echo "缺少 $SKIA_OUT/libskia.a，先跑 scripts/02_build_skia.sh"; exit 1; }
[ -d "$SKIJA/platform/cc" ]    || { echo "缺少 Skija 源码，先跑 scripts/01_fetch.sh"; exit 1; }

API="${ANDROID_API:-26}"
ABI="${ANDROID_ABI:-arm64-v8a}"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"
STL="${ANDROID_STL:-c++_shared}"

printf "\n== 配置 CMake ==\n"
printf "   NDK        = %s\n" "$NDK"
printf "   ABI        = %s\n" "$ABI"
printf "   API        = %s\n" "$API"
printf "   STL        = %s\n" "$STL"
printf "   jni.h 目录 = %s\n" "$JNI_INCLUDE"
printf "   SKIA_OUT   = %s\n" "$SKIA_OUT"

rm -rf "$BUILD"
mkdir -p "$BUILD" "$OUT/lib"

# 注意：
#   这里**不能**用 -DCMAKE_CXX_FLAGS 来加 include 路径。
#   那样会把 toolchain 注入的默认 flags（-fPIC / -std= / --sysroot 等）
#   连同 CMakeLists 里 target_compile_options 一起覆盖掉，导致编译/链接失败。
#   改为传一个自定义变量 SKIJA_JNI_INCLUDE，由 CMakeLists.txt 用
#   target_include_directories 正确挂上去。
cmake -S "$ROOT/cmake" -B "$BUILD" \
  -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI="$ABI" \
  -DANDROID_PLATFORM="android-$API" \
  -DANDROID_STL="$STL" \
  -DCMAKE_BUILD_TYPE=Release \
  -DSKIJA_DIR="$SKIJA" \
  -DSKIA_DIR="$SKIA" \
  -DSKIA_OUT="$SKIA_OUT" \
  -DSKIJA_JNI_INCLUDE="$JNI_INCLUDE"

printf "\n== 编译 libskija.so（-j%s）==\n\n" "$JOBS"
cmake --build "$BUILD" -j "$JOBS"

printf "\n== 产物 ==\n"
if [ -f "$OUT/lib/libskija.so" ]; then
  ls -la "$OUT/lib/libskija.so" | awk '{printf "  %s  %.2f MB\n", $9, $5/1048576}'
else
  echo "  没有生成 libskija.so，检查上面的编译输出"
  exit 1
fi

printf "\n下一步: bash scripts/04_package.sh\n\n"