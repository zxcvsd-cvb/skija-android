#!/usr/bin/env bash
# 拉取构建所需的源码：
#   - Skija 0.93.0          （github.com/JetBrains/skija，国内可访问）
#   - Skia  m93 分支        （github.com/google/skia 有 chrome/m93 镜像）
#   - depot_tools           （提供 gn / ninja）
#
# 关于 Skia 版本：
#   Skija 0.93.x 官方固定 Skia 提交是 87e8842e8c，属于 Chromium m93。
#   但 skia.googlesource.com 在很多网络环境连不上，
#   而 github.com/google/skia 有 refs/heads/chrome/m93 镜像（已验证存在）。
#   本脚本默认用 chrome/m93 分支头；若你有特定 commit 需求，
#   设 SKIA_REF=<sha> 即可。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TP="$ROOT/third_party"
mkdir -p "$TP"

SKIJA_TAG="${SKIJA_TAG:-0.93.0}"
SKIA_BRANCH="${SKIA_BRANCH:-chrome/m93}"
SKIA_REF="${SKIA_REF:-}"
SKIA_MIRROR="${SKIA_MIRROR:-https://github.com/google/skia.git}"
SKIA_PRIMARY="${SKIA_PRIMARY:-https://skia.googlesource.com/skia.git}"

printf "\n== 1/3 Skija %s ==\n" "$SKIJA_TAG"
if [ ! -d "$TP/skija/platform/cc" ]; then
  git clone --depth 1 --branch "$SKIJA_TAG" \
    https://github.com/JetBrains/skija.git "$TP/skija"
else
  echo "  已存在，跳过"
fi

printf "\n== 2/3 depot_tools ==\n"
if [ ! -d "$TP/depot_tools" ]; then
  git clone --depth 1 \
    https://chromium.googlesource.com/chromium/tools/depot_tools.git "$TP/depot_tools" \
  || {
    echo "  googlesource 失败，试 GitHub 镜像"
    git clone --depth 1 https://github.com/chromium/depot_tools.git "$TP/depot_tools"
  }
else
  echo "  已存在，跳过"
fi

printf "\n== 3/3 Skia (%s) ==\n" "${SKIA_REF:-$SKIA_BRANCH}"
if [ -d "$TP/skia/include" ]; then
  echo "  已存在，跳过（要重拉请先 rm -rf $TP/skia）"
else
  ok=0

  # 优先：googlesource（能连就最准）
  if [ -n "$SKIA_REF" ]; then
    echo "  尝试 googlesource + commit $SKIA_REF"
    if git clone --filter=blob:none "$SKIA_PRIMARY" "$TP/skia" 2>/dev/null; then
      ( cd "$TP/skia" && git fetch --depth 1 origin "$SKIA_REF" && git checkout -q FETCH_HEAD ) \
        && ok=1
    fi
    [ "$ok" -eq 0 ] && rm -rf "$TP/skia"
  else
    echo "  尝试 googlesource + 分支 $SKIA_BRANCH"
    if git clone --depth 1 --branch "$SKIA_BRANCH" "$SKIA_PRIMARY" "$TP/skia" 2>/dev/null; then
      ok=1
    else
      rm -rf "$TP/skia"
    fi
  fi

  # 回退：GitHub 镜像
  if [ "$ok" -eq 0 ]; then
    echo "  googlesource 不可用，改用 GitHub 镜像"
    echo "  $SKIA_MIRROR"
    if [ -n "$SKIA_REF" ]; then
      git clone --filter=blob:none "$SKIA_MIRROR" "$TP/skia"
      ( cd "$TP/skia" && git fetch --depth 1 origin "$SKIA_REF" && git checkout -q FETCH_HEAD )
    else
      git clone --depth 1 --branch "$SKIA_BRANCH" "$SKIA_MIRROR" "$TP/skia"
    fi
    ok=1
  fi

  [ "$ok" -eq 1 ] || { echo "  Skia 拉取失败"; exit 1; }

  echo "  同步第三方依赖（~1.5 GB，较慢）"
  python3 "$TP/skia/tools/git-sync-deps"
fi

printf "\n== 完成 ==\n"
printf "  Skija : %s\n" "$TP/skija"
printf "  Skia  : %s\n" "$TP/skia"
( cd "$TP/skia" && printf "  Skia HEAD: %s\n" "$(git log --oneline -1 2>/dev/null || echo '?')" )
printf "\n下一步: bash scripts/02_build_skia.sh\n\n"