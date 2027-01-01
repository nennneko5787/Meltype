#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Meltype Contributors
#
# iOS 版に同梱する端末内 Zenzai のモデル (zenz-v3.2-xsmall) とライセンス表記を ios/build/cache に置く。
#   ios/tools/fetch-zenz-xsmall.sh [出力先]
# 版とハッシュは ios/zenzai.env で固定し、ハッシュが合わなければ止める。
# モデルは ios/project.yml のビルド後スクリプトがキーボード拡張の Resources/zenzai/ に写す。
set -euo pipefail
IOS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$IOS_DIR/.." && pwd)"
# shellcheck source=../zenzai.env
source "$IOS_DIR/zenzai.env"
# shellcheck source=../../native/zenzai/zenzai.env
source "$ROOT/native/zenzai/zenzai.env"
OUT="${1:-$IOS_DIR/build/cache}"
mkdir -p "$OUT"

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  else shasum -a 256 "$1" | awk '{print $1}'; fi
}

download_verified() {
  local url="$1" path="$2" sha="$3"
  if [[ -f "$path" && "$(sha256_of "$path")" == "$sha" ]]; then
    return 0
  fi
  rm -f "$path"
  curl -fsSL --retry 3 --retry-delay 2 -o "$path" "$url"
  local actual
  actual="$(sha256_of "$path")"
  if [[ "$actual" != "$sha" ]]; then
    rm -f "$path"
    echo "ハッシュが合いません: $url (期待 $sha、実際 $actual)" >&2
    exit 1
  fi
}

MODEL="$OUT/$ZENZ_XSMALL_NAME"
download_verified "https://huggingface.co/$ZENZ_XSMALL_REPO/resolve/$ZENZ_XSMALL_COMMIT/$ZENZ_XSMALL_FILE" "$MODEL" "$ZENZ_XSMALL_SHA256"

# ライセンスの全文 (同梱するモデルと llama.cpp のもの)。取得できなければ止める。
if [[ ! -s "$OUT/LICENSE-zenz.txt" ]]; then
  curl -fsSL --retry 3 -o "$OUT/LICENSE-zenz.txt" 'https://creativecommons.org/licenses/by-sa/4.0/legalcode.txt'
fi
if [[ ! -s "$OUT/LICENSE-llama.cpp.txt" ]]; then
  curl -fsSL --retry 3 -o "$OUT/LICENSE-llama.cpp.txt" "https://raw.githubusercontent.com/ggml-org/llama.cpp/$LLAMA_BUILD/LICENSE"
fi
cat > "$OUT/ZENZAI-NOTICE.txt" <<EOF
llama.cpp $LLAMA_BUILD (MIT License, Copyright (c) 2023-2026 The ggml authors): https://github.com/ggml-org/llama.cpp
zenz-v3.2-xsmall $ZENZ_XSMALL_COMMIT (CC BY-SA 4.0, Miwa-Keita): https://huggingface.co/$ZENZ_XSMALL_REPO
EOF
echo "端末内 Zenzai のモデルを用意しました: $MODEL"
