#!/usr/bin/env bash
# 一键发布：把当前产物推到 GitHub（zxcvsd-cvb/skija-android）。
#
#   bash publish_github.sh [--tag vX] [--no-source]
#
# 做的事：
#   1. 从 pkg2/org/jetbrains/skija/linux/skija.version 读出当前版本号，
#      tag 默认 = "v<版本号>"（例如 v0.93.6-android-v4）
#   2. 确保三个产物都在 release-v4 目录里（不存在就从 build 目录拷）
#   3. 建 / 复用 Release，逐个上传（同名先删后传），带重试
#   4. 把改了源码的文件同步进仓库（java_src/... LibraryFinder.java、
#      extra/*.cc、RELEASE_NOTES）
#
# 需要 GH_TOKEN 环境变量（fine-grained PAT，需要 contents + releases 写权限）。
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE"

TAG=""
SYNC_SOURCE=1
while [ $# -gt 0 ]; do
  case "$1" in
    --tag) TAG="$2"; shift 2 ;;
    --no-source) SYNC_SOURCE=0; shift ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

VER="$(cat pkg2/org/jetbrains/skija/linux/skija.version)"
[ -n "$TAG" ] || TAG="v$VER"
echo "== version: $VER   tag: $TAG"

OUT="$HERE/release-v4"
mkdir -p "$OUT"
[ -f "$OUT/libskija.so" ]                 || cp -f out_android/libskija.so "$OUT/"
[ -f "$OUT/skija-android-0.93.6.jar" ]    || cp -f skija-android-0.93.6.jar "$OUT/"
[ -f "$OUT/LeaderNextGen-android.jar" ]   || cp -f mod/LeaderNextGen-android.jar "$OUT/"
(cd "$OUT" && sha256sum libskija.so skija-android-0.93.6.jar LeaderNextGen-android.jar > SHA256SUMS.txt)
echo "== artifacts"; (cd "$OUT" && ls -l && cat SHA256SUMS.txt)

[ -n "${GH_TOKEN:-}" ] || { echo "GH_TOKEN 未设置" >&2; exit 1; }

TAG="$TAG" SYNC_SOURCE="$SYNC_SOURCE" OUT="$OUT" HERE="$HERE" python3 -u - <<'PY'
import json, os, sys, time, base64, urllib.parse, urllib.request, urllib.error

TOKEN = os.environ["GH_TOKEN"]
OWNER, REPO = "zxcvsd-cvb", "skija-android"
TAG = os.environ["TAG"]
OUT = os.environ["OUT"]
HERE = os.environ["HERE"]

def call(method, path, data=None, raw=None, ctype="application/json", tries=6):
    body = raw if raw is not None else (json.dumps(data).encode() if data is not None else None)
    last = None
    for att in range(1, tries + 1):
        url = path if path.startswith("http") else "https://api.github.com" + path
        r = urllib.request.Request(url, data=body, method=method)
        r.add_header("Authorization", "Bearer " + TOKEN)
        r.add_header("Accept", "application/vnd.github+json")
        r.add_header("X-GitHub-Api-Version", "2022-11-28")
        if body is not None:
            r.add_header("Content-Type", ctype)
        try:
            with urllib.request.urlopen(r, timeout=300) as resp:
                t = resp.read()
                return resp.status, (json.loads(t) if t else None)
        except urllib.error.HTTPError as e:
            return e.code, e.read().decode(errors="replace")
        except Exception as e:
            last = e
            print(f"   retry {att}/{tries}: {type(e).__name__}", flush=True)
            time.sleep(3 * att)
    raise last

# ---------- release ----------
notes_path = os.path.join(OUT, "RELEASE_NOTES.md")
if not os.path.exists(notes_path):
    notes_path = os.path.join(HERE, "README-android-skija.md")
BODY = open(notes_path, encoding="utf-8").read() if os.path.exists(notes_path) else ""

s, rel = call("GET", f"/repos/{OWNER}/{REPO}/releases/tags/{TAG}")
if s == 200:
    print("== release exists:", rel["html_url"], flush=True)
else:
    s2, rel = call("POST", f"/repos/{OWNER}/{REPO}/releases",
                   {"tag_name": TAG, "name": f"Skija 0.93.6 for Android · {TAG}",
                    "body": BODY, "draft": False, "prerelease": False})
    if s2 not in (200, 201):
        sys.exit(f"create release failed: {s2} {rel}")
    print("== release created:", rel["html_url"], flush=True)

existing = {a["name"]: a["id"] for a in rel.get("assets", [])}
for f in ["libskija.so", "skija-android-0.93.6.jar", "LeaderNextGen-android.jar", "SHA256SUMS.txt"]:
    p = os.path.join(OUT, f)
    if not os.path.exists(p):
        print("skip (missing):", f, flush=True); continue
    if f in existing:
        call("DELETE", f"/repos/{OWNER}/{REPO}/releases/assets/{existing[f]}")
    data = open(p, "rb").read()
    up = (f"https://uploads.github.com/repos/{OWNER}/{REPO}/releases/"
          f"{rel['id']}/assets?name={urllib.parse.quote(f)}")
    st, bb = call("POST", up, raw=data, ctype="application/octet-stream")
    print(f"   upload {f}: {st}", flush=True)
    if st not in (200, 201):
        print("     ", str(bb)[:300], flush=True)

# ---------- source sync ----------
if os.environ.get("SYNC_SOURCE", "1") == "1":
    files = [
        ("java_src/org/jetbrains/skija/linux/LibraryFinder.java",
         os.path.join(HERE, "java_src/org/jetbrains/skija/linux/LibraryFinder.java")),
        ("extra/DirectContext_android.cc",
         os.path.join(HERE, "extra/DirectContext_android.cc")),
        ("build/build_android.sh", os.path.join(HERE, "build_android.sh")),
        ("build/cc_one.sh", os.path.join(HERE, "cc_one.sh")),
        ("build/link_android.sh", os.path.join(HERE, "link_android.sh")),
        ("RELEASE_NOTES-v4.md", os.path.join(OUT, "RELEASE_NOTES-v4.md")),
    ]
    for rel_path, local in files:
        if not os.path.exists(local):
            continue
        want = open(local, "rb").read()
        gh_path = "android/" + rel_path
        st, cur = call("GET", f"/repos/{OWNER}/{REPO}/contents/{gh_path}")
        if st == 200 and isinstance(cur, dict):
            have = base64.b64decode(cur["content"].replace("\n", ""))
            if have == want:
                print("   source unchanged:", gh_path, flush=True); continue
            sha = cur["sha"]; msg = f"更新 {rel_path}"
        else:
            sha = None; msg = f"添加 {rel_path}"
        payload = {"message": msg, "content": base64.b64encode(want).decode(),
                   "branch": "main"}
        if sha:
            payload["sha"] = sha
        st, bb = call("PUT", f"/repos/{OWNER}/{REPO}/contents/{gh_path}", payload)
        print(f"   source {gh_path}: {st}", flush=True)

print("== done:", rel["html_url"], flush=True)
PY
