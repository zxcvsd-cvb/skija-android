#!/usr/bin/env bash
# 把编译好的 skija-linux 打进 mod，替换掉 skija-windows。
#
# 用法：
#   bash scripts/07_patch_mod.sh /path/to/LeaderNextGen-0.1.jar [输出路径]
#
# 做的事：
#   1. 解包 mod
#   2. 删除 META-INF/jars/skija-windows-0.93.6.jar
#   3. 放入 skija-linux-0.93.6.jar（来自 out/skija-android-runtime.jar）
#   4. 改 fabric.mod.json 的 jars 数组
#   5. 重新打包
#   6. 校验：jar 里能读到内嵌 jar，json 合法
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUNTIME="$ROOT/out/skija-android-runtime.jar"

MOD="${1:-}"
OUTJAR="${2:-}"

if [ -z "$MOD" ]; then
  echo "用法: bash scripts/07_patch_mod.sh <mod.jar> [out.jar]"
  exit 1
fi
[ -f "$MOD" ] || { echo "找不到 $MOD"; exit 1; }
[ -f "$RUNTIME" ] || { echo "缺少 $RUNTIME，先跑 scripts/04_package.sh"; exit 1; }
[ -z "$OUTJAR" ] && OUTJAR="${MOD%.jar}-android.jar"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

printf "\n== 1. 解包 ==\n"
unzip -q "$MOD" -d "$WORK/x"
echo "  -> $WORK/x"

printf "\n== 2. 检查内嵌 jar ==\n"
ls -la "$WORK/x/META-INF/jars/" 2>/dev/null | sed 's/^/  /' || echo "  （没有 META-INF/jars）"

printf "\n== 3. 备份 fabric.mod.json ==\n"
FMJ="$WORK/x/fabric.mod.json"
[ -f "$FMJ" ] || { echo "  mod 里没有 fabric.mod.json，不是 Fabric mod？"; exit 1; }
cp "$FMJ" "$WORK/fabric.mod.json.orig"
python3 -c "import json,sys; json.load(open('$FMJ')); print('  JSON 合法')"

printf "\n== 4. 替换内嵌 skija 原生库 ==\n"
# 注意：只删 skija-<平台> 原生库（skija-windows / skija-macos-* / skija-linux），
#       **绝不能删 skija-shared**！那是纯 Java API，必须留着。
mkdir -p "$WORK/x/META-INF/jars"
REMOVED=0
for f in "$WORK/x/META-INF/jars/"skija-*.jar; do
  [ -f "$f" ] || continue
  base="$(basename "$f")"
  case "$base" in
    skija-shared*) echo "  keep $base  (纯 Java API，必须保留)"; continue ;;
  esac
  echo "  rm   $base"
  rm -f "$f"
  REMOVED=1
done
[ "$REMOVED" -eq 0 ] && echo "  （没有旧的原生 skija-*.jar）"

cp "$RUNTIME" "$WORK/x/META-INF/jars/skija-linux-0.93.6.jar"
echo "  +  skija-linux-0.93.6.jar ($(du -h "$RUNTIME" | cut -f1))"

printf "\n== 5. 改 fabric.mod.json 的 jars 数组 ==\n"
python3 - "$FMJ" <<'PY'
import json, sys

path = sys.argv[1]
with open(path, encoding='utf-8') as f:
    mod = json.load(f)

jars = mod.get('jars') or []
print('  原始 jars:')
for j in jars:
    print('   ', j.get('file'))

NEW = 'META-INF/jars/skija-linux-0.93.6.jar'

# 只去掉「原生库」那几项（skija-windows / skija-macos-* / skija-linux），
# 保留 skija-shared（纯 Java API）和其他一切。
def is_native_skija(name):
    name = name.replace('\\', '/')
    base = name.rsplit('/', 1)[-1]
    if not base.startswith('skija-'):
        return False
    if base.startswith('skija-shared'):
        return False
    return True

kept = [j for j in jars if not is_native_skija(j.get('file', ''))]

# 避免重复
kept = [j for j in kept if j.get('file') != NEW]
kept.append({'file': NEW})

mod['jars'] = kept

with open(path, 'w', encoding='utf-8') as f:
    json.dump(mod, f, indent=2, ensure_ascii=False)
    f.write('\n')

print('  修改后 jars:')
for j in kept:
    print('   ', j.get('file'))
PY

printf "\n== 6. 重新打包 ==\n"
rm -f "$OUTJAR"
if command -v zip >/dev/null 2>&1; then
  ( cd "$WORK/x" && zip -q -r -X "$OUTJAR" . )
else
  echo "  （没有 zip，用 Python zipfile）"
  python3 - "$WORK/x" "$OUTJAR" <<'PY'
import os, sys, zipfile

src, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=6) as z:
    for root, dirs, files in os.walk(src):
        dirs.sort()
        for name in sorted(files):
            full = os.path.join(root, name)
            rel = os.path.relpath(full, src).replace(os.sep, '/')
            z.write(full, rel)
print('  entries:', len(zipfile.ZipFile(out).namelist()))
PY
fi
echo "  -> $OUTJAR ($(du -h "$OUTJAR" | cut -f1))"

printf "\n== 7. 校验 ==\n"
OK=0; NG=0
ck() { if eval "$1"; then echo "  OK   $2"; OK=$((OK+1)); else echo "  FAIL $2"; NG=$((NG+1)); fi; }

ck "unzip -l '$OUTJAR' | grep -q 'META-INF/jars/skija-shared-0.93.6.jar'" "skija-shared 仍然保留（关键）"
ck "unzip -l '$OUTJAR' | grep -q 'META-INF/jars/skija-linux-0.93.6.jar'" "内嵌 skija-linux 存在"
ck "! unzip -l '$OUTJAR' | grep -q 'META-INF/jars/skija-windows'" "旧 skija-windows 已移除"
ck "unzip -p '$OUTJAR' META-INF/jars/skija-linux-0.93.6.jar > '$WORK/inner.jar'" "内嵌 jar 可读出"
ck "unzip -Z1 '$WORK/inner.jar' | grep -qx 'org/jetbrains/skija/linux/libskija.so'" "内嵌 jar 含 libskija.so"
ck "unzip -Z1 '$WORK/inner.jar' | grep -qx 'org/jetbrains/skija/linux/LibraryFinder.class'" "内嵌 jar 含 LibraryFinder"
ck "unzip -Z1 '$WORK/inner.jar' | grep -qx 'org/jetbrains/skija/linux/skija.version'" "内嵌 jar 含 skija.version"
ck "unzip -p '$OUTJAR' fabric.mod.json > '$WORK/fmj.json'" "fabric.mod.json 可读出"
ck "python3 -c \"import json;d=json.load(open('$WORK/fmj.json'));assert any('skija-linux' in j['file'] for j in d['jars'])\"" "fabric.mod.json 已指向 skija-linux"

printf "\n== 结果: %d OK, %d FAIL ==\n" "$OK" "$NG"
printf "\n产物: %s\n\n" "$OUTJAR"

if [ "$NG" -ne 0 ]; then
  printf "\033[33m注意：json 或结构有问题，装进游戏前先看上面的 FAIL。\033[0m\n"
  exit 1
fi

cat <<EOF
下一步：
  1. 把 $OUTJAR 放进 Android 版 Minecraft 的 mods 目录
  2. 启动，看日志里有没有出现：
       [skija-android] java.io.tmpdir -> /data/data/.../cache
  3. 如果出现 UnsatisfiedLinkError，说明 out/lib/libskija.so 还不对
     （用 scripts/05_verify.sh 查 16KB 对齐和 JNI 符号）
EOF