// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import MeltypeCoreKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
struct MeltypeAppMain: App {
    var body: some Scene {
        WindowGroup {
            MainSettingsView()
        }
    }
}

struct UserDictDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String

    init(text: String = "") {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let content = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.text = content
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var theme = KeyboardTheme()
    @Published var themeBackgroundImage: UIImage?
    @Published var themeBackgroundCroppedImage: UIImage?
    @Published var savedThemes: [SavedKeyboardTheme] = []

    @Published var liveConversion: Bool
    @Published var hapticsEnabled: Bool
    @Published var autoDetection: Bool
    @Published var predictiveCandidates: Bool
    @Published var englishNamePredictions: Bool
    @Published var keigoMode: Bool
    @Published var expandEnglishAbbreviations: Bool
    @Published var calculatorCandidates: Bool
    @Published var punctuation: String
    @Published var spaceWidth: String
    @Published var spaceAroundEnglish: Bool
    @Published var spaceAroundNumbers: Bool
    @Published var cursorIntoBrackets: Bool
    @Published var zSymbols: Bool
    @Published var fullWidthParentheses: Bool
    @Published var squareBrackets: String
    @Published var slashStyle: String
    @Published var doubleQuoteStyle: String
    @Published var singleQuoteStyle: String
    @Published var keyCountMode: String
    @Published var fileLog: Bool
    @Published var logTypedText: Bool
    @Published var keyCountTotal: Int64?

    @Published var sampleText: String = ""
    @Published var words: [UserWordEntry] = []
    @Published var errorMessage: String?
    @Published var statusMessage: String?

    private let dataDir: URL
    private let config: CoreConfig
    private let dictionaryClient: UserDictionaryClient

    init() {
        let dir = CoreConfig.resolveDataDirectory(hasFullAccess: true)
        self.dataDir = dir
        self.config = CoreConfig(directoryURL: dir)
        self.dictionaryClient = UserDictionaryClient(dataDirectoryURL: dir)

        var loadedTheme = CoreConfig.loadTheme()
        if let fileName = loadedTheme.backgroundImageFileName, !fileName.isEmpty {
            let url = CoreConfig.themeBackgroundImageURL(fileName: fileName, hasFullAccess: true)
            let original = UIImage(contentsOfFile: url.path)
            if let original {
                let aspect = Self.keyboardAspectRatio(scale: loadedTheme.keyboardHeightScale)
                let conformed = loadedTheme.backgroundImageCrop.conformed(
                    to: aspect,
                    imageWidth: Double(original.size.width),
                    imageHeight: Double(original.size.height)
                )
                if conformed != loadedTheme.backgroundImageCrop {
                    loadedTheme.backgroundImageCrop = conformed
                    CoreConfig.saveTheme(loadedTheme)
                }
            }
            self.theme = loadedTheme
            self.themeBackgroundImage = original
            self.themeBackgroundCroppedImage = original.flatMap { loadedTheme.backgroundImageCrop.croppedImage(from: $0) }
        } else {
            self.theme = loadedTheme
            self.themeBackgroundImage = nil
            self.themeBackgroundCroppedImage = nil
        }
        self.savedThemes = CoreConfig.loadSavedThemes()

        self.liveConversion = config.boolean(forKey: "LiveConversion") ?? true
        self.hapticsEnabled = CoreConfig.hapticsEnabled
        self.autoDetection = config.boolean(forKey: "AutoDetection") ?? true
        self.predictiveCandidates = config.boolean(forKey: "PredictiveCandidates") ?? true
        self.englishNamePredictions = config.boolean(forKey: "EnglishNamePredictions") ?? false
        self.keigoMode = config.boolean(forKey: "KeigoMode") ?? false
        self.expandEnglishAbbreviations = config.boolean(forKey: "ExpandEnglishAbbreviations") ?? false
        self.calculatorCandidates = config.boolean(forKey: "CalculatorCandidates") ?? false
        self.punctuation = config.string(forKey: "Punctuation") ?? "Japanese"
        self.spaceWidth = config.string(forKey: "SpaceWidth") ?? "Standard"
        self.spaceAroundEnglish = config.boolean(forKey: "SpaceAroundEnglish") ?? false
        self.spaceAroundNumbers = config.boolean(forKey: "SpaceAroundNumbers") ?? false
        self.cursorIntoBrackets = config.boolean(forKey: "CursorIntoBrackets") ?? false
        self.zSymbols = config.boolean(forKey: "ZSymbols") ?? true
        let symbols = config.dictionary(forKey: "Symbols") ?? [:]
        self.fullWidthParentheses = symbols["()"] == "（）"
        self.squareBrackets = symbols["[]"] ?? "[]"
        self.slashStyle = symbols["/"] ?? "/"
        self.doubleQuoteStyle = symbols["\"\""] ?? "\"\""
        self.singleQuoteStyle = symbols["''"] ?? "''"
        let storedKeyCount = config.string(forKey: "KeyCount") ?? "Off"
        self.keyCountMode = storedKeyCount == "Off" ? "Off" : "Count"
        self.fileLog = config.boolean(forKey: "FileLog") ?? false
        self.logTypedText = config.boolean(forKey: "LogTypedText") ?? false
        self.keyCountTotal = Self.readKeyCountTotal(directory: dir)

        reloadDictionary()
    }

    func setConfig(_ value: Any, key: String) {
        _ = config.set(value, forKey: key)
    }

    func updateLiveConversion(_ enabled: Bool) {
        liveConversion = enabled
        setConfig(enabled, key: "LiveConversion")
    }

    func updateHaptics(_ enabled: Bool) {
        hapticsEnabled = enabled
        CoreConfig.hapticsEnabled = enabled
    }

    func setSymbol(_ typed: String, form: String?) {
        var symbols = config.dictionary(forKey: "Symbols") ?? [:]
        if let form {
            symbols[typed] = form
        } else {
            symbols.removeValue(forKey: typed)
        }
        setConfig(symbols, key: "Symbols")
    }

    /// 指定した配列のキーを、その配列の指定した行・寄せの位置へ動かす (ドラッグアンドドロップ)。before があればそのキーの前へ。
    func moveLayoutKey(
        _ key: ThemeConfigurableKey,
        layout layoutId: LayoutId,
        toRow row: Int,
        align: ThemeKeyAlign,
        before target: ThemeConfigurableKey?
    ) {
        guard key.isAvailable(in: layoutId) else { return }
        var layouts = theme.keyboardLayouts
        var layout = layouts[layoutId]
        let clampedRow = min(3, max(0, row))
        var sideKeys = ThemeConfigurableKey.allCases.filter { candidate in
            candidate.isAvailable(in: layoutId)
                && candidate != key
                && layout[candidate].isEnabled
                && layout[candidate].clampedRow == clampedRow
                && layout[candidate].align == align
        }.sorted { lhs, rhs in
            let l = layout[lhs], r = layout[rhs]
            return l.order != r.order ? l.order < r.order : (ThemeConfigurableKey.allCases.firstIndex(of: lhs) ?? 0) < (ThemeConfigurableKey.allCases.firstIndex(of: rhs) ?? 0)
        }
        if let target, let index = sideKeys.firstIndex(of: target) {
            sideKeys.insert(key, at: index)
        } else {
            sideKeys.append(key)
        }
        for (index, candidate) in sideKeys.enumerated() {
            layout[candidate].isEnabled = true
            layout[candidate].row = clampedRow
            layout[candidate].align = align
            layout[candidate].order = index
        }
        layouts[layoutId] = layout
        var next = theme
        next.keyboardLayouts = layouts
        updateTheme(next)
    }

    func hideLayoutKey(_ key: ThemeConfigurableKey, layout layoutId: LayoutId) {
        guard key.isAvailable(in: layoutId) else { return }
        var layouts = theme.keyboardLayouts
        var layout = layouts[layoutId]
        layout[key].isEnabled = false
        layouts[layoutId] = layout
        var next = theme
        next.keyboardLayouts = layouts
        updateTheme(next)
    }

    func showLayoutKey(_ key: ThemeConfigurableKey, layout layoutId: LayoutId) {
        moveLayoutKey(key, layout: layoutId, toRow: 3, align: .leading, before: nil)
    }

    /// 今の端末のキーボードの背景の縦横比。プレビュー・トリム・実際のキーボードをそろえる。
    static func keyboardAspectRatio(scale: Double) -> Double {
        let width = Double(UIScreen.main.bounds.width)
        let isPadFull = UIDevice.current.userInterfaceIdiom == .pad && width >= 500
        return CoreConfig.keyboardBackgroundAspectRatio(width: width, isPadFullWidth: isPadFull, scale: scale)
    }

    func updateTheme(_ nextTheme: KeyboardTheme) {
        let previous = theme
        var next = nextTheme
        if next.keyboardHeightScale != previous.keyboardHeightScale,
           let original = themeBackgroundImage,
           next.backgroundImageFileName != nil {
            let aspect = Self.keyboardAspectRatio(scale: next.keyboardHeightScale)
            next.backgroundImageCrop = next.backgroundImageCrop.conformed(
                to: aspect,
                imageWidth: Double(original.size.width),
                imageHeight: Double(original.size.height)
            )
        }
        theme = next
        CoreConfig.saveTheme(next)
        if next.backgroundImageFileName != previous.backgroundImageFileName
            || next.backgroundImageCrop != previous.backgroundImageCrop
            || next.keyboardHeightScale != previous.keyboardHeightScale {
            if let original = themeBackgroundImage, next.backgroundImageFileName != nil {
                themeBackgroundCroppedImage = next.backgroundImageCrop.croppedImage(from: original)
            } else {
                themeBackgroundCroppedImage = nil
            }
        }
    }

    @discardableResult
    func setThemeBackgroundImage(_ data: Data) -> Bool {
        guard let fileName = CoreConfig.writeThemeBackgroundImage(data, hasFullAccess: true) else {
            errorMessage = "背景画像を保存できませんでした。"
            return false
        }
        guard let image = UIImage(data: data) else {
            errorMessage = "画像を読み込めませんでした。"
            return false
        }
        var next = theme
        next.backgroundMode = .image
        next.backgroundImageFileName = fileName
        next.backgroundImageCrop = ThemeImageCrop.aspectFit(
            imageWidth: Double(image.size.width),
            imageHeight: Double(image.size.height),
            aspectRatio: Self.keyboardAspectRatio(scale: theme.keyboardHeightScale)
        )
        themeBackgroundImage = image
        updateTheme(next)
        themeBackgroundCroppedImage = next.backgroundImageCrop.croppedImage(from: image)
        return true
    }

    func resetTheme() {
        let next = KeyboardTheme()
        themeBackgroundImage = nil
        themeBackgroundCroppedImage = nil
        updateTheme(next)
    }

    @discardableResult
    func saveCurrentTheme(named rawName: String) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorMessage = "テーマの名前を入力してください。"
            return false
        }
        let id = UUID().uuidString
        var savedTheme = theme
        let directory = CoreConfig.resolveDataDirectory(hasFullAccess: true)
        if let original = themeBackgroundImage,
           let data = original.jpegData(compressionQuality: 0.9) ?? original.pngData() {
            let fileName = CoreConfig.savedThemeBackgroundImageFileName(id: id)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: directory.appendingPathComponent(fileName), options: .atomic)
                savedTheme.backgroundImageFileName = fileName
            } catch {
                savedTheme.backgroundImageFileName = nil
            }
        } else {
            savedTheme.backgroundImageFileName = nil
        }
        savedThemes.append(SavedKeyboardTheme(id: id, name: name, theme: savedTheme))
        CoreConfig.saveSavedThemes(savedThemes)
        errorMessage = nil
        return true
    }

    @discardableResult
    func renameSavedTheme(_ saved: SavedKeyboardTheme, to rawName: String) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorMessage = "テーマの名前を入力してください。"
            return false
        }
        guard let index = savedThemes.firstIndex(where: { $0.id == saved.id }) else { return false }
        savedThemes[index].name = name
        CoreConfig.saveSavedThemes(savedThemes)
        errorMessage = nil
        return true
    }

    func loadSavedTheme(_ saved: SavedKeyboardTheme) {
        let directory = CoreConfig.resolveDataDirectory(hasFullAccess: true)
        var next = saved.theme
        if let fileName = next.backgroundImageFileName, !fileName.isEmpty {
            let savedURL = directory.appendingPathComponent(fileName)
            if let data = try? Data(contentsOf: savedURL), let original = UIImage(data: data) {
                let activeFileName = CoreConfig.themeBackgroundImageFileName
                let activeURL = directory.appendingPathComponent(activeFileName)
                try? data.write(to: activeURL, options: .atomic)
                next.backgroundImageFileName = activeFileName
                let aspect = Self.keyboardAspectRatio(scale: next.keyboardHeightScale)
                next.backgroundImageCrop = next.backgroundImageCrop.conformed(
                    to: aspect,
                    imageWidth: Double(original.size.width),
                    imageHeight: Double(original.size.height)
                )
                themeBackgroundImage = original
                themeBackgroundCroppedImage = next.backgroundImageCrop.croppedImage(from: original)
            } else {
                next.backgroundImageFileName = nil
                themeBackgroundImage = nil
                themeBackgroundCroppedImage = nil
            }
        } else {
            themeBackgroundImage = nil
            themeBackgroundCroppedImage = nil
        }
        updateTheme(next)
    }

    func deleteSavedTheme(_ saved: SavedKeyboardTheme) {
        savedThemes.removeAll { $0.id == saved.id }
        CoreConfig.saveSavedThemes(savedThemes)
        if let fileName = saved.theme.backgroundImageFileName, fileName.hasPrefix("saved-theme-") {
            let url = CoreConfig.resolveDataDirectory(hasFullAccess: true).appendingPathComponent(fileName)
            try? FileManager.default.removeItem(at: url)
        }
    }

    func reloadKeyCount() {
        keyCountTotal = Self.readKeyCountTotal(directory: dataDir)
    }

    private static func readKeyCountTotal(directory: URL) -> Int64? {
        let url = directory.appendingPathComponent("keycount.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let number = object["Total"] as? NSNumber { return number.int64Value }
        if let number = object["total"] as? NSNumber { return number.int64Value }
        return nil
    }

    func previewHiragana(_ input: String) -> String {
        dictionaryClient.toHiragana(input)
    }

    func reloadDictionary() {
        let res = dictionaryClient.list()
        if let list = res.words {
            words = list
            errorMessage = res.error
        } else {
            words = []
            errorMessage = res.error
        }
    }

    func addWord(reading: String, word: String) -> Bool {
        statusMessage = nil
        let res = dictionaryClient.add(reading: reading, word: word)
        if let list = res.words {
            words = list
        }
        errorMessage = res.error
        return res.error == nil
    }

    func editWord(target: UserWordEntry, reading: String, word: String) -> Bool {
        statusMessage = nil
        let res = dictionaryClient.edit(target: target, reading: reading, word: word)
        if let list = res.words {
            words = list
        }
        errorMessage = res.error
        return res.error == nil
    }

    func removeWords(at offsets: IndexSet) {
        statusMessage = nil
        for idx in offsets {
            guard idx < words.count else { continue }
            let res = dictionaryClient.remove(target: words[idx])
            if let list = res.words {
                words = list
            }
            errorMessage = res.error
        }
    }

    func exportDocument() -> UserDictDocument {
        let header = "# Meltype ユーザー辞書: 1 行に「読み<Tab>単語」"
        let lines = words.map { w in
            if !w.category.isEmpty {
                return "\(w.reading)\t\(w.word)\t\(w.pos)\t\(w.category)"
            }
            return w.pos == "名詞" ? "\(w.reading)\t\(w.word)" : "\(w.reading)\t\(w.word)\t\(w.pos)"
        }
        return UserDictDocument(text: ([header] + lines).joined(separator: "\n") + "\n")
    }

    func importUserDict(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            errorMessage = "UTF-8 のテキストファイルを読み込めませんでした。"
            return
        }
        var added = 0
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("!") { continue }
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 2 else { continue }
            let res = dictionaryClient.add(reading: fields[0], word: fields[1])
            if let list = res.words { words = list }
            if res.error == nil { added += 1 }
        }
        errorMessage = nil
        statusMessage = "\(added) 語を取り込みました。"
    }
}

