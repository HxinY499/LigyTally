# 由 build_release.sh、publish_release.sh、release_kit.sh source。

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  echo "这个文件由发布脚本 source，不直接执行。" >&2
  exit 1
fi

set -euo pipefail

# 清单和 APK 走两个域名。清单留在 OSS 默认域名，应用内 kUpdateManifestUrl 写死这条。
# APK 只走自定义域名。OSS 默认域名对 APK 返回 400（ApkDownloadForbidden）。
SECRETS_BUCKET="ligy-tally-release-kit"
RELEASE_BUCKET="ligy-tally-releases"
MANIFEST_BASE="https://ligy-tally-releases.oss-cn-hangzhou.aliyuncs.com"
DOWNLOAD_BASE="https://releases.ligezhang.cn"
EXPECTED_CERT_SHA256="0094e3f2217ee3e700911b640dc44a92374abc6ed4bc9d9d03d5afa65a28a94d"
BUILD_TOOLS_VERSION="36.0.0"

[[ -n "${OSS_REGION:-}" ]] || export OSS_REGION="cn-hangzhou"
[[ -n "${OSS_ENDPOINT:-}" ]] || export OSS_ENDPOINT="https://oss-cn-hangzhou.aliyuncs.com"

release_die() {
  echo "$1" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || release_die "缺少命令: $1"
}

require_oss_auth() {
  require_cmd ossutil
  if [[ -n "${OSS_ACCESS_KEY_ID:-}" && -n "${OSS_ACCESS_KEY_SECRET:-}" ]]; then
    return 0
  fi
  local config="${OSSUTIL_CONFIG_FILE:-$HOME/.ossutilconfig}"
  [[ -f "$config" ]] || release_die "设置 OSS_ACCESS_KEY_ID 和 OSS_ACCESS_KEY_SECRET，或提供 $config"
}

java_major() {
  local home="$1" line ver
  line="$("$home/bin/java" -version 2>&1 | cat)"
  line="${line%%$'\n'*}"
  ver="$(printf '%s\n' "$line" | sed -n 's/.*version "\([^"]*\)".*/\1/p')"
  case "$ver" in
    1.*) ver="${ver#1.}"; ver="${ver%%.*}" ;;
    *) ver="${ver%%.*}" ;;
  esac
  printf '%s\n' "$ver"
}

java_home_ok() {
  local home="$1" major
  [[ -n "$home" && -x "$home/bin/java" ]] || return 1
  major="$(java_major "$home")"
  [[ "$major" =~ ^[0-9]+$ ]] || return 1
  [[ "$major" -ge 17 ]]
}

ensure_java() {
  if java_home_ok "${JAVA_HOME:-}"; then
    export JAVA_HOME
    export PATH="$JAVA_HOME/bin:$PATH"
    return 0
  fi
  local c
  for c in \
    "/Applications/Android Studio.app/Contents/jbr/Contents/Home" \
    "/opt/android-studio/jbr"
  do
    if java_home_ok "$c"; then
      export JAVA_HOME="$c"
      export PATH="$JAVA_HOME/bin:$PATH"
      return 0
    fi
  done
  release_die "需要 JDK 17 或更新版本。设置 JAVA_HOME。"
}

find_apksigner() {
  local roots=() root tool
  [[ -n "${ANDROID_HOME:-}" ]] && roots+=("$ANDROID_HOME")
  if [[ -n "${ANDROID_SDK_ROOT:-}" && "${ANDROID_SDK_ROOT}" != "${ANDROID_HOME:-}" ]]; then
    roots+=("$ANDROID_SDK_ROOT")
  fi
  roots+=("$HOME/Library/Android/sdk" "$HOME/Android/Sdk")
  for root in "${roots[@]}"; do
    tool="$root/build-tools/${BUILD_TOOLS_VERSION}/apksigner"
    if [[ -f "$tool" ]]; then
      printf '%s\n' "$tool"
      return 0
    fi
  done
  if command -v apksigner >/dev/null 2>&1; then
    command -v apksigner
    return 0
  fi
  release_die "找不到 build-tools ${BUILD_TOOLS_VERSION} 的 apksigner。设置 ANDROID_HOME，或执行 sdkmanager \"build-tools;${BUILD_TOOLS_VERSION}\"。"
}

