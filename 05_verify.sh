#!/usr/bin/env bash
# 验证产物：架构 / 16KB 对齐 / 关键 JNI 符号 / 依赖 / jar 结构
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB="$ROOT/out/lib/libskija.so"
OK=0; NG=0
ok() { printf "  \033[32mOK\033[0m   %s\n" "$*"; OK=$((OK+1)); }
ng() { printf "  \033[31mFAIL\033[0m %s\n" "$*"; NG=$((NG+1)); }
note() { printf "  \033[33m--\033[0m   %s\n" "$*"; }

[ -f "$LIB" ] || { echo "缺少 $LIB，先跑 scripts/03_build_skija.sh"; exit 1; }

READELF="${READELF:-}"
NM="${NM:-}"
if [ -n "${NDK:-}" ]; then
  [ -z "$READELF" ] && READELF=$(ls "$NDK"/toolchains/llvm/prebuilt/*/bin/llvm-readelf 2>/dev/null | head -1)
  [ -z "$NM" ] && NM=$(ls "$NDK"/toolchains/llvm/prebuilt/*/bin/llvm-nm 2>/dev/null | head -1)
fi
[ -n "$READELF" ] || READELF=$(command -v readelf || true)
[ -n "$NM" ] || NM=$(command -v nm || true)
[ -n "$READELF" ] || { echo "找不到 readelf"; exit 1; }
[ -n "$NM" ] || { echo "找不到 nm"; exit 1; }

printf "\n== 文件 ==\n"
ls -la "$LIB" | awk '{printf "  %.2f MB\n", $5/1048576}'
file "$LIB" 2>/dev/null | sed 's/^/  /'

printf "\n== 架构 ==\n"
if "$READELF" -h "$LIB" | grep -q "AArch64"; then ok "AArch64"; else ng "不是 AArch64"; fi

printf "\n== 16 KB 对齐（Android 15+）==\n"
BAD=0
for a in $("$READELF" -l "$LIB" | awk '/^  LOAD/{print $NF}'); do
  # 去掉可能存在的 0x 前缀，统一按 16 进制解析
  hex=${a#0x}
  if [ $(( 0x$hex % 16384 )) -ne 0 ]; then BAD=1; echo "    未对齐: $a"; fi
done
[ "$BAD" -eq 0 ] && ok "所有 LOAD 段 16 KB 对齐" || ng "有 LOAD 段未 16 KB 对齐"

printf "\n== 关键 JNI 符号 ==\n"
SYMS=$("$NM" -D --defined-only "$LIB" 2>/dev/null | awk '{print $NF}')
if [ -z "$SYMS" ]; then
  note "动态符号表为空，改用全符号表"
  SYMS=$("$NM" --defined-only "$LIB" 2>/dev/null | awk '{print $NF}')
fi
for s in \
  Java_org_jetbrains_skija_impl_Library__1nAfterLoad \
  Java_org_jetbrains_skija_Canvas__1nDrawRect \
  Java_org_jetbrains_skija_DirectContext__1nMakeGL \
  Java_org_jetbrains_skija_Surface__1nMakeFromBackendRenderTarget \
  Java_org_jetbrains_skija_BackendRenderTarget__1nMakeGL \
  Java_org_jetbrains_skija_shaper_Shaper__1nShape \
  Java_org_jetbrains_skija_Image__1nMakeFromEncoded \
  Java_org_jetbrains_skija_Typeface__1nMakeFromData \
  Java_org_jetbrains_skija_Surface__1nMakeRenderTarget
do
  if printf '%s\n' "$SYMS" | grep -qx "$s"; then ok "$s"; else ng "$s"; fi
done

printf "\n== 未定义符号 ==\n"
# 只看真正的“危险”未定义符号：排除 libc/libm/libEGL/libGLESv2/libandroid/liblog/libz/libc++
# 以及带版本号的 @GLIBC_ / @LIBC 之类（那是宿主机 readelf 的产物，交叉编译时不会出现）
UNDEF=$("$NM" -D -u "$LIB" 2>/dev/null | awk '{print $NF}' | grep -v '^@' \
        | grep -v '@GLIBC' | grep -v '@LIBC' \
        | grep -vE '^(_ITM_|__gmon_start__|_Jv_RegisterClasses)' | sort -u)
if [ -z "$UNDEF" ]; then
  ok "无危险未定义符号"
else
  note "前 30 个（应全部来自系统库 libc/libm/libEGL/libGLESv2/libandroid/liblog/libz）:"
  printf '%s\n' "$UNDEF" | head -30 | sed 's/^/    /'
fi

printf "\n== 依赖 ==\n"
"$READELF" -d "$LIB" 2>/dev/null | grep NEEDED | sed 's/^/  /'

printf "\n== jar 内容 ==\n"
JAR="$ROOT/out/skija-android-runtime.jar"
if [ -f "$JAR" ]; then
  LIST=$(unzip -Z1 "$JAR" 2>/dev/null || jar --list --file "$JAR")
  printf '%s\n' "$LIST" | sed 's/^/  /'
  for p in org/jetbrains/skija/linux/LibraryFinder.class \
           org/jetbrains/skija/linux/libskija.so \
           org/jetbrains/skija/linux/skija.version; do
    if printf '%s\n' "$LIST" | grep -qx "$p"; then ok "jar: $p"; else ng "jar: $p"; fi
  done
else
  note "还没打包（跑 scripts/04_package.sh）"
fi

printf "\n== 结果: %d OK, %d FAIL ==\n\n" "$OK" "$NG"
[ "$NG" -eq 0 ]