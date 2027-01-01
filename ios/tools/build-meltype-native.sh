#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Meltype Contributors
#
# iOS 版の Meltype.Core.CApi を .NET NativeAOT でビルドする。
#   --host : macOS 向けの dylib (`swift test` で使う)
#   --ios  : ios-arm64 とユニバーサル (arm64 + x86_64) の iossimulator を Frameworks/MeltypeNative.xcframework にする
set -euo pipefail

MODE="${1:---ios}"
IOS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$IOS_DIR/.." && pwd)"
CSPROJ="$ROOT/src/Meltype.Core.CApi/Meltype.Core.CApi.csproj"
if [[ ! -f "$CSPROJ" ]]; then
  echo "Meltype.Core.CApi が見つかりません: $CSPROJ" >&2
  exit 1
fi
VERSION="${MELTYPE_VERSION:-$(dotnet msbuild "$ROOT/src/Meltype.Core/Meltype.Core.csproj" -nologo -getProperty:Version)}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.-]+)?$ ]] || { echo "版番号が不正です: $VERSION" >&2; exit 1; }

make_framework() {
  local dylib_path="$1"
  local fw_dir="$2"
  local platform_plist="$3"

  rm -rf "$fw_dir"
  mkdir -p "$fw_dir"
  cp "$dylib_path" "$fw_dir/MeltypeNative"
  chmod 755 "$fw_dir/MeltypeNative"
  install_name_tool -id "@rpath/MeltypeNative.framework/MeltypeNative" "$fw_dir/MeltypeNative"

  cat > "$fw_dir/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>MeltypeNative</string>
  <key>CFBundleIdentifier</key>
  <string>app.meltype.ios.native</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>MeltypeNative</string>
  <key>CFBundlePackageType</key>
  <string>FMWK</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>MinimumOSVersion</key>
  <string>16.0</string>
  <key>CFBundleSupportedPlatforms</key>
  <array>
    <string>${platform_plist}</string>
  </array>
</dict>
</plist>
EOF
  codesign --force --sign - "$fw_dir"
}

if [[ "$MODE" == "--host" ]]; then
  case "$(uname -m)" in
    arm64) HOST_RID="osx-arm64" ;;
    x86_64) HOST_RID="osx-x64" ;;
    *) echo "対応していない macOS の CPU です: $(uname -m)" >&2; exit 1 ;;
  esac
  OUT_HOST="$IOS_DIR/build/host-$HOST_RID"
  rm -rf "$OUT_HOST"
  echo "== NativeAOT で MeltypeNative ($HOST_RID) をビルド (Swift のテスト用) =="
  dotnet publish "$CSPROJ" -c Release -r "$HOST_RID" \
    -p:PublishAot=true -p:NativeLib=Shared -p:StripSymbols=true \
    -p:Version="$VERSION" -o "$OUT_HOST"
  HOST_DYLIB="$(find "$OUT_HOST" -maxdepth 1 -type f \( -name "MeltypeNative.dylib" -o -name "libMeltypeNative.dylib" \) -print -quit)"
  if [[ -z "$HOST_DYLIB" || ! -f "$HOST_DYLIB" ]]; then
    echo "NativeAOT の dylib が見つかりません ($OUT_HOST):" >&2
    ls -la "$OUT_HOST" >&2
    exit 1
  fi
  if [[ "$(basename "$HOST_DYLIB")" != "MeltypeNative.dylib" ]]; then
    cp -f "$HOST_DYLIB" "$OUT_HOST/MeltypeNative.dylib"
  fi
  codesign --force --sign - "$OUT_HOST/MeltypeNative.dylib"
  echo "作りました: $OUT_HOST/MeltypeNative.dylib"
  exit 0
fi

if [[ "$MODE" != "--ios" ]]; then
  echo "使い方: $0 [--ios | --host]" >&2
  exit 1
fi

STAGE="$IOS_DIR/build/native-ios"
rm -rf "$STAGE" "$IOS_DIR/Frameworks/MeltypeNative.xcframework"
mkdir -p "$STAGE" "$IOS_DIR/Frameworks"

SIM_ARM64_FRAMEWORK="$STAGE/iossimulator-arm64/MeltypeNative.framework"
SIM_X64_FRAMEWORK="$STAGE/iossimulator-x64/MeltypeNative.framework"

for spec in "ios-arm64:iPhoneOS" "iossimulator-arm64:iPhoneSimulator" "iossimulator-x64:iPhoneSimulator"; do
  IFS=: read -r RID PLATFORM <<< "$spec"
  PUB="$STAGE/publish-$RID"
  echo "== NativeAOT で MeltypeNative ($RID) をビルド =="
  # Keyboard Extension のメモリ上限に収めるため、サイズ優先と省メモリ設定でビルドする。
  # InvariantGlobalization は iOS の ICU を読み込まないようにする (-p:InvariantGlobalization=true)。
  dotnet publish "$CSPROJ" -c Release -r "$RID" \
    -p:PublishAot=true -p:NativeLib=Shared -p:StripSymbols=true \
    -p:DisableUnsupportedError=true -p:PublishAotUsingRuntimePack=true \
    -p:InvariantGlobalization=true \
    -p:OptimizationPreference=Size \
    -p:StackTraceSupport=false -p:IlcGenerateStackTraceData=false \
    -p:EventSourceSupport=false -p:DebuggerSupport=false \
    -p:Version="$VERSION" -o "$PUB"

  DYLIB="$(find "$PUB" -maxdepth 1 -type f \( -name "MeltypeNative.dylib" -o -name "libMeltypeNative.dylib" \) -print -quit)"
  if [[ -z "$DYLIB" || ! -f "$DYLIB" ]]; then
    echo "NativeAOT の dylib が見つかりません ($PUB):" >&2
    ls -la "$PUB" >&2
    exit 1
  fi
  make_framework "$DYLIB" "$STAGE/$RID/MeltypeNative.framework" "$PLATFORM"
done

# xcodebuild -create-xcframework は同じプラットフォームの framework を 2 つ受け付けないので、
# シミュレータの arm64 と x86_64 は 1 つの framework (ユニバーサル) にまとめる。
echo "== シミュレータの arm64 と x86_64 をまとめる =="
SIMULATOR_FRAMEWORK="$STAGE/iossimulator/MeltypeNative.framework"
rm -rf "$SIMULATOR_FRAMEWORK"
mkdir -p "$SIMULATOR_FRAMEWORK"
lipo -create \
  "$SIM_ARM64_FRAMEWORK/MeltypeNative" \
  "$SIM_X64_FRAMEWORK/MeltypeNative" \
  -output "$SIMULATOR_FRAMEWORK/MeltypeNative"
cp "$SIM_ARM64_FRAMEWORK/Info.plist" "$SIMULATOR_FRAMEWORK/Info.plist"
install_name_tool -id "@rpath/MeltypeNative.framework/MeltypeNative" "$SIMULATOR_FRAMEWORK/MeltypeNative"
codesign --force --sign - "$SIMULATOR_FRAMEWORK"

echo "== MeltypeNative.xcframework を作る =="
xcodebuild -create-xcframework \
  -framework "$STAGE/ios-arm64/MeltypeNative.framework" \
  -framework "$SIMULATOR_FRAMEWORK" \
  -output "$IOS_DIR/Frameworks/MeltypeNative.xcframework"

echo "作りました: $IOS_DIR/Frameworks/MeltypeNative.xcframework"
