#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OS_NAME="$(uname -s)"
KEYCHAIN_ACCOUNT="HxinY499"
KEYCHAIN_SERVICE="LigyTally Android Release Keystore"
KEYSTORE_PATH="${LIGY_KEYSTORE_PATH:-$HOME/.android/ligy-tally-release.jks}"
KEY_ALIAS="${LIGY_KEY_ALIAS:-ligy-tally}"

case "$OS_NAME" in
  Darwin)
    export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
    ;;
  Linux)
    if [[ -z "${JAVA_HOME:-}" && -x /opt/android-studio/jbr/bin/java ]]; then
      JAVA_HOME="/opt/android-studio/jbr"
    fi
    if [[ -z "${JAVA_HOME:-}" || ! -x "$JAVA_HOME/bin/java" ]]; then
      echo "Set JAVA_HOME to Android Studio's jbr, or install it at /opt/android-studio/jbr." >&2
      exit 1
    fi
    export JAVA_HOME
    ;;
  *)
    echo "Unsupported operating system: $OS_NAME" >&2
    exit 1
    ;;
esac
export PATH="$JAVA_HOME/bin:$PATH"

if [[ ! -f "$KEYSTORE_PATH" ]]; then
  echo "Release keystore not found: $KEYSTORE_PATH" >&2
  exit 1
fi

case "$OS_NAME" in
  Darwin)
    if ! STORE_PASSWORD="$(security find-generic-password \
      -a "$KEYCHAIN_ACCOUNT" \
      -s "$KEYCHAIN_SERVICE" \
      -w 2>/dev/null)"; then
      echo "Release password not found in macOS Keychain." >&2
      exit 1
    fi
    ;;
  Linux)
    PASSWORD_FILE="$HOME/.config/ligy-tally/release-password"
    if [[ ! -f "$PASSWORD_FILE" ]]; then
      echo "Release password file not found: $PASSWORD_FILE" >&2
      exit 1
    fi
    if [[ ! -r "$PASSWORD_FILE" ]]; then
      echo "Release password file is not readable: $PASSWORD_FILE" >&2
      exit 1
    fi
    PASSWORD_MODE="$(stat -c '%a' "$PASSWORD_FILE")"
    case "$PASSWORD_MODE" in
      600|400) ;;
      *)
        echo "Release password file must be mode 600 or 400: $PASSWORD_FILE" >&2
        exit 1
        ;;
    esac
    STORE_PASSWORD="$(cat "$PASSWORD_FILE")"
    if [[ -z "$STORE_PASSWORD" ]]; then
      echo "Release password file is empty: $PASSWORD_FILE" >&2
      exit 1
    fi
    if [[ "$STORE_PASSWORD" == *$'\n'* ]]; then
      echo "Release password file must contain a single line: $PASSWORD_FILE" >&2
      exit 1
    fi
    ;;
esac

export LIGY_KEYSTORE_PATH="$KEYSTORE_PATH"
export LIGY_STORE_PASSWORD="$STORE_PASSWORD"
export LIGY_KEY_PASSWORD="$STORE_PASSWORD"
export LIGY_KEY_ALIAS="$KEY_ALIAS"

cd "$ROOT_DIR"

VERSION="$(awk '/^version:/ {print $2}' pubspec.yaml)"
VERSION_NAME="${VERSION%%+*}"
SYMBOLS_DIR="${LIGY_SYMBOLS_DIR:-$HOME/Documents/LigyTally-release-symbols/$VERSION_NAME}"

flutter pub get
flutter analyze
flutter test --timeout 30s

if ! command -v rsync >/dev/null; then
  echo "rsync is required." >&2
  exit 1
fi

BUILD_DIR="$(mktemp -d /tmp/ligy-tally-release.XXXXXX)"
trap 'rm -rf -- "$BUILD_DIR"' EXIT

rsync -a \
  --exclude='.git/' \
  --exclude='.dart_tool/' \
  --exclude='.idea/' \
  --exclude='build/' \
  --exclude='dist/' \
  "$ROOT_DIR/" "$BUILD_DIR/"

mkdir -p "$SYMBOLS_DIR"
chmod 700 "$(dirname "$SYMBOLS_DIR")" "$SYMBOLS_DIR"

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

case "$OS_NAME" in
  Darwin)
    APKSIGNER="$HOME/Library/Android/sdk/build-tools/36.0.0/apksigner"
    ;;
  Linux)
    if [[ -n "${ANDROID_HOME:-}" ]]; then
      SDK_ROOT="$ANDROID_HOME"
    elif [[ -n "${ANDROID_SDK_ROOT:-}" ]]; then
      SDK_ROOT="$ANDROID_SDK_ROOT"
    else
      SDK_ROOT="$HOME/Android/Sdk"
    fi
    APKSIGNER="$SDK_ROOT/build-tools/36.0.0/apksigner"
    ;;
esac

if [[ ! -f "$APKSIGNER" ]]; then
  echo "apksigner not found: $APKSIGNER" >&2
  exit 1
fi

mkdir -p "$DIST_DIR"
cp "$BUILD_DIR/build/app/outputs/flutter-apk/app-release.apk" "$APK_PATH"

"$APKSIGNER" verify --verbose --print-certs "$APK_PATH"

if LC_ALL=C grep -a -q -E 'file:///Users/|/Users/|lotsohe' "$APK_PATH"; then
  echo "Release APK contains an absolute user path; refusing to publish." >&2
  exit 1
fi
if [[ "$OS_NAME" == "Linux" && -n "${HOME:-}" ]]; then
  if LC_ALL=C grep -a -q -F -- "$HOME" "$APK_PATH"; then
    echo "Release APK contains an absolute user path; refusing to publish." >&2
    exit 1
  fi
fi

(
  cd "$DIST_DIR"
  case "$OS_NAME" in
    Darwin)
      shasum -a 256 "$(basename "$APK_PATH")" > "$(basename "$SHA_PATH")"
      ;;
    Linux)
      if ! command -v sha256sum >/dev/null; then
        echo "sha256sum is required." >&2
        exit 1
      fi
      sha256sum "$(basename "$APK_PATH")" > "$(basename "$SHA_PATH")"
      ;;
  esac
)

unset STORE_PASSWORD LIGY_STORE_PASSWORD LIGY_KEY_PASSWORD

echo "Release APK: $APK_PATH"
echo "SHA-256:    $SHA_PATH"
echo "Symbols:    $SYMBOLS_DIR"
