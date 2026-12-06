#!/usr/bin/env bash
# 单独下载某次 workflow run 的产物。
#
# 用法：
#   export GH_TOKEN=ghp_xxx
#   bash scripts/09_fetch_artifact.sh <owner/repo> [run_id]
#
# run_id 不填则取最近一次 run。
#
# 产物会解压到 out/：
#   out/lib/libskija.so
#   out/skija-android-runtime.jar
#   out/LeaderNextGen-android.jar   （如果 workflow 里填了 mod_url）
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="${1:-}"
RUN_ID="${2:-}"

if [ -z "$REPO" ]; then
  echo "用法: bash scripts/09_fetch_artifact.sh <owner/repo> [run_id]"
  exit 1
fi
if [ -z "${GH_TOKEN:-}" ]; then
  echo "请先 export GH_TOKEN=ghp_xxx"
  exit 1
fi

API="https://api.github.com"
hdr=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json")

# 1. 找 run
if [ -z "$RUN_ID" ]; then
  echo "== 查找最近的 run =="
  RUN_ID=$(curl -s "${hdr[@]}" "$API/repos/$REPO/actions/runs?per_page=1" \
    | python3 -c "
import json,sys
d=json.load(sys.stdin)
r=(d.get('workflow_runs') or [])
if not r:
    sys.exit('没有找到任何 run')
print(r[0]['id'])" 2>/dev/null)
  [ -n "$RUN_ID" ] || { echo "没找到 run"; exit 1; }
fi
echo "  run id: $RUN_ID"

# 2. 检查状态
echo "== 检查状态 =="
INFO=$(curl -s "${hdr[@]}" "$API/repos/$REPO/actions/runs/$RUN_ID" \
  | python3 -c "
import json,sys
d=json.load(sys.stdin)
print(d.get('status','?'), d.get('conclusion') or '-')" 2>/dev/null)
echo "  $INFO"

case "$INFO" in
  "completed success") ;;
  completed*)
    echo "  这次 run 没成功，不下载。"
    echo "  看日志: https://github.com/$REPO/actions/runs/$RUN_ID"
    exit 1
    ;;
  *)
    echo "  还在跑，等它完成再来。"
    echo "  进度: https://github.com/$REPO/actions/runs/$RUN_ID"
    exit 1
    ;;
esac

# 3. 找 artifact
echo "== 查找 artifact =="
ART=$(curl -s "${hdr[@]}" "$API/repos/$REPO/actions/runs/$RUN_ID/artifacts" \
  | python3 -c "
import json,sys
d=json.load(sys.stdin)
a=(d.get('artifacts') or [])
if not a:
    sys.exit('没有 artifact')
print(a[0]['archive_download_url'])" 2>/dev/null)
[ -n "$ART" ] || { echo "  没有 artifact"; exit 1; }

# 4. 下载
OUT="$ROOT/out"
mkdir -p "$OUT"
ZIP="$OUT/artifact.zip"

echo "== 下载 =="
# artifact 接口会 302 到 blob storage，必须跟随重定向，且不能带 Authorization
curl -sL -H "Authorization: Bearer $GH_TOKEN" -o "$ZIP" "$ART"
SZ=$(stat -c%s "$ZIP" 2>/dev/null || echo 0)
echo "  $SZ bytes"

if [ "$SZ" -lt 1000 ]; then
  echo "  下载内容太小，可能失败："
  head -c 300 "$ZIP"
  echo
  rm -f "$ZIP"
  exit 1
fi

# 5. 解压
echo "== 解压到 $OUT =="
if command -v unzip >/dev/null 2>&1; then
  unzip -o -q "$ZIP" -d "$OUT"
else
  python3 - "$ZIP" "$OUT" <<'PY'
import sys, zipfile
zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])
PY
fi
rm -f "$ZIP"

echo "== 结果 =="
find "$OUT" -maxdepth 3 -type f \( -name '*.so' -o -name '*.jar' \) \
  -printf '  %-50p %10s bytes\n' 2>/dev/null || ls -laR "$OUT" | sed 's/^/  /'

# 6. 简单校验
SO=$(find "$OUT" -name 'libskija.so' | head -1)
if [ -n "$SO" ]; then
  if head -c 4 "$SO" | od -An -tx1 | grep -q '7f 45 4c 46'; then
    echo "  libskija.so: ELF 头正确"
  else
    echo "  ⚠ libskija.so 不是有效 ELF，可能构建有问题"
  fi
fi