// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

#ifndef CMELTYPE_ZENZAI_H
#define CMELTYPE_ZENZAI_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 端末内 Zenzai (zenz-v3.2-xsmall) の推論サーバーを、このプロセスの中で始める。
/// llama-server と同じ /completion の形 (SSE) で答えるので、Core の ZenzaiConverter がそのまま使える。
/// model_path のモデルを読み、127.0.0.1 の空きポートで待ち受ける。できたポートを返し、失敗したら 0 を返す。
/// すでに同じモデルで動いているときは、新しく作らずに同じポートを返す。
int32_t cmeltype_zenzai_server_start(const char* model_path);

/// 端末内 Zenzai のサーバーが、このプロセスで動いているか。動いていれば 1、止まっていれば 0。
int32_t cmeltype_zenzai_server_running(void);

/// 動いている端末内 Zenzai のサーバーを止め、モデルと計算のメモリを解放する。
void cmeltype_zenzai_server_stop(void);

/// 最後に起きたエラー (UTF-8)。無ければ空文字列。返すポインタは次にエラーが変わるまで有効。
const char* cmeltype_zenzai_last_error(void);

#ifdef __cplusplus
}
#endif

#endif
