#!/usr/bin/env bash
# 交叉编译 Skia（Android arm64-v8a）
#
# 这一步最慢。8 核约 40~90 分钟，约占 20 GB 磁盘。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TP="$ROOT/third_party"
SKIA="$TP/skia"
DEPOT="$TP/depot_tools"

: "${NDK:?请先 export NDK=/path/to/android-ndk-r26d}"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"
OUT_DIR="${SKIA_OUT_NAME:-android-arm64}"

[ -d "$SKIA/include" ] || { echo "缺少 Skia 源码，先跑 scripts/01_fetch.sh"; exit 1; }

# depot_tools 提供 gn / ninja；系统装了也行
if [ -d "$DEPOT" ]; then
  export PATH="$DEPOT:$PATH"
  export DEPOT_TOOLS_UPDATE=0
fi

GN="$(command -v gn || true)"
NINJA="$(command -v ninja || true)"
# 有些 Skia 检出会把 gn/ninja 放在 bin/ 下
[ -z "$GN" ] && [ -x "$SKIA/bin/gn" ] && GN="$SKIA/bin/gn"
[ -z "$NINJA" ] && [ -x "$SKIA/bin/ninja" ] && NINJA="$SKIA/bin/ninja"

[ -n "$GN" ]    || { echo "找不到 gn，请确认 depot_tools 已就位"; exit 1; }
[ -n "$NINJA" ] || { echo "找不到 ninja，请确认 depot_tools 已就位"; exit 1; }

printf "  gn    = %s\n" "$GN"
printf "  ninja = %s\n" "$NINJA"

printf "\n== 生成 GN 配置 (out/%s) ==\n" "$OUT_DIR"
ARGS=$(sed "s#@NDK@#$NDK#g" "$ROOT/cmake/args-android-arm64.gn")

# 把 args 压成一行：去掉注释行与空行（gn 本身能接受换行，但压平更好排错）
ARGS_ONELINE=$(printf '%s' "$ARGS" \
  | sed 's/#.*$//' \
  | sed '/^[[:space:]]*$/d' \
  | tr '\n' ' ')

cd "$SKIA"
if [ -d "out/$OUT_DIR" ]; then
  echo "  out/$OUT_DIR 已存在，删除重建"
  rm -rf "out/$OUT_DIR"
fi

"$GN" gen "out/$OUT_DIR" --args="$ARGS_ONELINE"

# 估算时间：单核约 90 分钟，按核数线性缩短，上限 8 核
EFF_JOBS=$JOBS
[ "$EFF_JOBS" -gt 8 ] && EFF_JOBS=8
ETA=$(( 90 / EFF_JOBS ))
[ "$ETA" -lt 8 ] && ETA=8

printf "\n== 编译（-j%s）==\n" "$JOBS"
printf "   目标: skia skottie skshaper skparagraph svg sksg\n"
printf "   预计 %s 分钟\n\n" "$ETA"

"$NINJA" -C "out/$OUT_DIR" -j "$JOBS" \
    skia skottie skshaper skparagraph svg sksg

printf "\n== 产物检查 ==\n"
ls -la "$SKIA/out/$OUT_DIR"/*.a 2>/dev/null \
  | awk '{printf "  %-44s %8.1f MB\n", $9, $5/1048576}' \
  || echo "  （没有 .a，构建可能失败）"

# 至少要有 libskia.a
if [ ! -f "$SKIA/out/$OUT_DIR/libskia.a" ]; then
  echo "缺少 libskia.a，构建失败"
  exit 1
fi

printf "\n完成。\n下一步: bash scripts/03_build_skija.sh\n\n"