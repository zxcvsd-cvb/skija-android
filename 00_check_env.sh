#!/usr/bin/env bash
# 环境自检。不装任何东西，只报告缺什么。
set -uo pipefail

ok()   { printf "  \033[32mOK\033[0m   %s\n" "$*"; }
bad()  { printf "  \033[31mMISS\033[0m %s\n" "$*"; MISSING=1; }
note() { printf "  \033[33m--\033[0m   %s\n" "$*"; }

MISSING=0
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

printf "\n== 基本工具 ==\n"
for c in git python3 curl unzip; do
  if command -v "$c" >/dev/null 2>&1; then ok "$c $(command -v $c)"; else bad "$c"; fi
done

printf "\n== 构建工具 ==\n"
for c in cmake ninja clang++ javac jar; do
  if command -v "$c" >/dev/null 2>&1; then ok "$c"; else bad "$c"; fi
done

printf "\n== Android NDK ==\n"
if [ -n "${NDK:-}" ] && [ -d "${NDK}" ]; then
  ok "NDK=$NDK"
  if [ -f "$NDK/build/cmake/android.toolchain.cmake" ]; then
    ok "android.toolchain.cmake"
  else
    bad "$NDK/build/cmake/android.toolchain.cmake"
  fi
  TC=$(ls -d "$NDK"/toolchains/llvm/prebuilt/*/bin 2>/dev/null | head -1)
  if [ -n "$TC" ]; then
    ok "toolchain bin: $TC"
    if [ -x "$TC/aarch64-linux-android26-clang++" ]; then
      ok "aarch64-linux-android26-clang++"
    else
      note "没有 aarch64-linux-android26-clang++（API 26），检查 NDK 版本"
    fi
  else
    bad "NDK toolchains/prebuilt/*/bin"
  fi
  if [ -d "$NDK/toolchains/llvm/prebuilt" ]; then
    SYSROOT=$(ls -d "$NDK"/toolchains/llvm/prebuilt/*/sysroot 2>/dev/null | head -1)
    [ -n "$SYSROOT" ] && ok "sysroot" || bad "sysroot"
  fi
else
  bad "NDK 未设置（export NDK=/path/to/android-ndk-r26d）"
fi

printf "\n== JDK ==\n"
if [ -n "${JAVA_HOME:-}" ] && [ -f "$JAVA_HOME/include/jni.h" ]; then
  ok "JAVA_HOME=$JAVA_HOME (jni.h 存在)"
else
  JH=$(dirname "$(dirname "$(readlink -f "$(command -v javac 2>/dev/null)" 2>/dev/null)")")
  if [ -n "$JH" ] && [ -f "$JH/include/jni.h" ]; then
    ok "jni.h: $JH/include/jni.h"
    note "建议 export JAVA_HOME=$JH"
  else
    bad "jni.h（需要 JDK 而不是 JRE）"
  fi
fi

printf "\n== 资源 ==\n"
if command -v nproc >/dev/null 2>&1; then ok "CPU 核数: $(nproc)"; fi
if [ -r /proc/meminfo ]; then
  MEM=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo)
  ok "内存: ${MEM} MB"
  [ "${MEM:-0}" -lt 7000 ] && note "内存 <7GB，建议 JOBS<=4，否则 Skia 链接可能 OOM"
fi
if command -v df >/dev/null 2>&1; then
  ok "磁盘可用: $(df -h "$ROOT" | awk 'NR==2{print $4}')"
  note "Skia 源码+out 需要约 25 GB"
fi

printf "\n"
if [ "$MISSING" -eq 0 ]; then
  printf "\033[32m环境齐了，可以跑 scripts/01_fetch.sh\033[0m\n\n"
else
  printf "\033[31m有缺项，先补齐再继续。\033[0m\n"
  printf "Debian/Ubuntu:  sudo apt install -y git python3 curl unzip cmake ninja-build openjdk-17-jdk\n\n"
  exit 1
fi
