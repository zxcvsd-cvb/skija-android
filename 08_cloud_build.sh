#!/usr/bin/env bash
# 方案 A：用 GitHub Actions 云端编译 Skija for Android，并（可选）把 .so 打回 LeaderNextGen。
#
# 为什么需要"换到原生文件系统"：
#   /sdcard 是 FUSE 挂载，git 在它上面做不了 rename，
#   连 `git clone` 都会报 "unable to write file ... .git/objects/pack"。
#   所以本脚本先把工程 rsync/cp 到 $WORK（默认 /tmp），在那边做 git 操作。
#
# 用法：
#   export GH_TOKEN=ghp_xxx                    # PAT，需要 repo + workflow 权限
#   bash scripts/08_cloud_build.sh <owner/repo> [mod 下载地址]
#
# 例：
#   export GH_TOKEN=ghp_xxx
#   bash scripts/08_cloud_build.sh myname/skija-android
#
#   # 想一步拿到打过补丁的 mod（mod 地址必须公网可下载）：
#   bash scripts/08_cloud_build.sh myname/skija-android "https://example.com/Leader.jar"
#
# 不想用 token？也可以纯手动：
#   1. 把 skija-android/ 里除 out/ third_party/ 外的内容推到任意 GitHub 仓库
#   2. 打开 Actions → "Build Skija for Android + Patch LeaderNextGen" → Run workflow
#   3. 跑完在 Artifacts 里下 skija-android-arm64
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="${1:-}"
MOD_URL="${2:-}"

# ---------------------------------------------------------------------------
# 选一个可写的工作区
#   Termux 里 /tmp 常常不可写，所以要自动兜底到 $HOME。
#   注意：不能落在 /sdcard，那里是 FUSE，git 用不了。
# ---------------------------------------------------------------------------
pick_work() {
  local d
  for d in "${WORK:-}" "/tmp/skija-cloud" "$HOME/skija-cloud" \
           "${TMPDIR:-}/skija-cloud" "$HOME/.skija-cloud"; do
    [ -n "$d" ] || continue
    case "$d" in
      /sdcard*|/storage/emulated*) continue ;;
    esac
    # 试着建一下，能建且能写才算
    if mkdir -p "$d" 2>/dev/null && [ -w "$d" ]; then
      echo "$d"
      return 0
    fi
  done
  return 1
}

if ! WORK="$(pick_work)"; then
  echo "找不到可写的工作目录。请手动指定："
  echo "  WORK=\$HOME/skija-cloud bash scripts/08_cloud_build.sh <repo>"
  exit 1
fi

say() { printf "\n\033[36m== %s ==\033[0m\n" "$*"; }
die() { printf "\033[31m%s\033[0m\n" "$*"; exit 1; }

if [ -z "$REPO" ]; then
  cat <<'EOF'
用法: bash scripts/08_cloud_build.sh <owner/repo> [mod 下载地址]

前置:
  export GH_TOKEN=ghp_xxx      # PAT，需勾选 repo + workflow

先决条件:
  1. 该 PAT 对应的账号有权限创建/推送这个仓库
  2. 仓库 Settings → Actions → General → Workflow permissions
     选 "Read and write permissions"（否则 push 后 workflow 可能不被允许）

如果只想先看看流程，可以不给 token：
  手动把工程推到 GitHub，然后在 Actions 页面点 Run workflow，
  一样能拿到产物。
EOF
  exit 1
fi

# ---------------------------------------------------------------------------
# 0. 环境检查
# ---------------------------------------------------------------------------
say "0. 环境检查"
command -v git    >/dev/null || die "需要 git"
command -v curl   >/dev/null || die "需要 curl"
command -v python3>/dev/null || die "需要 python3"

if [ "$WORK" = "$ROOT" ] || [ "${WORK#$ROOT}" != "$WORK" ]; then
  die "WORK($WORK) 不能在工程目录里，否则 git 会遇到同样的 FUSE 问题"
fi
case "$WORK" in
  /sdcard*|/storage/emulated*)
    die "WORK($WORK) 在 /sdcard 上，git 会失败。请改用 /tmp 或 \$HOME" ;;
esac

echo "  工程 : $ROOT"
echo "  工作区: $WORK"