struct MainSettingsView: View {
    @StateObject private var model = SettingsViewModel()
    @State private var editingSavedTheme: SavedKeyboardTheme?
    @State private var editingSavedThemeName = ""

    private func boolBinding(_ keyPath: ReferenceWritableKeyPath<SettingsViewModel, Bool>, key: String) -> Binding<Bool> {
        Binding(
            get: { model[keyPath: keyPath] },
            set: { value in
                model[keyPath: keyPath] = value
                model.setConfig(value, key: key)
            }
        )
    }

    private func stringBinding(_ keyPath: ReferenceWritableKeyPath<SettingsViewModel, String>, key: String) -> Binding<String> {
        Binding(
            get: { model[keyPath: keyPath] },
            set: { value in
                model[keyPath: keyPath] = value
                model.setConfig(value, key: key)
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("セットアップ") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("1. 「設定」→「一般」→「キーボード」→「キーボード」を開く")
                        Text("2. 「新しいキーボードを追加...」から「Meltype」を選ぶ")
                        Text("3. 設定やユーザー辞書を共有する場合は「フルアクセスを許可」をオンにする")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)

                    Button("iOS の設定を開く") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }

                Section("試し打ち") {
                    TextField("ここをタップして Meltype に切り替え", text: $model.sampleText)
                }

                Section("保存したテーマ") {
                    if model.savedThemes.isEmpty {
                        Text("保存したテーマはまだありません。「テーマ・背景・キー配置」で名前を付けて保存できます。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(model.savedThemes) { saved in
                                    SavedThemeCard(
                                        saved: saved,
                                        onApply: { model.loadSavedTheme(saved) },
                                        onEdit: {
                                            editingSavedTheme = saved
                                            editingSavedThemeName = saved.name
                                        },
                                        onDelete: { model.deleteSavedTheme(saved) }
                                    )
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                        .listRowInsets(EdgeInsets())
                        Text("タップでテーマを反映、右上の「…」から名前の編集と削除ができます。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("テーマ") {
                    NavigationLink {
                        ThemeSettingsView(model: model)
                    } label: {
                        Label("テーマ・背景・キー配置", systemImage: "paintpalette")
                    }
                    Text("背景 (単色・グラデーション・画像)、キーの色と枠線、ポップアップ、キーボードの高さ、キーの配置を変えられます。変更したら「テーマ名」を付けて保存できます。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("変換") {
                    Toggle("ライブ変換", isOn: Binding(
                        get: { model.liveConversion },
                        set: { model.updateLiveConversion($0) }
                    ))
                    Toggle("予測変換の候補", isOn: boolBinding(\.predictiveCandidates, key: "PredictiveCandidates"))
                    Toggle("予測変換に英字の社名・サービス名", isOn: boolBinding(\.englishNamePredictions, key: "EnglishNamePredictions"))
                    Toggle("キー操作の触覚フィードバック", isOn: Binding(
                        get: { model.hapticsEnabled },
                        set: { model.updateHaptics($0) }
                    ))
                }

                Section("英語 / 日本語の判定") {
                    Toggle("自動で判定する", isOn: boolBinding(\.autoDetection, key: "AutoDetection"))
                }

                Section("便利変換") {
                    Toggle("リアルタイム敬語変換", isOn: boolBinding(\.keigoMode, key: "KeigoMode"))
                    Toggle("英語の短縮語を自動でひらく", isOn: boolBinding(\.expandEnglishAbbreviations, key: "ExpandEnglishAbbreviations"))
                    Toggle("計算式", isOn: boolBinding(\.calculatorCandidates, key: "CalculatorCandidates"))
                }

                Section("記号・スペース") {
                    Picker("句読点", selection: stringBinding(\.punctuation, key: "Punctuation")) {
                        Text("、。").tag("Japanese")
                        Text("，．").tag("FullWidthCommaPeriod")
                        Text("，。").tag("FullWidthCommaKuten")
                        Text("、．").tag("ToutenFullWidthPeriod")
                    }
                    Picker("スペースの幅", selection: stringBinding(\.spaceWidth, key: "SpaceWidth")) {
                        Text("標準 (Space は半角、Shift + Space は全角)").tag("Standard")
                        Text("Space も Shift + Space も半角").tag("HalfWidth")
                        Text("Space は全角、Shift + Space は半角").tag("FullWidth")
                    }
                    Toggle("英単語の前後にスペース", isOn: boolBinding(\.spaceAroundEnglish, key: "SpaceAroundEnglish"))
                    Toggle("半角数字の前後にスペース", isOn: boolBinding(\.spaceAroundNumbers, key: "SpaceAroundNumbers"))
                    Toggle("カッコを打ったら中にカーソルを移動", isOn: boolBinding(\.cursorIntoBrackets, key: "CursorIntoBrackets"))
                    Toggle("z + 記号・hjkl", isOn: boolBinding(\.zSymbols, key: "ZSymbols"))
                    Toggle("カッコを全角で入力 () → （）", isOn: Binding(
                        get: { model.fullWidthParentheses },
                        set: { on in
                            model.fullWidthParentheses = on
                            model.setSymbol("()", form: on ? "（）" : nil)
                        }
                    ))
                    Picker("角括弧", selection: Binding(
                        get: { model.squareBrackets },
                        set: { value in
                            model.squareBrackets = value
                            model.setSymbol("[]", form: value == "[]" ? nil : value)
                        }
                    )) {
                        Text("[]").tag("[]")
                        Text("「」").tag("「」")
                        Text("［］").tag("［］")
                    }
                    Picker("スラッシュ", selection: Binding(
                        get: { model.slashStyle },
                        set: { value in
                            model.slashStyle = value
                            model.setSymbol("/", form: value == "/" ? nil : value)
                        }
                    )) {
                        Text("/").tag("/")
                        Text("・").tag("・")
                        Text("／").tag("／")
                    }
                    Picker("二重引用符", selection: Binding(
                        get: { model.doubleQuoteStyle },
                        set: { value in
                            model.doubleQuoteStyle = value
                            model.setSymbol("\"\"", form: value == "\"\"" ? nil : value)
                        }
                    )) {
                        Text("\"\"").tag("\"\"")
                        Text("“”").tag("“”")
                        Text("””").tag("””")
                        Text("〝〟").tag("〝〟")
                        Text("＂＂").tag("＂＂")
                    }
                    Picker("単一引用符", selection: Binding(
                        get: { model.singleQuoteStyle },
                        set: { value in
                            model.singleQuoteStyle = value
                            model.setSymbol("''", form: value == "''" ? nil : value)
                        }
                    )) {
                        Text("''").tag("''")
                        Text("‘’").tag("‘’")
                        Text("’’").tag("’’")
                        Text("＇＇").tag("＇＇")
                    }
                }

                Section("打鍵数・ログ") {
                    Picker("打鍵数", selection: stringBinding(\.keyCountMode, key: "KeyCount")) {
                        Text("数えない").tag("Off")
                        Text("数える").tag("Count")
                    }
                    if model.keyCountMode == "Off" {
                        Text("打鍵数を記録すると、ここに合計が表示されます。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        HStack {
                            Text("合計")
                            Spacer()
                            Text(model.keyCountTotal.map { "\($0) 回" } ?? "まだ記録がありません")
                                .foregroundStyle(.secondary)
                        }
                        Button("表示を更新") { model.reloadKeyCount() }
                    }
                    Toggle("ファイルにログを書く (meltype.log)", isOn: boolBinding(\.fileLog, key: "FileLog"))
                    Toggle("ログに入力した文字を残す", isOn: boolBinding(\.logTypedText, key: "LogTypedText"))
                        .disabled(!model.fileLog)
                }

                Section("辞書") {
                    NavigationLink("ユーザー辞書 (\(model.words.count) 語)") {
                        UserDictionaryView(model: model)
                    }
                }

                Section("プライバシー") {
                    Text("Meltype はネットワーク通信を行いません。入力した内容・学習データ・ユーザー辞書はすべて端末内にのみ保存されます。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Meltype")
            .onAppear {
                model.reloadKeyCount()
            }
            .alert(
                "テーマ名を編集",
                isPresented: Binding(
                    get: { editingSavedTheme != nil },
                    set: { if !$0 { editingSavedTheme = nil } }
                )
            ) {
                TextField("テーマ名", text: $editingSavedThemeName)
                Button("キャンセル", role: .cancel) {
                    editingSavedTheme = nil
                }
                Button("保存") {
                    if let target = editingSavedTheme {
                        _ = model.renameSavedTheme(target, to: editingSavedThemeName)
                    }
                    editingSavedTheme = nil
                }
                .disabled(editingSavedThemeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: {
                Text("保存したテーマの名前を変更します。")
            }
        }
    }
}

struct UserDictionaryView: View {
    @ObservedObject var model: SettingsViewModel
    @State private var readingInput: String = ""
    @State private var wordInput: String = ""
    @State private var editingTarget: UserWordEntry?
    @State private var editReading: String = ""
    @State private var editWord: String = ""
    @State private var showingImporter = false
    @State private var showingExporter = false
    @State private var exportDoc = UserDictDocument()

    var body: some View {
        List {
            Section("単語を登録") {
                TextField("読み (ローマ字可・例: nihongo)", text: $readingInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !readingInput.isEmpty {
                    Text("ひらがな: \(model.previewHiragana(readingInput))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                TextField("単語 (例: 日本語)", text: $wordInput)
                    .autocorrectionDisabled()
                Button("追加") {
                    if model.addWord(reading: readingInput, word: wordInput) {
                        readingInput = ""
                        wordInput = ""
                    }
                }
                .disabled(readingInput.trimmingCharacters(in: .whitespaces).isEmpty
                    || wordInput.trimmingCharacters(in: .whitespaces).isEmpty)

                if let error = model.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if let status = model.statusMessage {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("ファイル連携 (userdict.txt)") {
                Button("userdict.txt を取り込む") {
                    showingImporter = true
                }
                Button("userdict.txt を書き出す") {
                    exportDoc = model.exportDocument()
                    showingExporter = true
                }
            }

            Section("登録済みの単語 (タップで編集)") {
                if model.words.isEmpty {
                    Text("登録されている単語はありません")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.words) { item in
                        Button {
                            editingTarget = item
                            editReading = item.reading
                            editWord = item.word
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.word)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                Text(item.reading)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete(perform: model.removeWords)
                }
            }
        }
        .navigationTitle("ユーザー辞書")
        .onAppear {
            model.reloadDictionary()
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.plainText]
        ) { result in
            if case .success(let url) = result {
                model.importUserDict(from: url)
            }
        }
        .fileExporter(
            isPresented: $showingExporter,
            document: exportDoc,
            contentType: .plainText,
            defaultFilename: "userdict.txt"
        ) { result in
            if case .failure(let error) = result {
                model.errorMessage = error.localizedDescription
            }
        }
        .sheet(item: $editingTarget) { target in
            NavigationStack {
                Form {
                    TextField("読み (ローマ字可)", text: $editReading)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !editReading.isEmpty {
                        Text("ひらがな: \(model.previewHiragana(editReading))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    TextField("単語", text: $editWord)
                        .autocorrectionDisabled()
                }
                .navigationTitle("単語を編集")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("キャンセル") { editingTarget = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            if model.editWord(target: target, reading: editReading, word: editWord) {
                                editingTarget = nil
                            }
                        }
                        .disabled(editReading.trimmingCharacters(in: .whitespaces).isEmpty
                            || editWord.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }
}
