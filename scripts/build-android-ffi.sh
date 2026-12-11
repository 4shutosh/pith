#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

export PATH="$HOME/.cargo/bin:$PATH"

SDK_DIR="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
NDK_DIR="${ANDROID_NDK_HOME:-}"
if [ -z "$NDK_DIR" ]; then
  NDK_DIR="$(ls -d "$SDK_DIR"/ndk/* 2>/dev/null | sort -V | tail -n 1)"
fi

if [ -z "$NDK_DIR" ] || [ ! -d "$NDK_DIR" ]; then
  echo "Android NDK not found under $SDK_DIR/ndk" >&2
  exit 1
fi

HOST_OS="$(uname -s | tr '[:upper:]' '[:lower:]')"
TOOLCHAIN="$NDK_DIR/toolchains/llvm/prebuilt/${HOST_OS}-x86_64/bin"
API_LEVEL="${ANDROID_API_LEVEL:-26}"

APP_DIR="$ROOT_DIR/apps/android/app/src/main"
JNI_DIR="$APP_DIR/jniLibs"
KT_OUT="$APP_DIR/java"

mkdir -p "$JNI_DIR/arm64-v8a" "$JNI_DIR/x86_64" "$KT_OUT"

build_target() {
  local rust_target="$1"
  local abi_dir="$2"
  local clang_prefix="$3"
  local env_target
  env_target="$(echo "$rust_target" | tr '[:lower:]-' '[:upper:]_')"
  local cc_target
  cc_target="$(echo "$rust_target" | tr '-' '_')"

  local cc="$TOOLCHAIN/${clang_prefix}${API_LEVEL}-clang"
  local ar="$TOOLCHAIN/llvm-ar"

  env \
    "CC_${cc_target}=$cc" \
    "AR_${cc_target}=$ar" \
    "CARGO_TARGET_${env_target}_LINKER=$cc" \
    "CARGO_TARGET_${env_target}_AR=$ar" \
    cargo build --release -p pith-ffi --target "$rust_target"

  cp "$ROOT_DIR/target/$rust_target/release/libpith_ffi.so" "$JNI_DIR/$abi_dir/libpith_ffi.so"
}

build_target "aarch64-linux-android" "arm64-v8a" "aarch64-linux-android"
build_target "x86_64-linux-android" "x86_64" "x86_64-linux-android"

cargo run --release -p pith-ffi --bin uniffi-bindgen -- generate \
  --library "$JNI_DIR/arm64-v8a/libpith_ffi.so" \
  --language kotlin \
  --out-dir "$KT_OUT"

python3 - "$KT_OUT/uniffi/pith_ffi/pith_ffi.kt" <<'PY'
import sys
path = sys.argv[1]
src = open(path, "r", encoding="utf-8").read()
src = src.replace(
    'val `message`: kotlin.String\n        ) : FfiException() {\n        override val message\n            get() = "code=${ `code` }, message=${ `message` }"',
    'val `detail`: kotlin.String\n        ) : FfiException() {\n        override val message\n            get() = "code=${ `code` }, message=${ `detail` }"'
)
src = src.replace(
    'FfiConverterString.allocationSize(value.`code`)\n                + FfiConverterString.allocationSize(value.`message`)',
    'FfiConverterString.allocationSize(value.`code`)\n                + FfiConverterString.allocationSize(value.`detail`)'
)
src = src.replace(
    'FfiConverterString.write(value.`code`, buf)\n                FfiConverterString.write(value.`message`, buf)',
    'FfiConverterString.write(value.`code`, buf)\n                FfiConverterString.write(value.`detail`, buf)'
)
open(path, "w", encoding="utf-8").write(src)
PY

echo "Built Android libpith_ffi.so (arm64-v8a, x86_64) and Kotlin bindings in $KT_OUT"