# ---------------------------------------------------------------------------
# 1. 复制到原生文件系统
# ---------------------------------------------------------------------------
say "1. 复制到原生文件系统（绕开 /sdcard 的 FUSE 限制）"
rm -rf "$WORK"
mkdir -p "$WORK" || die "无法创建 $WORK"

# 只复制需要的东西，out/ 和 third_party/ 不带走
copied=0
if command -v rsync >/dev/null 2>&1; then
  rsync -a \
    --exclude 'out/' \
    --exclude 'third_party/' \
    --exclude 'build/' \
    --exclude '.git/' \
    --exclude '*.jar' \
    "$ROOT"/ "$WORK"/ && copied=1
fi

if [ "$copied" -eq 0 ]; then
  echo "  （用 tar 传输）"
  if ( cd "$ROOT" && tar cf - \
        --exclude=out --exclude=third_party --exclude=build \
        --exclude=.git --exclude='*.jar' . ) 2>/dev/null | ( cd "$WORK" && tar xf - ) 2>/dev/null; then
    copied=1
  fi
fi

if [ "$copied" -eq 0 ]; then
  echo "  tar 失败，逐个复制"
  mkdir -p "$WORK/.github/workflows" "$WORK/cmake" "$WORK/java/org/jetbrains/skija/linux" \
           "$WORK/scripts" "$WORK/test"
  cp "$ROOT"/.github/workflows/*.yml "$WORK/.github/workflows/" 2>/dev/null
  cp "$ROOT"/cmake/* "$WORK/cmake/" 2>/dev/null
  cp "$ROOT"/java/MANIFEST.MF "$WORK/java/" 2>/dev/null
  cp "$ROOT"/java/org/jetbrains/skija/linux/*.java "$WORK/java/org/jetbrains/skija/linux/" 2>/dev/null
  cp "$ROOT"/scripts/*.sh "$WORK/scripts/" 2>/dev/null
  cp "$ROOT"/test/*.java "$WORK/test/" 2>/dev/null
  cp "$ROOT"/README.md "$ROOT"/教程.md "$WORK/" 2>/dev/null
  copied=1
fi

echo "  复制后内容："
( cd "$WORK" && find . -maxdepth 1 -mindepth 1 | sort | sed 's/^/    /' )

missing=0
for f in .github/workflows/build-skija-android.yml scripts/01_fetch.sh \
         scripts/02_build_skia.sh scripts/03_build_skija.sh \
         scripts/04_package.sh scripts/05_verify.sh scripts/07_patch_mod.sh; do
  if [ ! -f "$WORK/$f" ]; then
    echo "  ✗ 缺少 $f"
    missing=1
  fi
done

if [ "$missing" -ne 0 ]; then
  echo
  echo "复制没成功。可以手动来："
  echo "  mkdir -p \$HOME/skija-cloud"
  echo "  cp -r $ROOT/. \$HOME/skija-cloud/"
  echo "  WORK=\$HOME/skija-cloud bash scripts/08_cloud_build.sh $REPO"
  exit 1
fi
echo "  关键文件齐全"

# ---------------------------------------------------------------------------
# 2. git 初始化
# ---------------------------------------------------------------------------
say "2. git 初始化"
cd "$WORK"

if [ ! -d .git ]; then
  git init -q
  git symbolic-ref HEAD refs/heads/main
fi

cat > .gitignore <<'GI'
out/
build/
third_party/
*.jar
!scripts/*.jar
GI

git add -A
git -c user.email="skija@local" -c user.name="skija-bot" \
    commit -q -m "Skija for Android arm64 + LeaderNextGen patch" \
  || echo "  （没有新变更可提交）"

echo "  提交: $(git log --oneline -1 2>/dev/null || echo '?')"
echo "  文件数: $(git ls-files | wc -l)"

# ---------------------------------------------------------------------------
# 3. 推送前的 token 校验
# ---------------------------------------------------------------------------
if [ -z "${GH_TOKEN:-}" ]; then
  say "3. 未设置 GH_TOKEN —— 只准备好本地仓库"
  cat <<EOF

已把干净的仓库准备好：$WORK

两种继续方式：

【方式 1】用 token（推荐）
  export GH_TOKEN=ghp_xxx
  bash scripts/08_cloud_build.sh $REPO${MOD_URL:+ "$MOD_URL"}

【方式 2】手动
  cd $WORK
  git remote add origin git@github.com:$REPO.git
  git push -u origin main
  然后去 https://github.com/$REPO/actions 点 "Run workflow"

EOF
  exit 0
fi

API="https://api.github.com"
hdr=(-H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json")

say "3. 校验 token 与仓库"

# 格式检查：拦住「粘了示例文字」这种低级错误
case "$GH_TOKEN" in
  ghp_*|github_pat_*) ;;
  *)
    echo
    echo "GH_TOKEN 格式不对："
    echo "  当前值: $GH_TOKEN"
    echo
    echo "  GitHub token 必须以 ghp_ 开头（经典令牌），"
    echo "  或者 github_pat_ 开头（细粒度令牌）。"
    echo
    echo "  你大概是把教程里的示例文字原样粘进去了。"
    echo "  正确做法："
    echo "    1. 打开 https://github.com/settings/tokens/new"
    echo "    2. 勾 repo + workflow"
    echo "    3. 点 Generate token"
    echo "    4. 复制页面上那串 ghp_xxxxx"
    echo "    5. export GH_TOKEN=ghp_真的那串"
    echo
    exit 1
    ;;
esac

# 长度粗查：经典令牌一般是 ghp_ + 36 位
if [ "${#GH_TOKEN}" -lt 20 ]; then
  echo "GH_TOKEN 太短（${#GH_TOKEN} 字符），不像真的 token"
  exit 1
fi

ME=$(curl -s "${hdr[@]}" "$API/user" \
     | python3 -c "import json,sys;print(json.load(sys.stdin).get('login',''))" 2>/dev/null)
if [ -z "$ME" ]; then
  die "token 无效或没网络。手动创建一个 PAT：https://github.com/settings/tokens"
fi
echo "  登录为: $ME"

# 允许只写仓库名（不含 owner），自动补成 <你的用户名>/<仓库名>
case "$REPO" in
  */*) ;;
  *) REPO="$ME/$REPO"; echo "  仓库名补全为: $REPO" ;;
