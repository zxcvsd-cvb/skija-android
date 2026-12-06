#!/usr/bin/env bash
# 把编译好的 Android 版 Skija 运行时打进 LeaderNextGen mod。
#
# 用法：
#   bash patch_mod.sh <LeaderNextGen-0.1.jar> [输出.jar] [--strip-windows]
#
# 做的事：
#   1. 解包 mod
#   2. 放入 META-INF/jars/skija-linux-0.93.6.jar（= 本工程产出的 skija-android-0.93.6.jar）
#   3. 默认保留 skija-windows（桌面端仍可用，Android 不会碰它）；
#      加 --strip-windows 则删掉，省 8.7 MB
#   4. 改 fabric.mod.json 的 jars 数组
#   5. 重新打包（保持原条目顺序与压缩方式）
#   6. 校验
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUNTIME="$HERE/skija-android-0.93.6.jar"
INNER_NAME="skija-linux-0.93.6.jar"

MOD=""
OUTJAR=""
STRIP_WIN=0
for a in "$@"; do
  case "$a" in
    --strip-windows) STRIP_WIN=1 ;;
    *) if [ -z "$MOD" ]; then MOD="$a"; elif [ -z "$OUTJAR" ]; then OUTJAR="$a"; fi ;;
  esac
done

if [ -z "$MOD" ]; then
  echo "用法: bash patch_mod.sh <LeaderNextGen-0.1.jar> [输出.jar] [--strip-windows]"
  exit 1
fi
[ -f "$MOD" ] || { echo "找不到 $MOD"; exit 1; }
[ -f "$RUNTIME" ] || { echo "缺少 $RUNTIME"; exit 1; }
[ -z "$OUTJAR" ] && OUTJAR="${MOD%.jar}-android.jar"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo
echo "== 1. 输入 =="
echo "  mod     : $MOD ($(du -h "$MOD" | cut -f1))"
echo "  runtime : $RUNTIME ($(du -h "$RUNTIME" | cut -f1))"
echo "  模式    : $([ "$STRIP_WIN" -eq 1 ] && echo '仅 Android（删除 windows）' || echo '跨平台（保留 windows）')"

echo
echo "== 2. 重新打包 =="
python3 - "$MOD" "$OUTJAR" "$RUNTIME" "$INNER_NAME" "$STRIP_WIN" <<'PY'
import json, sys, zipfile, shutil, os

src, dst, runtime, inner_name, strip_win = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5] == '1'
inner_path = 'META-INF/jars/' + inner_name

zin = zipfile.ZipFile(src)
infos = zin.infolist()

print('  原始内嵌 jar:')
for i in infos:
    if i.filename.startswith('META-INF/jars/'):
        print(f'    {i.filename}  ({i.file_size:,} B)')

# 读出 fabric.mod.json
mod = json.loads(zin.read('fabric.mod.json').decode('utf-8'))
jars = mod.get('jars') or []

# 去掉所有旧 skija-* 项，再按需重建
kept = [j for j in jars if 'skija' not in j.get('file', '')]
order = [j['file'] for j in jars]
skija_items = [j['file'] for j in jars if 'skija' in j.get('file', '')]

new_items = []
if not strip_win:
    for f in skija_items:
        if 'windows' in f:
            new_items.append(f)
    for f in skija_items:
        if 'shared' in f:
            new_items.append(f)
new_items.append(inner_path)

# 尽量保持原来的位置：把新列表塞回 skija 项原本出现的位置
result = []
inserted = False
for f in order:
    if 'skija' in f:
        if not inserted:
            result.extend(new_items)
            inserted = True
        continue
    result.append(f)
if not inserted:
    result.extend(new_items)

mod['jars'] = [{'file': f} for f in result]
print('  新 jars 数组:')
for f in result:
    print(f'    {f}')

tmp = dst + '.tmp'
zout = zipfile.ZipFile(tmp, 'w', zipfile.ZIP_DEFLATED, compresslevel=6)
written = set()

# 1) 先写 fabric.mod.json（内容已更新），位置沿用原顺序
fmj_written = False

def write_bytes(name, data):
    zi = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
    zi.compress_type = zipfile.ZIP_DEFLATED
    zi.external_attr = 0o644 << 16
    zout.writestr(zi, data)
    written.add(name)

