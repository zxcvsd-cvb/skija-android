#!/usr/bin/env bash
# 打包 skija-android-runtime.jar
#
# 目标结构（与 skija-windows-0.93.6.jar 对称）：
#   /org/jetbrains/skija/linux/LibraryFinder.class
#   /org/jetbrains/skija/linux/skija.version
#   /org/jetbrains/skija/linux/libskija.so
#   /META-INF/maven/org.jetbrains.skija/skija-linux/pom.properties
#
# 这样 skija-shared 的 Library 在 Android 上就能原样加载。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/out"
JAVA_SRC="$ROOT/java"
LIB="$OUT/lib/libskija.so"
STAGE="$OUT/stage"
JAR="$OUT/skija-android-runtime.jar"
VERSION="${SKIJA_VERSION:-0.93.6}"

[ -f "$LIB" ] || { echo "缺少 $LIB，先跑 scripts/03_build_skija.sh"; exit 1; }

if [ -z "${JAVA_HOME:-}" ]; then
  JAVA_HOME="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
  export JAVA_HOME
fi

printf "\n== 编译 LibraryFinder ==\n"
rm -rf "$STAGE"
mkdir -p "$STAGE/org/jetbrains/skija/linux"

javac -encoding UTF-8 --release 8 \
  -d "$STAGE" \
  "$JAVA_SRC/org/jetbrains/skija/linux/LibraryFinder.java"

echo "  LibraryFinder.class: $(stat -c%s "$STAGE/org/jetbrains/skija/linux/LibraryFinder.class") bytes"

printf "\n== 拷贝 .so 与版本号 ==\n"
cp "$LIB" "$STAGE/org/jetbrains/skija/linux/libskija.so"
# skija.version 会被 Library.readResource 读出来，拼成解压目录名 skija_<version>
printf '%s' "$VERSION" > "$STAGE/org/jetbrains/skija/linux/skija.version"

echo "  libskija.so: $(du -h "$LIB" | cut -f1)"
echo "  skija.version: $VERSION"

printf "\n== 写入 Maven 元数据（对齐官方布局）==\n"
MD="$STAGE/META-INF/maven/org.jetbrains.skija/skija-linux"
mkdir -p "$MD"
cat > "$MD/pom.properties" <<EOF
artifactId=skija-linux
groupId=org.jetbrains.skija
version=$VERSION
EOF

# fabric.mod.json：与 skija-windows 一致，让 Fabric loader 认这个内嵌 jar
cat > "$STAGE/fabric.mod.json" <<EOF
{
  "schemaVersion": 1,
  "id": "org_jetbrains_skija_skija-linux",
  "version": "$VERSION",
  "name": "skija-linux",
  "custom": {
    "fabric-loom:generated": true
  }
}
EOF

printf "\n== 打包 jar ==\n"
rm -f "$JAR"
( cd "$STAGE" && jar --create --file "$JAR" --manifest "$JAVA_SRC/MANIFEST.MF" . )

ls -la "$JAR" | awk '{printf "  %s  %.1f MB\n", $9, $5/1048576}'

printf "\n== 内容预览 ==\n"
jar --list --file "$JAR" | sed 's/^/  /'

cat <<EOF

完成：$JAR

安装方式（二选一）：

【A】替换 mod 里的 skija-windows（推荐）
  unzip LeaderNextGen-0.1.jar -d lng
  rm lng/META-INF/jars/skija-windows-0.93.6.jar
  cp $JAR lng/META-INF/jars/skija-linux-0.93.6.jar
  并同步修改 lng/fabric.mod.json 的 jars 数组：
     {"file":"META-INF/jars/skija-linux-0.93.6.jar"}
  重新打包：cd lng && zip -r ../LeaderNextGen-android.jar .

【B】不改 mod
  把本 jar 放到 classpath，同时保证 skija-shared 可见。

验证: bash scripts/05_verify.sh
EOF
