#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Meltype Contributors
#
# iOS 版の端末内 Zenzai 用に、llama.cpp を CPU だけで動く静的ライブラリとして作り、
# ios/native/meltype_zenzai.cpp (プロセス内推論と /completion 互換の HTTP 入口) とまとめる。
#   ios/tools/build-llama-ios.sh
# できたものは ios/build/llama/iphoneos/libmeltype_zenzai.a と
# ios/build/llama/iphonesimulator/libmeltype_zenzai.a (arm64 + x86_64 のユニバーサル)。
# 必要なもの: macOS、Xcode (xcrun)、CMake、curl。版とソースのハッシュは native/zenzai/zenzai.env で固定する。
set -euo pipefail
IOS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$IOS_DIR/.." && pwd)"
# shellcheck source=../../native/zenzai/zenzai.env
source "$ROOT/native/zenzai/zenzai.env"

command -v cmake >/dev/null 2>&1 || { echo "cmake が必要です" >&2; exit 1; }
command -v xcrun >/dev/null 2>&1 || { echo "xcrun (Xcode) が必要です" >&2; exit 1; }

CACHE="$IOS_DIR/build/llama-cache"
SRC="$CACHE/llama.cpp-$LLAMA_BUILD"
BUILD_ROOT="$IOS_DIR/build/llama-build"
OUT_ROOT="$IOS_DIR/build/llama"
ARCHIVE="$CACHE/llama.cpp-$LLAMA_BUILD-src.tar.gz"
MIN_IOS=16.0

sha256_of() { shasum -a 256 "$1" | awk '{print $1}'; }

mkdir -p "$CACHE" "$BUILD_ROOT" "$OUT_ROOT"
if [[ ! -f "$ARCHIVE" || "$(sha256_of "$ARCHIVE")" != "$LLAMA_SOURCE_SHA256" ]]; then
  rm -f "$ARCHIVE"
  curl -fsSL --retry 3 --retry-delay 2 -o "$ARCHIVE" \
    "https://github.com/ggml-org/llama.cpp/archive/refs/tags/$LLAMA_BUILD.tar.gz"
fi
echo "$LLAMA_SOURCE_SHA256  $ARCHIVE" | shasum -a 256 -c -
if [[ ! -d "$SRC" ]]; then
  mkdir -p "$SRC"
  tar -xzf "$ARCHIVE" -C "$SRC" --strip-components 1
fi

build_llama() {
  local rid="$1" sdk="$2" arch="$3"
  local build="$BUILD_ROOT/$rid"
  local sdk_path
  sdk_path="$(xcrun --sdk "$sdk" --show-sdk-path)"
  echo "== llama.cpp をビルド ($rid: $sdk/$arch) =="
  cmake -S "$SRC" -B "$build" \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_SYSROOT="$sdk" \
    -DCMAKE_OSX_ARCHITECTURES="$arch" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_IOS" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="$(xcrun --sdk "$sdk" -f clang)" \
    -DCMAKE_CXX_COMPILER="$(xcrun --sdk "$sdk" -f clang++)" \
    -DCMAKE_C_FLAGS="-fapplication-extension" \
    -DCMAKE_CXX_FLAGS="-fapplication-extension" \
    -DBUILD_SHARED_LIBS=OFF \
    -DLLAMA_BUILD_COMMON=OFF \
    -DLLAMA_BUILD_TESTS=OFF \
    -DLLAMA_BUILD_TOOLS=OFF \
    -DLLAMA_BUILD_EXAMPLES=OFF \
    -DLLAMA_BUILD_SERVER=OFF \
    -DLLAMA_BUILD_APP=OFF \
    -DLLAMA_OPENSSL=OFF \
    -DLLAMA_BUILD_UI=OFF \
    -DLLAMA_USE_PREBUILT_UI=OFF \
    -DGGML_NATIVE=OFF \
    -DGGML_OPENMP=OFF \
    -DGGML_METAL=OFF \
    -DGGML_ACCELERATE=OFF \
    -DGGML_BLAS=OFF \
    -DGGML_BACKEND_DL=OFF \
    -DGGML_LLAMAFILE=OFF
  cmake --build "$build" --target llama --parallel "$(sysctl -n hw.logicalcpu)"

  local wrapper="$build/meltype_zenzai.o"
  local version_flag="-miphoneos-version-min=$MIN_IOS"
  if [[ "$sdk" == "iphonesimulator" ]]; then
    version_flag="-mios-simulator-version-min=$MIN_IOS"
  fi
  xcrun --sdk "$sdk" clang++ \
    -arch "$arch" -isysroot "$sdk_path" "$version_flag" \
    -std=c++17 -O2 -fapplication-extension \
    -I"$SRC/include" -I"$SRC/ggml/include" -I"$IOS_DIR/MeltypeCoreKit/Sources/CMeltypeBridge/include" \
    -c "$IOS_DIR/native/meltype_zenzai.cpp" -o "$wrapper"

  local libs=()
  while IFS= read -r lib; do libs+=("$lib"); done < <(find "$build/src" "$build/ggml" -type f -name 'lib*.a' ! -path '*/CMakeFiles/*' | sort)
  if [[ ${#libs[@]} -eq 0 ]]; then
    echo "llama.cpp の静的ライブラリが見つかりません ($build)" >&2
    exit 1
  fi
  local out="$build/libmeltype_zenzai.a"
  rm -f "$out"
  xcrun --sdk "$sdk" libtool -static -o "$out" "$wrapper" "${libs[@]}"
  echo "作りました: $out"
}

# 実機 (iPhoneOS arm64)
build_llama "ios-arm64" "iphoneos" "arm64"
IPHONE_OUT="$OUT_ROOT/iphoneos"
rm -rf "$IPHONE_OUT"
mkdir -p "$IPHONE_OUT"
cp "$BUILD_ROOT/ios-arm64/libmeltype_zenzai.a" "$IPHONE_OUT/libmeltype_zenzai.a"

# シミュレータ (iPhoneSimulator arm64 + x86_64 を 1 つの静的ライブラリにまとめる)
build_llama "iossimulator-arm64" "iphonesimulator" "arm64"
build_llama "iossimulator-x64" "iphonesimulator" "x86_64"
SIM_OUT="$OUT_ROOT/iphonesimulator"
rm -rf "$SIM_OUT"
mkdir -p "$SIM_OUT"
lipo -create \
  "$BUILD_ROOT/iossimulator-arm64/libmeltype_zenzai.a" \
  "$BUILD_ROOT/iossimulator-x64/libmeltype_zenzai.a" \
  -output "$SIM_OUT/libmeltype_zenzai.a"

echo "作りました: $IPHONE_OUT/libmeltype_zenzai.a"
echo "作りました: $SIM_OUT/libmeltype_zenzai.a"
