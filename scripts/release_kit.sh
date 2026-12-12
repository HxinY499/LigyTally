#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT_DIR/scripts/release_common.sh"

usage() {
  echo "用法: $0 push <keystore.jks>" >&2
  echo "密码从环境变量 LIGY_STORE_PASSWORD 读取。LIGY_KEY_PASSWORD 默认同存储密码，LIGY_KEY_ALIAS 默认 ligy-tally。" >&2
  exit 1
}

[[ "${1:-}" == "push" && -n "${2:-}" && -f "$2" ]] || usage

KEYSTORE_PATH="$2"
[[ -n "${LIGY_STORE_PASSWORD:-}" ]] || release_die "设置 LIGY_STORE_PASSWORD"
[[ "$LIGY_STORE_PASSWORD" != *$'\n'* ]] || release_die "LIGY_STORE_PASSWORD 必须是单行"
KEY_PASSWORD="${LIGY_KEY_PASSWORD:-$LIGY_STORE_PASSWORD}"
[[ "$KEY_PASSWORD" != *$'\n'* ]] || release_die "LIGY_KEY_PASSWORD 必须是单行"
[[ -n "$KEY_PASSWORD" ]] || release_die "LIGY_KEY_PASSWORD 是空的"
KEY_ALIAS="${LIGY_KEY_ALIAS:-ligy-tally}"
[[ "$KEY_ALIAS" != *$'\n'* && -n "$KEY_ALIAS" ]] || release_die "LIGY_KEY_ALIAS 必须是非空单行"

require_oss_auth
require_cmd python3
require_cmd curl
export LIGY_STORE_PASSWORD
ensure_java

WORK_DIR="$(mktemp -d /tmp/ligy-tally-kit.XXXXXX)"
cleanup() {
  unset LIGY_STORE_PASSWORD LIGY_KEY_PASSWORD KEY_PASSWORD || true
  rm -rf -- "$WORK_DIR"
}
trap cleanup EXIT

if ! "$JAVA_HOME/bin/keytool" -list \
  -keystore "$KEYSTORE_PATH" \
  -alias "$KEY_ALIAS" \
  -storepass:env LIGY_STORE_PASSWORD >"$WORK_DIR/keytool.txt" 2>&1; then
  release_die "无法读取密钥库。检查 LIGY_STORE_PASSWORD 和 alias。"
fi
python3 - "$EXPECTED_CERT_SHA256" "$WORK_DIR/keytool.txt" <<'PY'
import re, sys
expect, path = sys.argv[1:]
text = open(path, encoding="utf-8", errors="replace").read()
match = re.search(r"SHA-?256\)?\s*[:：]\s*([0-9A-Fa-f:]+)", text)
if not match:
    raise SystemExit("keytool 输出里没有 SHA-256")
got = match.group(1).replace(":", "").lower()
if got != expect.lower():
    raise SystemExit(f"证书 SHA-256 是 {got}，与发布证书不一致")
PY

export LIGY_KEY_PASSWORD_VALUE="$KEY_PASSWORD"
export LIGY_KEY_ALIAS_VALUE="$KEY_ALIAS"
python3 - "$WORK_DIR/signing.json" <<'PY'
import json, os, pathlib, sys
path = pathlib.Path(sys.argv[1])
payload = {
    "alias": os.environ["LIGY_KEY_ALIAS_VALUE"],
    "storePassword": os.environ["LIGY_STORE_PASSWORD"],
    "keyPassword": os.environ["LIGY_KEY_PASSWORD_VALUE"],
}
path.write_text(json.dumps(payload, ensure_ascii=False) + "\n")
path.chmod(0o600)
PY
unset LIGY_KEY_PASSWORD_VALUE LIGY_KEY_ALIAS_VALUE

ensure_secrets_bucket
ossutil cp "$KEYSTORE_PATH" "oss://${SECRETS_BUCKET}/keystore.jks" \
  --acl private --force
ossutil cp "$WORK_DIR/signing.json" "oss://${SECRETS_BUCKET}/signing.json" \
  --acl private --content-type application/json --force
assert_private_object "keystore.jks"
assert_private_object "signing.json"

echo "Release kit: oss://${SECRETS_BUCKET}/keystore.jks"
echo "Signing:     oss://${SECRETS_BUCKET}/signing.json"
