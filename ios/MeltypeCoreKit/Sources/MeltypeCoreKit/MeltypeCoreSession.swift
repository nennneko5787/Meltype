// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import CMeltypeBridge
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Core の変換スレッドから呼ばれる通知をメインスレッドへ渡すための登録口。
private final class ConversionReadyHub: @unchecked Sendable {
    static let shared = ConversionReadyHub()
    private let lock = NSLock()
    private var handler: (@Sendable () -> Void)?

    func setHandler(_ next: (@Sendable () -> Void)?) {
        lock.lock()
        handler = next
        lock.unlock()
    }

    func notify() {
        lock.lock()
        let current = handler
        lock.unlock()
        current?()
    }
}

private let cConversionReadyCallback: meltype_ready_callback_t = {
    ConversionReadyHub.shared.notify()
}

/// NativeAOT の Core はプロセスの保存先 (MELTYPE_DATA_DIR) と変換エンジンを最初の初期化で固定する。
/// キーボード拡張とコンテナアプリは別プロセスなので、それぞれのプロセスで一度だけ初期化する。
private final class ProcessRuntimeState: @unchecked Sendable {
    private let lock = NSLock()
    private var libraryLoaded = false
    private var runtimeInitialized = false

    func loadLibraryIfNeeded(explicitLibraryPath: String?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return loadLibraryLocked(explicitLibraryPath: explicitLibraryPath)
    }

    /// Core の設定をライブラリより先に読むときに、NativeAOT が読み込む環境変数を先に用意する
    /// (ライブラリを読み込んでからでは GC の設定が効かない)。
    func prepareEnvironment(dataDirectoryURL: URL) {
        lock.lock()
        defer { lock.unlock() }
        Self.prepareEnvironmentLocked(dataDirectoryURL)
    }

    private static func prepareEnvironmentLocked(_ dataDirectoryURL: URL) {
        try? FileManager.default.createDirectory(at: dataDirectoryURL, withIntermediateDirectories: true)
        setenv("MELTYPE_DATA_DIR", dataDirectoryURL.path, 1)
        // Keyboard Extension のメモリ上限に収める。Workstation GC・省メモリ優先・ヒープ上限 40MB。
        setenv("DOTNET_GCServer", "0", 0)
        setenv("DOTNET_GCConserveMemory", "9", 0)
        setenv("DOTNET_GCHeapHardLimit", "0x2800000", 0)
    }

    func initializeIfNeeded(
        dataDirectoryURL: URL,
        dictionaryDirectoryURL: URL?,
        explicitLibraryPath: String?
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        if runtimeInitialized {
            return true
        }

        Self.prepareEnvironmentLocked(dataDirectoryURL)

        guard loadLibraryLocked(explicitLibraryPath: explicitLibraryPath) else {
            return false
        }

        guard let dictionaryDirectory = Self.resolveDictionaryDirectory(dictionaryDirectoryURL) else {
            return false
        }
        let initialized = dictionaryDirectory.path.withCString { cmeltype_init($0) }
        guard initialized != 0 else {
            return false
        }
        cmeltype_set_conversion_ready(cConversionReadyCallback)
        cmeltype_start_key_count()
        runtimeInitialized = true
        return true
    }

    private func loadLibraryLocked(explicitLibraryPath: String?) -> Bool {
        if libraryLoaded {
            return true
        }
        let resolvedPath = explicitLibraryPath ?? Self.resolveBundledFrameworkPath()
        let loaded: Bool
        if let resolvedPath {
            loaded = resolvedPath.withCString { cmeltype_load($0) }
        } else {
            loaded = cmeltype_load(nil)
        }
        libraryLoaded = loaded
        return loaded
    }

    /// LC_RPATH の有無に左右されないよう、コンテナアプリ / App Extension のバンドル構造から
    /// MeltypeNative.framework の実ファイルパスを直接解決する。
    private static func resolveBundledFrameworkPath() -> String? {
        var candidates: [URL] = []
        if let frameworksURL = Bundle.main.privateFrameworksURL {
            candidates.append(frameworksURL.appendingPathComponent("MeltypeNative.framework/MeltypeNative"))
        }
        // App Extension (MeltypeApp.app/PlugIns/MeltypeKeyboard.appex) から親アプリの Frameworks を辿る
        let hostAppURL = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        candidates.append(hostAppURL.appendingPathComponent("Frameworks/MeltypeNative.framework/MeltypeNative"))

        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            return url.path
        }
        return nil
    }

    /// 変換の辞書 (meltype.dic) を置いたフォルダー。MELTYPE_DIC が指定されているときはそのフォルダーを使う。
    private static func resolveDictionaryDirectory(_ explicit: URL?) -> URL? {
        if let explicit {
            return explicit
        }
        if let path = ProcessInfo.processInfo.environment["MELTYPE_DIC"], !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: url.path) {
                return url.deletingLastPathComponent()
            }
        }
        if let resourceURL = Bundle.main.resourceURL,
           FileManager.default.fileExists(atPath: resourceURL.appendingPathComponent("meltype.dic").path) {
            return resourceURL
        }
        return Bundle.main.resourceURL
    }
}

/// Meltype.Core (NativeAOT) のプロセス初期化と ImeHost セッションを管理する。
public final class MeltypeCoreSession {
    private static let processState = ProcessRuntimeState()

    private var handle: UnsafeMutableRawPointer?

    public var isAvailable: Bool { handle != nil }

    /// Core の関数 (変換の辞書を使わないユーザー辞書の画面など) だけを使うプロセスでライブラリを読み込む。
    @discardableResult
    public static func loadLibraryIfNeeded(explicitLibraryPath: String? = nil) -> Bool {
        processState.loadLibraryIfNeeded(explicitLibraryPath: explicitLibraryPath)
    }

    /// 設定を Core のライブラリより先に読むとき (CoreConfig) に、ライブラリが読む環境変数を先に用意する。
    public static func prepareEnvironment(dataDirectoryURL: URL) {
        processState.prepareEnvironment(dataDirectoryURL: dataDirectoryURL)
    }

    /// プロセス内で一度だけ MELTYPE_DATA_DIR・辞書・Core ランタイムを初期化する。
    public static func initializeProcessIfNeeded(
        dataDirectoryURL: URL,
        dictionaryDirectoryURL: URL? = nil,
        explicitLibraryPath: String? = nil
    ) -> Bool {
        processState.initializeIfNeeded(
            dataDirectoryURL: dataDirectoryURL,
            dictionaryDirectoryURL: dictionaryDirectoryURL,
            explicitLibraryPath: explicitLibraryPath
        )
    }

    public static func setConversionReadyHandler(_ handler: (@Sendable () -> Void)?) {
        ConversionReadyHub.shared.setHandler(handler)
    }

    public static var lastLoadError: String {
        guard let ptr = cmeltype_last_error() else { return "" }
        return String(cString: ptr)
    }

    public init() {
        handle = cmeltype_ime_create()
    }

    deinit {
        if let handle {
            cmeltype_ime_destroy(handle)
        }
    }

    public func handle(eventJSON: String) -> String? {
        guard let handle else { return nil }
        return eventJSON.withCString { cStr in
            let u8Ptr = UnsafeRawPointer(cStr).assumingMemoryBound(to: UInt8.self)
            guard let outPtr = cmeltype_ime_handle(handle, u8Ptr) else { return nil }
            defer { cmeltype_free(outPtr) }
            return String(cString: outPtr)
        }
    }
}