ensure_secrets_bucket() {
  if ! ossutil ls "oss://${SECRETS_BUCKET}" >/dev/null 2>&1; then
    ossutil mb "oss://${SECRETS_BUCKET}" --acl private --region cn-hangzhou
  fi
  ossutil api put-bucket-acl --bucket "$SECRETS_BUCKET" --acl private
  ossutil api put-bucket-public-access-block \
    --bucket "$SECRETS_BUCKET" \
    --public-access-block-configuration '{"BlockPublicAccess":"true"}'
}

fetch_signing_kit() {
  local dest="$1"
  mkdir -p "$dest"
  chmod 700 "$dest"
  ossutil cp "oss://${SECRETS_BUCKET}/keystore.jks" "$dest/keystore.jks" --force \
    || release_die "下载 keystore.jks 失败。先执行 ./scripts/release_kit.sh push <keystore.jks>"
  ossutil cp "oss://${SECRETS_BUCKET}/signing.json" "$dest/signing.json" --force \
    || release_die "下载 signing.json 失败。先执行 ./scripts/release_kit.sh push <keystore.jks>"
  chmod 600 "$dest/keystore.jks" "$dest/signing.json"
  python3 - "$dest" <<'PY'
import json, pathlib, sys
dest = pathlib.Path(sys.argv[1])
data = json.loads((dest / "signing.json").read_text())
alias = str(data.get("alias") or "").strip()
store = data.get("storePassword")
key = data.get("keyPassword") or store
if not alias or not isinstance(store, str) or store == "" or not isinstance(key, str) or key == "":
    raise SystemExit("signing.json 缺少 alias 或密码")
if "\n" in store or "\n" in key or "\n" in alias:
    raise SystemExit("signing.json 的 alias 和密码必须是单行")
(dest / "store-password").write_text(store)
(dest / "key-password").write_text(key)
(dest / "alias").write_text(alias)
for name in ("store-password", "key-password", "alias"):
    (dest / name).chmod(0o600)
PY
}

assert_release_cert() {
  local output="$1" got
  got="$(printf '%s\n' "$output" | sed -n 's/.*SHA-256 digest: *\([0-9A-Fa-f][0-9A-Fa-f]*\).*/\1/p')"
  got="${got%%$'\n'*}"
  got="$(printf '%s' "$got" | tr 'A-F' 'a-f')"
  [[ "$got" == "$EXPECTED_CERT_SHA256" ]] || release_die "证书 SHA-256 是 ${got:-空}，与发布证书不一致"
}

assert_apk_has_no_user_path() {
  local apk="$1"
  if LC_ALL=C grep -a -q -E 'file:///Users/|/Users/|lotsohe' "$apk"; then
    release_die "安装包里有本机用户路径，停止发布"
  fi
  if [[ -n "${HOME:-}" ]] && LC_ALL=C grep -a -q -F -- "$HOME" "$apk"; then
    release_die "安装包里有本机用户路径，停止发布"
  fi
}

write_sha256() {
  python3 - "$1" "$2" <<'PY'
import hashlib, pathlib, sys
src, dest = sys.argv[1:]
digest = hashlib.sha256(pathlib.Path(src).read_bytes()).hexdigest()
pathlib.Path(dest).write_text(f"{digest}  {pathlib.Path(src).name}\n")
PY
}

file_size() {
  python3 -c 'import os, sys; print(os.path.getsize(sys.argv[1]))' "$1"
}

upload_symbols() {
  local dir="$1" version="$2" f rel count
  count="$(find "$dir" -type f | wc -l | tr -d '[:space:]')"
  [[ "$count" -ge 1 ]] || release_die "没有调试符号: $dir"
  while IFS= read -r f; do
    rel="${f#"$dir"/}"
    ossutil cp "$f" "oss://${SECRETS_BUCKET}/symbols/${version}/${rel}" \
      --acl private --force
  done < <(find "$dir" -type f | sort)
}

assert_private_object() {
  local key="$1" acl code url
  acl="$(ossutil stat "oss://${SECRETS_BUCKET}/${key}" | awk -F: '/^ACL/ {gsub(/[[:space:]]/, "", $2); print $2; exit}')"
  [[ "$acl" == "private" ]] || release_die "$key 的 ACL 是 ${acl:-未知}"
  url="https://${SECRETS_BUCKET}.${OSS_ENDPOINT#https://}/${key}"
  code="$(curl -sS -o /dev/null -w '%{http_code}' -I "$url" || true)"
  if [[ "$code" == "200" ]]; then
    ossutil rm "oss://${SECRETS_BUCKET}/${key}" -f || true
    release_die "$key 可以被匿名下载，已删除"
  fi
  [[ "$code" == "403" ]] || release_die "$key 匿名访问返回 HTTP ${code:-空}：$url"
}