for i in infos:
    n = i.filename
    if n in written:
        continue
    if n == 'fabric.mod.json':
        write_bytes(n, json.dumps(mod, separators=(',', ':')).encode('utf-8'))
        fmj_written = True
        continue
    if n.startswith('META-INF/jars/skija-windows') and strip_win:
        print(f'    - 删除 {n}')
        continue
    if n.startswith('META-INF/jars/skija-'):
        # 旧的 skija-* 内嵌 jar 全部丢弃，改由 new_items 决定
        continue
    data = zin.read(n)
    zi = zipfile.ZipInfo(n, date_time=i.date_time)
    zi.compress_type = zipfile.ZIP_DEFLATED
    zi.external_attr = i.external_attr
    zout.writestr(zi, data)
    written.add(n)

# 2) 追加需要的 skija 内嵌 jar
for f in result:
    if not f.startswith('META-INF/jars/skija-'):
        continue
    if f in written:
        continue
    if f == inner_path:
        data = open(runtime, 'rb').read()
    else:
        data = zin.read(f)
    write_bytes(f, data)
    print(f'    + 写入 {f} ({len(data):,} B)')

if not fmj_written:
    write_bytes('fabric.mod.json', json.dumps(mod, separators=(',', ':')).encode('utf-8'))

zout.close()
zin.close()
os.replace(tmp, dst)
print(f'  -> {dst} ({os.path.getsize(dst):,} B)')
PY

echo
echo "== 3. 校验 =="
# 注意：脚本开了 pipefail，`unzip -l | grep -q` 会因 unzip 收到 SIGPIPE 而假失败，
# 所以这里先把清单落到文件里再判断。
unzip -Z1 "$OUTJAR" > "$WORK/out.list" 2>/dev/null
unzip -p "$OUTJAR" 'META-INF/jars/skija-linux-0.93.6.jar' > "$WORK/inner.jar" 2>/dev/null || true
unzip -Z1 "$WORK/inner.jar" > "$WORK/inner.list" 2>/dev/null || true
unzip -p "$OUTJAR" fabric.mod.json > "$WORK/fmj.json" 2>/dev/null || true

OK=0; NG=0
ck() { if eval "$1" >/dev/null 2>&1; then echo "  OK   $2"; OK=$((OK+1)); else echo "  FAIL $2"; NG=$((NG+1)); fi; }

ck "grep -qxF 'META-INF/jars/$INNER_NAME' '$WORK/out.list'"      "内嵌 $INNER_NAME 存在"
if [ "$STRIP_WIN" -eq 1 ]; then
  ck "! grep -q 'skija-windows' '$WORK/out.list'"                "旧 skija-windows 已移除"
else
  ck "grep -q 'skija-windows' '$WORK/out.list'"                  "skija-windows 保留（桌面端可用）"
fi
ck "[ -s '$WORK/inner.jar' ]"                                    "内嵌 jar 可读出"
ck "grep -qxF 'org/jetbrains/skija/linux/libskija.so' '$WORK/inner.list'"         "含 libskija.so"
ck "grep -qxF 'org/jetbrains/skija/linux/LibraryFinder.class' '$WORK/inner.list'" "含 LibraryFinder"
ck "grep -qxF 'org/jetbrains/skija/linux/skija.version' '$WORK/inner.list'"       "含 skija.version"
ck "grep -qxF 'META-INF/jars/skija-shared-0.93.6.jar' '$WORK/out.list'"           "skija-shared 仍在"
ck "python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert any(\"skija-linux\" in j[\"file\"] for j in d[\"jars\"])' '$WORK/fmj.json'"   "fabric.mod.json 已含 skija-linux"
ck "python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert any(\"skija-shared\" in j[\"file\"] for j in d[\"jars\"])' '$WORK/fmj.json'"  "fabric.mod.json 保留 skija-shared"
ck "unzip -tq '$OUTJAR'"                                          "zip 完整性"
ck "grep -qxF 'META-INF/MANIFEST.MF' '$WORK/out.list'"            "MANIFEST.MF 保留"
ck "python3 -c 'import sys; d=open(sys.argv[1],\"rb\").read(); assert d[:4]==b\"PK\\x03\\x04\"' '$OUTJAR'" "zip 头正常"

echo
echo "== 结果: $OK OK, $NG FAIL =="
echo "产物: $OUTJAR"
[ "$NG" -eq 0 ] || exit 1
