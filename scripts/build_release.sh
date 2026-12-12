#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT_DIR/scripts/release_common.sh"

require_cmd flutter
require_cmd rsync
require_cmd python3
require_oss_auth
ensure_java

KIT_DIR="$(mktemp -d /tmp/ligy-tally-kit.XXXXXX)"
BUILD_DIR=""
SYMBOLS_DIR=""
SYMBOLS_UPLOADED=0

cleanup() {
  unset STORE_PASSWORD KEY_PASSWORD LIGY_STORE_PASSWORD LIGY_KEY_PASSWORD || true
  rm -rf -- "$KIT_DIR"
  if [[ -n "$BUILD_DIR" ]]; then
    rm -rf -- "$BUILD_DIR"
  fi
  if [[ "$SYMBOLS_UPLOADED" == 1 && -n "$SYMBOLS_DIR" ]]; then
    rm -rf -- "$SYMBOLS_DIR"
  fi
}
trap cleanup EXIT

fetch_signing_kit "$KIT_DIR"
STORE_PASSWORD="$(cat "$KIT_DIR/store-password")"
KEY_PASSWORD="$(cat "$KIT_DIR/key-password")"
KEY_ALIAS="$(cat "$KIT_DIR/alias")"
export LIGY_KEYSTORE_PATH="$KIT_DIR/keystore.jks"
export LIGY_STORE_PASSWORD="$STORE_PASSWORD"
export LIGY_KEY_PASSWORD="$KEY_PASSWORD"
export LIGY_KEY_ALIAS="$KEY_ALIAS"

cd "$ROOT_DIR"
unset PUB_HOSTED_URL FLUTTER_STORAGE_BASE_URL

VERSION="$(awk '/^version:/ {print $2}' pubspec.yaml)"
VERSION_NAME="${VERSION%%+*}"
[[ -n "$VERSION_NAME" && "$VERSION_NAME" != "$VERSION" ]] || release_die "pubspec.yaml 的 version 必须是 <name>+<code>"

flutter pub get
flutter analyze
flutter test --timeout 30s

BUILD_DIR="$(mktemp -d /tmp/ligy-tally-release.XXXXXX)"
SYMBOLS_DIR="$(mktemp -d /tmp/ligy-tally-symbols.XXXXXX)"

rsync -a \
  --exclude='.git/' \
  --exclude='.dart_tool/' \
  --exclude='.idea/' \
  --exclude='build/' \
  --exclude='dist/' \
  "$ROOT_DIR/" "$BUILD_DIR/"

cd "$BUILD_DIR"
export PUB_CACHE="$BUILD_DIR/.pub-cache"
flutter pub get
flutter build apk --release \
  --obfuscate \
  --split-debug-info="$SYMBOLS_DIR" \
  --target-platform android-arm64

DIST_DIR="$ROOT_DIR/dist"
APK_PATH="$DIST_DIR/LigyTally-$VERSION_NAME.apk"
SHA_PATH="$APK_PATH.sha256"
APKSIGNER="$(find_apksigner)"

mkdir -p "$DIST_DIR"
cp "$BUILD_DIR/build/app/outputs/flutter-apk/app-release.apk" "$APK_PATH"

verify_out="$("$APKSIGNER" verify --verbose --print-certs "$APK_PATH")"
printf '%s\n' "$verify_out"
case "$verify_out" in
  *Verifies*) ;;
  *) release_die "验签未通过" ;;
esac
assert_release_cert "$verify_out"
assert_apk_has_no_user_path "$APK_PATH"
write_sha256 "$APK_PATH" "$SHA_PATH"
sha_name="$(awk 'NR==1 {print $2}' "$SHA_PATH")"
[[ "$sha_name" == "$(basename "$APK_PATH")" ]] || release_die "校验文件里的文件名不对"

upload_symbols "$SYMBOLS_DIR" "$VERSION_NAME"
SYMBOLS_UPLOADED=1

echo "Release APK: $APK_PATH"
echo "SHA-256:    $SHA_PATH"
echo "Symbols:    oss://${SECRETS_BUCKET}/symbols/${VERSION_NAME}/"
