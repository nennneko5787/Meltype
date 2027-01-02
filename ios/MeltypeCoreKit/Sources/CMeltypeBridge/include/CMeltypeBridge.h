// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

#ifndef CMELTYPE_BRIDGE_H
#define CMELTYPE_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#include "CMeltypeZenzai.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*meltype_ready_callback_t)(void);

/// Meltype.Core の C API の関数を explicit_path から読み込む。NULL なら MELTYPE_NATIVE_LIB・
/// 埋め込んだ framework・RTLD_DEFAULT の順に探す。読み込めたら true (2 回目からは何もせず true)。
bool cmeltype_load(const char* explicit_path);

/// Meltype.Core の C API の関数を読み込めたか。
bool cmeltype_is_loaded(void);

/// 読み込めなかったときの dlopen・dlsym のエラー (最後のもの)。
const char* cmeltype_last_error(void);

/// meltype.dic を置いたフォルダーを渡して meltype_init を呼ぶ。変換エンジンを用意できたら 1。
int32_t cmeltype_init(const char* app_directory);
void cmeltype_set_conversion_ready(meltype_ready_callback_t notify);
/// 打鍵数を数え始める (meltype_start_key_count)。
void cmeltype_start_key_count(void);
void* cmeltype_ime_create(void);
uint8_t* cmeltype_ime_handle(void* handle, const uint8_t* json);
void cmeltype_ime_destroy(void* handle);
void cmeltype_free(void* ptr);
void cmeltype_shutdown(void);
uint8_t* cmeltype_data_directory(void);
uint8_t* cmeltype_version(void);
/// config.json の形式の版 (meltype_settings_version)。分からなければ 0。
int32_t cmeltype_settings_version(void);
void cmeltype_set_supplementary_lexicon(const uint8_t* json);
uint8_t* cmeltype_typed_reading(const uint8_t* data_directory, const uint8_t* input);
uint8_t* cmeltype_user_dictionary(const uint8_t* data_directory, const uint8_t* request);

#ifdef __cplusplus
}
#endif

#endif // CMELTYPE_BRIDGE_H