esac

CODE=$(curl -s -o /dev/null -w '%{http_code}' "${hdr[@]}" "$API/repos/$REPO")
if [ "$CODE" = "404" ]; then
  OWNER="${REPO%%/*}"
  NAME="${REPO#*/}"
  echo "  仓库不存在，创建 $OWNER/$NAME"
  if [ "$OWNER" = "$ME" ]; then
    RESP=$(curl -s "${hdr[@]}" -X POST "$API/user/repos" \
      -d "{\"name\":\"$NAME\",\"private\":true,\"description\":\"Skija for Android arm64\"}")
  else
    RESP=$(curl -s "${hdr[@]}" -X POST "$API/orgs/$OWNER/repos" \
      -d "{\"name\":\"$NAME\",\"private\":true}")
  fi
  echo "$RESP" | python3 -c "import json,sys;d=json.load(sys.stdin);print('  ->',d.get('full_name') or d.get('message'))" 2>/dev/null
  sleep 2
elif [ "$CODE" = "200" ]; then
  echo "  仓库已存在"
else
  die "无法访问 $REPO (HTTP $CODE)"
fi

# ---------------------------------------------------------------------------
# 4. 推送
# ---------------------------------------------------------------------------
say "4. 推送"
REMOTE="https://x-access-token:${GH_TOKEN}@github.com/${REPO}.git"
git remote remove origin 2>/dev/null || true
git remote add origin "$REMOTE"

if git push -q -u origin main --force 2>/tmp/skija-push.err; then
  echo "  推送成功"
else
  echo "  推送失败："
  sed 's/^/    /' /tmp/skija-push.err | head -20
  cat <<EOF

  对照处理：
   - "Password authentication" / "Support for password authentication was removed"
     -> 不能用账号密码，必须用 PAT（ghp_ 开头）
   - "refusing to allow a Personal Access Token to create or update workflow"
     -> PAT 缺 workflow 权限，去重新生成并勾上 "workflow"
   - "403" / "Permission denied"
     -> PAT 缺 repo 权限，或该仓库不属于你
   - "protected branch" / "branch protection"
     -> 仓库 main 有保护规则，先去 Settings → Branches 关掉

EOF
  exit 1
fi

# 别把 token 留在 .git/config
git remote set-url origin "https://github.com/${REPO}.git"

