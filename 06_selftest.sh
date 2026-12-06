#!/usr/bin/env bash
# 离线验证：不需要 NDK，也不需要 .so，纯 Java 跑通加载链路。
#
# 用真实的 skija-shared 字节码验证：
#   1. Library.<clinit> 里的 Class.forName("...linux.LibraryFinder") 能成功
#   2. _resourcePath = /org/jetbrains/skija/linux/
#   3. readResource(skija.version) 能读出内容
#   4. jar: 协议下 Library.load() 会把 .so 解压到 <tmpdir>/skija_<version>/
#
# 最后一步 System.load 会因为假 ELF 失败，那是预期行为。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST="$ROOT/test"
TMP="${TMPDIR:-/tmp}/skija-offline-test"

command -v javac >/dev/null || { echo "需要 javac"; exit 1; }

rm -rf "$TMP"
mkdir -p "$TMP/stage/org/jetbrains/skija/linux"

printf "\n== 1. 编译 LibraryFinder ==\n"
javac -encoding UTF-8 --release 8 \
  -d "$TMP/stage" \
  "$ROOT/java/org/jetbrains/skija/linux/LibraryFinder.java" 2>&1 | grep -v 'warning:' || true
echo "  OK"

printf "\n== 2. 生成假 .so / skija.version ==\n"
# 一个 204 字节的假 ELF（足够让 Library 完成解压，但 System.load 会失败）
head -c 204 /dev/urandom > "$TMP/stage/org/jetbrains/skija/linux/libskija.so"
printf '0.93.6' > "$TMP/stage/org/jetbrains/skija/linux/skija.version"
ls -la "$TMP/stage/org/jetbrains/skija/linux/" | sed 's/^/  /'

printf "\n== 3. 找 skija-shared jar ==\n"
# 依次尝试：
#   1) 环境变量 SKIJA_SHARED_JAR
#   2) 工程内 third_party/
#   3) Maven 本地仓库
#   4) 当前目录下任意 .jar（可能含内嵌 skija-shared）
#   5) 从 Maven Central 下载（需要网络）
SHARED=""

try_jar() {
  local c="$1"
  [ -n "$c" ] && [ -f "$c" ] || return 1
  if unzip -l "$c" 2>/dev/null | grep -q 'META-INF/jars/skija-shared'; then
    unzip -p "$c" META-INF/jars/skija-shared-0.93.6.jar > "$TMP/skija-shared.jar" 2>/dev/null \
      && [ -s "$TMP/skija-shared.jar" ] \
      && { SHARED="$TMP/skija-shared.jar"; echo "  从 $(basename "$c") 内嵌 jar 提取"; return 0; }
  fi
  # 本身就是 skija-shared
  if unzip -l "$c" 2>/dev/null | grep -q 'org/jetbrains/skija/impl/Library.class'; then
    SHARED="$c"; echo "  直接使用 $(basename "$c")"; return 0
  fi
  return 1
}

for c in \
  "${SKIJA_SHARED_JAR:-}" \
  "$ROOT/third_party/skija-shared-0.93.6.jar" \
  "$HOME/.m2/repository/org/jetbrains/skija/skija-shared/0.93.6/skija-shared-0.93.6.jar" \
  "$ROOT"/*.jar \
  "$HOME/Download"/*.jar \
  "/sdcard/Download"/*.jar
do
  try_jar "$c" && break
done

# 都找不到就尝试下载
# 注意：skija-shared 不在 Maven Central（那边 404），只在 JetBrains 自己的仓库
if [ -z "$SHARED" ]; then
  echo "  本地没找到，尝试下载 skija-shared..."
  for URL in \
    "https://packages.jetbrains.team/maven/p/skija/maven/org/jetbrains/skija/skija-shared/0.93.6/skija-shared-0.93.6.jar" \
    "https://repo1.maven.org/maven2/org/jetbrains/skija/skija-shared/0.93.6/skija-shared-0.93.6.jar"
  do
    [ -n "$SHARED" ] && break
    if command -v curl >/dev/null 2>&1; then
      if curl -fsSL -m 90 -o "$TMP/skija-shared-dl.jar" "$URL" 2>/dev/null \
         && [ -s "$TMP/skija-shared-dl.jar" ] \
         && unzip -l "$TMP/skija-shared-dl.jar" 2>/dev/null | grep -q 'org/jetbrains/skija/impl/Library.class'; then
        SHARED="$TMP/skija-shared-dl.jar"
        echo "  已下载: $URL"
      fi
    fi
  done
fi

if [ -z "$SHARED" ]; then
  cat <<EOF
  找不到 skija-shared jar，需要它才能验证。

  三个办法（任选其一）：

  A. 把含 skija-shared 的 mod jar 放到 /sdcard/Download/ 下
     （脚本会自动从里面提取）

  B. 直接指定：
     SKIJA_SHARED_JAR=/path/to/skija-shared-0.93.6.jar bash scripts/06_selftest.sh

  C. 手动下载（注意不是 Maven Central，那边没有）：
     curl -L -o skija-shared.jar \\
       https://packages.jetbrains.team/maven/p/skija/maven/org/jetbrains/skija/skija-shared/0.93.6/skija-shared-0.93.6.jar
     然后 SKIJA_SHARED_JAR=./skija-shared.jar bash scripts/06_selftest.sh

EOF
  exit 1
fi
echo "  使用: $SHARED"

printf "\n== 4. 合成测试 jar（jar: 协议）==\n"
cp "$SHARED" "$TMP/bundle.jar"
( cd "$TMP/stage" && jar --update --file "$TMP/bundle.jar" . )
echo "  bundle.jar: $(stat -c%s "$TMP/bundle.jar") bytes"

printf "\n== 5. 编译测试类 ==\n"
javac -encoding UTF-8 -cp "$TMP/bundle.jar" -d "$TMP/stage" "$TEST/RealLibraryTest.java"
echo "  OK"

printf "\n== 6. 跑测试（tmpdir 故意指向不可写路径）==\n\n"
rm -rf "$HOME/skija_0.93.6" /tmp/skija_0.93.6 2>/dev/null

RC=0
java -Djava.io.tmpdir=/proc/self/fd \
     -cp "$TMP/bundle.jar:$TMP/stage" \
     RealLibraryTest || RC=$?

printf "\n"
if [ "$RC" -eq 0 ]; then
  printf "\033[32m=== 离线验证通过：加载链路没问题 ===\033[0m\n"
  printf "剩下的就只有真正编译 libskija.so 了。\n\n"
else
  printf "\033[31m=== 离线验证失败 (rc=%d) ===\033[0m\n\n" "$RC"
fi
exit "$RC"