// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import CMeltypeBridge
import Foundation

private func appGroupContainerURL(_ identifier: String) -> URL? {
#if canImport(Darwin)
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
#else
    nil
#endif
}

/// Meltype.Core の config.json を安全に読み書きする (Android 版 CoreConfig と同じ設計)。
/// Core が知らないトップレベル項目を書くと config.json.broken に退避されて既定値へ戻るため、
/// Core が定義している項目 (LiveConversion / SpaceWidth) のみを書き換える。
public final class CoreConfig: @unchecked Sendable {
    /// App Group の ID。Xcode で署名したときは group.app.meltype.keyboard、
    /// xtool が無料の Apple ID 向けにバンドル ID へ XTL-<チームの UUID> を付けるときは、
    /// App Groups の ID にも同じ接頭辞が付く。実際にコンテナを取れるほうを選ぶ。
    public static let appGroupIdentifier: String = {
        let base = "group.app.meltype.keyboard"
        if appGroupContainerURL(base) != nil {
            return base
        }
        let prefixed: String? = if let bundleID = Bundle.main.bundleIdentifier,
           let first = bundleID.split(separator: ".").first,
           first.hasPrefix("XTL-") {
            "group.\(first).app.meltype.keyboard"
        } else {
            nil
        }
        if let prefixed,
           appGroupContainerURL(prefixed) != nil {
            return prefixed
        }
        return prefixed ?? base
    }()
    public static let schemaFileName = "config.schema.json"
    public static let themeDefaultsKey = "ios.keyboardTheme.v1"
    public static let savedThemesDefaultsKey = "ios.savedKeyboardThemes.v1"
    public static let activeSavedThemeDefaultsKey = "ios.activeSavedThemeID"
    public static let themeBackgroundImageFileName = "theme-background.img"

    public static let liveConversionKey = "LiveConversion"
    public static let spaceWidthKey = "SpaceWidth"
    public static let spaceWidthStandard = "Standard"
    public static let spaceWidthFull = "FullWidth"

    public static let hapticsDefaultsKey = "ios.hapticsEnabled"
    public static let spaceLongPressDefaultsKey = "ios.spaceLongPressMs"
    public static let spaceSlideSensitivityDefaultsKey = "ios.spaceSlideSensitivity"
    public static let minSpaceLongPressMs: Int64 = 150
    public static let maxSpaceLongPressMs: Int64 = 1000
    public static let defaultSpaceLongPressMs: Int64 = SpaceGestureTracker.longPressMs
    public static let minSpaceSlideSensitivity: Double = 0.5
    public static let maxSpaceSlideSensitivity: Double = 2.0
    public static let defaultSpaceSlideSensitivity: Double = 1.0
    /// キーボード拡張が書く、端末内 Zenzai サーバーの状態 (ポートや失敗の理由)。コンテナアプリの設定画面に出す。
    public static let zenzaiStatusFileName = "zenzai-status.txt"
    public static let keyboardHeightScaleDefaultsKey = "ios.keyboardHeightScale"
    public static let minKeyboardHeightScale: Double = 0.80
    public static let maxKeyboardHeightScale: Double = 1.35
    public static let defaultKeyboardHeightScale: Double = 1.0

    /// 毎打鍵で UserDefaults(suiteName:) を再生成しないよう共有インスタンスを保持する。
    /// UserDefaults は Apple 公式にスレッドセーフだが Swift 6 では非 Sendable 扱いのため nonisolated(unsafe) とする。
    private nonisolated(unsafe) static let sharedDefaults: UserDefaults = UserDefaults(suiteName: appGroupIdentifier) ?? .standard