# ---------------------------------------------------------------------------
# 5. 触发 workflow
# ---------------------------------------------------------------------------
say "5. 触发 workflow"
WF="build-skija-android.yml"

# 有些仓库 Actions 默认关闭，先尝试 enable（失败不致命）
curl -s "${hdr[@]}" -X PUT \
  "$API/repos/$REPO/actions/workflows/$WF/enable" >/dev/null 2>&1 || true

sleep 3

if [ -n "$MOD_URL" ]; then
  BODY=$(python3 -c "
import json,sys
print(json.dumps({'ref':'main','inputs':{'mod_url':sys.argv[1]}}))" "$MOD_URL")
else
  BODY='{"ref":"main"}'
fi

HTTP=$(curl -s "${hdr[@]}" -X POST \
  "$API/repos/$REPO/actions/workflows/$WF/dispatches" \
  -d "$BODY" -o /tmp/skija-dispatch.out -w '%{http_code}')

if [ "$HTTP" != "204" ] && [ "$HTTP" != "201" ]; then
  echo "  触发返回 HTTP $HTTP"
  cat /tmp/skija-dispatch.out 2>/dev/null | head -c 400
  echo
  echo "  可能原因："
  echo "   - workflow 文件名不对（应为 $WF）"
  echo "   - 仓库 Actions 被禁用：Settings → Actions → General"
  echo "   - token 缺 workflow 权限"
  echo
  echo "  也可以手动点： https://github.com/$REPO/actions"
  exit 1
fi
echo "  已触发"

# ---------------------------------------------------------------------------
# 6. 等构建
# ---------------------------------------------------------------------------
say "6. 等待构建"
RUN_ID=""
for i in $(seq 1 24); do
  sleep 5
  RUN_ID=$(curl -s "${hdr[@]}" \
    "$API/repos/$REPO/actions/runs?per_page=1" \
    | python3 -c "
import json,sys
d=json.load(sys.stdin)
r=(d.get('workflow_runs') or [])
print(r[0]['id'] if r else '')" 2>/dev/null)
  [ -n "$RUN_ID" ] && break
done

if [ -z "$RUN_ID" ]; then
  echo "  没找到 run，去网页看：https://github.com/$REPO/actions"
  exit 1
fi

echo "  run id : $RUN_ID"
echo "  进度   : https://github.com/$REPO/actions/runs/$RUN_ID"
echo
echo "  预计 40~90 分钟。可以关掉这个终端，稍后用："
echo "    bash scripts/09_fetch_artifact.sh $REPO $RUN_ID"

# 前台轮询（Ctrl-C 可退出，不影响云端构建）
START=$(date +%s)
while :; do
  READ=$(curl -s "${hdr[@]}" "$API/repos/$REPO/actions/runs/$RUN_ID" \
    | python3 -c "
import json,sys
d=json.load(sys.stdin)
print(d.get('status','?'), d.get('conclusion') or '')" 2>/dev/null)
  ELAPSED=$(( $(date +%s) - START ))
  printf "  [%02d:%02d] %s\n" $((ELAPSED/60)) $((ELAPSED%60)) "$READ"

  case "$READ" in
    completed*) break ;;
  esac
  sleep 45
done

CONCL="${READ#completed }"
say "结果: $CONCL"

if [ "$CONCL" != "success" ]; then
  echo "  构建失败，看日志："
  echo "  https://github.com/$REPO/actions/runs/$RUN_ID"
  echo
  echo "  常见原因见 README 的「排错」一节。"
  exit 1
fi

# ---------------------------------------------------------------------------
# 7. 下载产物
# ---------------------------------------------------------------------------
say "7. 下载产物"
OUT="$ROOT/out"
mkdir -p "$OUT"
bash "$ROOT/scripts/09_fetch_artifact.sh" "$REPO" "$RUN_ID" || exit 1

echo
say "完成"
ls -la "$OUT" | sed 's/^/  /'
if [ -f "$OUT/LeaderNextGen-android.jar" ]; then
  echo
  echo "  可直接安装： $OUT/LeaderNextGen-android.jar"
else
  echo
  echo "  只有 .so + runtime jar。要补进 leader："
  echo "    bash scripts/07_patch_mod.sh LeaderNextGen-0.1.jar"
fi