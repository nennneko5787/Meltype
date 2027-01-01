// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import CMeltypeBridge
import Foundation
import MeltypeCoreKit
#if canImport(Darwin)
import Darwin
#endif

/// 端末内 Zenzai (zenz-v3.2-xsmall + llama.cpp) のサーバーを、キーボード拡張のプロセスの中で始める。
/// 別プロセスを起動できない iOS の Keyboard Extension で、Core の ZenzaiConverter が使う llama-server 互換の入口を用意する。
/// 設定が OFF・フルアクセスがない・モデルが無いときはサーバーを止め、環境変数 `MELTYPE_ZENZAI_ENDPOINT` も消して、
/// Core は辞書 (MeltCore) だけで変換する。
enum ZenzaiInProcess {
    private static let endpointVariable = "MELTYPE_ZENZAI_ENDPOINT"
    private static let modelResourcePath = "zenzai/model.gguf"
    // 起動と初回の変換で最大約 34 MB 増える (Linux での実測)。起動前に 64 MB の空きを求め、起動後に約 30 MB を残す。
    private static let minimumAvailableMemoryBytes: UInt = 64 * 1024 * 1024

    static func configure(
        enabled requested: Bool,
        hasFullAccess: Bool,
        dataDirectoryURL: URL,
        resourcesURL: URL?
    ) {
        if !requested {
            cmeltype_zenzai_server_stop()
            unsetenv(endpointVariable)
            writeStatus("OFF", dataDirectoryURL: dataDirectoryURL)
            return
        }
        guard hasFullAccess else {
            cmeltype_zenzai_server_stop()
            unsetenv(endpointVariable)
            writeStatus("オフ (キーボードのフルアクセスが必要です)", dataDirectoryURL: dataDirectoryURL)
            return
        }
        guard let resourcesURL else {
            cmeltype_zenzai_server_stop()
            unsetenv(endpointVariable)
            writeStatus("使えません (キーボードのリソースが見つかりません)", dataDirectoryURL: dataDirectoryURL)
            return
        }
        let modelURL = resourcesURL.appendingPathComponent(modelResourcePath)
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            cmeltype_zenzai_server_stop()
            unsetenv(endpointVariable)
            writeStatus("使えません (モデルが同梱されていません: \(modelResourcePath))", dataDirectoryURL: dataDirectoryURL)
            return
        }
        // 動作中の再呼び出しでは、空きメモリが減っていても動いているサーバーを止めない (止めると変換が使えなくなる)。
        let alreadyRunning = cmeltype_zenzai_server_running() != 0
        if !alreadyRunning, let available = availableMemoryBytes(), available < minimumAvailableMemoryBytes {
            unsetenv(endpointVariable)
            writeStatus("メモリ不足で起動しません (残り \(memoryText(available))、\(memoryText(minimumAvailableMemoryBytes)) 必要)", dataDirectoryURL: dataDirectoryURL)
            return
        }
        let port = modelURL.path.withCString { cmeltype_zenzai_server_start($0) }
        guard port > 0 else {
            unsetenv(endpointVariable)
            let error = cmeltype_zenzai_last_error().map { String(cString: $0) } ?? ""
            writeStatus("起動できません (\(error.isEmpty ? "原因不明" : error))", dataDirectoryURL: dataDirectoryURL)
            return
        }
        let endpoint = "http://127.0.0.1:\(port)/"
        setenv(endpointVariable, endpoint, 1)
        var status = "利用中 (port \(port))"
        if let memory = availableMemoryBytes() {
            status += " / 残りメモリ \(memoryText(memory))"
        }
        writeStatus(status, dataDirectoryURL: dataDirectoryURL)
    }

    private static func writeStatus(_ text: String, dataDirectoryURL: URL) {
        let url = dataDirectoryURL.appendingPathComponent(CoreConfig.zenzaiStatusFileName)
        try? FileManager.default.createDirectory(at: dataDirectoryURL, withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// キーボード拡張の残りメモリ (jetsam の上限まで)。iOS の `os_proc_available_memory` を呼ぶ。
    private static func availableMemoryBytes() -> UInt? {
#if os(iOS)
        guard let handle = dlopen(nil, RTLD_NOW) else { return nil }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, "os_proc_available_memory") else { return nil }
        typealias Function = @convention(c) () -> UInt
        let function = unsafeBitCast(symbol, to: Function.self)
        return function()
#else
        return nil
#endif
    }

    private static func memoryText(_ bytes: UInt) -> String {
        String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
    }
}