    public let directoryURL: URL
    public var fileURL: URL { directoryURL.appendingPathComponent("config.json") }
    private let lock = NSLock()

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
        ensureSettingsVersionIfNeeded()
    }

    /// フルアクセス状態に応じて App Groups またはアプリの Application Support 内の Meltype データフォルダを返す。
    public static func resolveDataDirectory(hasFullAccess: Bool = true) -> URL {
        if hasFullAccess,
           let groupURL = appGroupContainerURL(appGroupIdentifier) {
            return groupURL.appendingPathComponent("Meltype", isDirectory: true)
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appendingPathComponent("Meltype", isDirectory: true)
    }

    public var liveConversion: Bool {
        get { boolean(forKey: Self.liveConversionKey) ?? true }
        set { _ = set(newValue, forKey: Self.liveConversionKey) }
    }

    public var fullWidthSpace: Bool {
        get { string(forKey: Self.spaceWidthKey) == Self.spaceWidthFull }
        set { _ = set(newValue ? Self.spaceWidthFull : Self.spaceWidthStandard, forKey: Self.spaceWidthKey) }
    }

    /// 端末内 Zenzai (zenz-v3.2-xsmall) を使うか。iPhone 版は実験的機能なので既定は OFF。
    /// Core の Settings.UseZenzai の既定は ON なので、値が無いときは false を書いてから読む。
    public var zenzaiEnabled: Bool {
        get {
            if let value = boolean(forKey: "UseZenzai") { return value }
            _ = set(false, forKey: "UseZenzai")
            return false
        }
        set { _ = set(newValue, forKey: "UseZenzai") }
    }

    public static var hapticsEnabled: Bool {
        get {
            if sharedDefaults.object(forKey: hapticsDefaultsKey) == nil { return true }
            return sharedDefaults.bool(forKey: hapticsDefaultsKey)
        }
        set {
            sharedDefaults.set(newValue, forKey: hapticsDefaultsKey)
        }
    }

    public static func clampSpaceLongPressMs(_ value: Int64) -> Int64 {
        min(maxSpaceLongPressMs, max(minSpaceLongPressMs, value))
    }

    public static func clampSpaceSlideSensitivity(_ value: Double) -> Double {
        guard value.isFinite else { return defaultSpaceSlideSensitivity }
        return min(maxSpaceSlideSensitivity, max(minSpaceSlideSensitivity, value))
    }

    /// 空白キーの長押し操作に入るまでの時間 (ミリ秒)。
    public static var spaceLongPressMs: Int64 {
        get {
            guard sharedDefaults.object(forKey: spaceLongPressDefaultsKey) != nil else { return defaultSpaceLongPressMs }
            return clampSpaceLongPressMs(Int64(sharedDefaults.integer(forKey: spaceLongPressDefaultsKey)))
        }
        set {
            sharedDefaults.set(Int(clampSpaceLongPressMs(newValue)), forKey: spaceLongPressDefaultsKey)
            _ = sharedDefaults.synchronize()
        }
    }

    /// 空白キーの左右ドラッグの感度 (100% = 1.0)。
    public static var spaceSlideSensitivity: Double {
        get {
            guard sharedDefaults.object(forKey: spaceSlideSensitivityDefaultsKey) != nil else { return defaultSpaceSlideSensitivity }
            return clampSpaceSlideSensitivity(sharedDefaults.double(forKey: spaceSlideSensitivityDefaultsKey))
        }
        set {
            sharedDefaults.set(clampSpaceSlideSensitivity(newValue), forKey: spaceSlideSensitivityDefaultsKey)
            _ = sharedDefaults.synchronize()
        }
    }

    public static func clampKeyboardHeightScale(_ scale: Double) -> Double {
        guard scale.isFinite else { return defaultKeyboardHeightScale }
        return min(maxKeyboardHeightScale, max(minKeyboardHeightScale, scale))
    }

    /// テーマ (背景・色・キーの配置・キーボードの高さ) を読む。
    /// 前の版の高さの設定だけがあるときは、その値をテーマの高さに引き継ぐ。
    public static func loadTheme() -> KeyboardTheme {
        _ = sharedDefaults.synchronize()
        if let data = sharedDefaults.data(forKey: themeDefaultsKey),
           let theme = try? JSONDecoder().decode(KeyboardTheme.self, from: data) {
            return theme
        }
        var theme = KeyboardTheme()
        if sharedDefaults.object(forKey: keyboardHeightScaleDefaultsKey) != nil {
            theme.keyboardHeightScale = clampKeyboardHeightScale(sharedDefaults.double(forKey: keyboardHeightScaleDefaultsKey))
        }
        return theme
    }

    public static func saveTheme(_ theme: KeyboardTheme) {
        var theme = theme
        theme.keyboardHeightScale = clampKeyboardHeightScale(theme.keyboardHeightScale)
        theme.backgroundBrightness = min(1, max(0, theme.backgroundBrightness))
        theme.backgroundImageCrop = theme.backgroundImageCrop.clamped()
        theme.popupSize = min(1.6, max(0.6, theme.popupSize))
        theme.gradientAngle = min(360, max(0, theme.gradientAngle))
        theme.keySpacingScale = min(2, max(0, theme.keySpacingScale))
        if let data = try? JSONEncoder().encode(theme) {
            sharedDefaults.set(data, forKey: themeDefaultsKey)
        }
        sharedDefaults.set(theme.keyboardHeightScale, forKey: keyboardHeightScaleDefaultsKey)
        _ = sharedDefaults.synchronize()
    }

    /// 保存したテーマの一覧 (名前つき)。
    public static func loadSavedThemes() -> [SavedKeyboardTheme] {
        _ = sharedDefaults.synchronize()
        guard let data = sharedDefaults.data(forKey: savedThemesDefaultsKey),
              let themes = try? JSONDecoder().decode([SavedKeyboardTheme].self, from: data) else {
            return []
        }
        return themes
    }

    public static func saveSavedThemes(_ themes: [SavedKeyboardTheme]) {
        if let data = try? JSONEncoder().encode(themes) {
            sharedDefaults.set(data, forKey: savedThemesDefaultsKey)
        }
        _ = sharedDefaults.synchronize()
    }

    /// 適用中の保存済みテーマの ID。
    public static func loadActiveSavedThemeID() -> String? {
        _ = sharedDefaults.synchronize()
        return sharedDefaults.string(forKey: activeSavedThemeDefaultsKey)
    }

    public static func saveActiveSavedThemeID(_ id: String?) {
        if let id {
            sharedDefaults.set(id, forKey: activeSavedThemeDefaultsKey)
        } else {
            sharedDefaults.removeObject(forKey: activeSavedThemeDefaultsKey)
        }
        _ = sharedDefaults.synchronize()
    }

    /// 保存したテーマの背景画像のファイル名。
    public static func savedThemeBackgroundImageFileName(id: String) -> String {
        "saved-theme-\(id).img"
    }

    /// キーボードの背景の縦横比 (幅 / 高さ)。プレビューとトリムの表示領域を実際のキーボードに合わせるのに使う。
    public static func keyboardBackgroundAspectRatio(width: Double, isPadFullWidth: Bool, scale: Double) -> Double {
        let height = preferredKeyboardHeight(width: width, isPadFullWidth: isPadFullWidth, scale: scale)
        return width / max(1, height)
    }

    public static var keyboardHeightScale: Double {
        get { clampKeyboardHeightScale(loadTheme().keyboardHeightScale) }
        set {
            var theme = loadTheme()
            theme.keyboardHeightScale = clampKeyboardHeightScale(newValue)
            saveTheme(theme)
        }
    }

    /// 背景画像の保存先。fileName は theme.backgroundImageFileName。
    public static func themeBackgroundImageURL(fileName: String, hasFullAccess: Bool) -> URL {
        resolveDataDirectory(hasFullAccess: hasFullAccess).appendingPathComponent(fileName)
    }

    /// 背景画像をデータフォルダーに保存する。保存したファイル名を返す (失敗なら nil)。
    @discardableResult
    public static func writeThemeBackgroundImage(_ data: Data, hasFullAccess: Bool = true) -> String? {
        let directory = resolveDataDirectory(hasFullAccess: hasFullAccess)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(themeBackgroundImageFileName)
            try data.write(to: url, options: .atomic)
            return themeBackgroundImageFileName
        } catch {
            return nil
        }
    }

    /// 画面幅・端末種別とユーザー設定の倍率から、キーボード全体の推奨高さ (pt、整数丸め) を計算する。
    public static func preferredKeyboardHeight(
        width: Double,
        isPadFullWidth: Bool,
        scale: Double = keyboardHeightScale
    ) -> Double {
        let base: Double
        if isPadFullWidth {
            // iPad 純正キーボード準拠: 横向き (>= 900pt) 420pt / 縦向き 368pt
            base = width >= 900 ? 420 : 368
        } else if width >= 500 {
            // iPhone 横向き・ワイド表示 (>= 500pt)
            base = 216
        } else {
            // iPhone 縦向き・iPad フローティング (< 500pt)
            base = 278
        }
        return (base * clampKeyboardHeightScale(scale)).rounded()
    }

    public func boolean(forKey key: String) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return readDictionary()?[key] as? Bool
    }

    public func string(forKey key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return readDictionary()?[key] as? String
    }

    public func dictionary(forKey key: String) -> [String: String]? {
        lock.lock()
        defer { lock.unlock() }
        guard let raw = readDictionary()?[key] as? [String: Any] else { return nil }
        return raw.reduce(into: [String: String]()) { result, pair in
            if let value = pair.value as? String { result[pair.key] = value }
        }
    }

    @discardableResult
    public func set(_ value: Any, forKey key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        var dict: [String: Any]
        if FileManager.default.fileExists(atPath: fileURL.path) {
            guard let existing = readDictionary() else { return false }
            dict = existing
        } else {
            dict = makeInitialConfig()
        }
        if dict["SettingsVersion"] == nil, let version = coreSettingsVersion() ?? readSchemaDefaultVersion() {
            dict["SettingsVersion"] = version
        }
        dict[key] = value
        return writeDictionaryLocked(dict)
    }

    /// config.json に SettingsVersion が無い旧い設定へ、今の版を書いておく。
    /// 版が無いと Core が v1 の設定として移行し、iOS が書いた既定値 (Zenzai を OFF) を前の既定値へ変えてしまう。
    private func ensureSettingsVersionIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: fileURL.path),
              var dict = readDictionary(),
              dict["SettingsVersion"] == nil,
              let version = coreSettingsVersion() ?? readSchemaDefaultVersion() else { return }
        dict["SettingsVersion"] = version
        _ = writeDictionaryLocked(dict)
    }

    private func writeDictionaryLocked(_ dict: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(
            withJSONObject: dict,
            options: [.prettyPrinted, .sortedKeys]
        ), var text = String(data: data, encoding: .utf8) else {
            return false
        }
        text.append("\n")
        return writeAtomically(text)
    }

    private func readDictionary() -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    /// Core の SettingsVersion (config.json の形式の版)。Core を読み込めない (単体テストなど) ときは null。
    private func coreSettingsVersion() -> Int? {
        MeltypeCoreSession.prepareEnvironment(dataDirectoryURL: directoryURL)
        guard MeltypeCoreSession.loadLibraryIfNeeded() else { return nil }
        let version = cmeltype_settings_version()
        return version > 0 ? Int(version) : nil
    }

    private func makeInitialConfig() -> [String: Any] {
        var dict: [String: Any] = ["$schema": "./\(Self.schemaFileName)"]
        if let version = coreSettingsVersion() ?? readSchemaDefaultVersion() {
            dict["SettingsVersion"] = version
        }
        return dict
    }

    private func readSchemaDefaultVersion() -> Int? {
        let schemaURL = directoryURL.appendingPathComponent(Self.schemaFileName)
        guard let data = try? Data(contentsOf: schemaURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let props = root["properties"] as? [String: Any],
              let ver = props["SettingsVersion"] as? [String: Any],
              let def = ver["default"] as? Int else {
            return nil
        }
        return def
    }

    private func writeAtomically(_ text: String) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let tempURL = directoryURL.appendingPathComponent("config.json.\(UUID().uuidString).tmp")
            try text.write(to: tempURL, atomically: false, encoding: .utf8)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: fileURL)
            }
            return true
        } catch {
            return false
        }
    }
}
