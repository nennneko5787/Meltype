// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import Foundation
import Testing
@testable import MeltypeCoreKit

@MainActor
private final class MockTextProxy: TextDocumentProxyControlling {
    var before: String = ""
    var after: String = ""
    var marked: String?
    var markedSelectedRange: NSRange = NSRange(location: 0, length: 0)
    var selection: String?
    var markedCursorUTF16: Int?
    var beforeReadCount: Int = 0
    var afterReadCount: Int = 0
    var selectionReadCount: Int = 0

    var documentContextBeforeInput: String? {
        beforeReadCount += 1
        if let marked {
            if let offset = markedCursorUTF16 {
                let text = marked as NSString
                let clamped = min(max(0, offset), text.length)
                return before + text.substring(to: clamped)
            }
            return before + marked
        }
        return before
    }

    var documentContextAfterInput: String? {
        afterReadCount += 1
        if let marked, let offset = markedCursorUTF16 {
            let text = marked as NSString
            let clamped = min(max(0, offset), text.length)
            return text.substring(from: clamped) + after
        }
        return after
    }

    var selectedText: String? {
        selectionReadCount += 1
        return selection
    }

    func insertText(_ text: String) {
        before += text
    }

    func deleteBackward() {
        guard !before.isEmpty else { return }
        before.removeLast()
    }

    func setMarkedText(_ markedText: String, selectedRange: NSRange) {
        marked = markedText.isEmpty ? nil : markedText
        markedSelectedRange = selectedRange
    }

    func unmarkText() {
        if let marked {
            before += marked
            self.marked = nil
        }
        markedSelectedRange = NSRange(location: 0, length: 0)
    }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        if offset < 0 {
            let count = min(-offset, before.count)
            let moved = String(before.suffix(count))
            before.removeLast(count)
            after = moved + after
        } else if offset > 0 {
            let count = min(offset, after.count)
            let moved = String(after.prefix(count))
            after.removeFirst(count)
            before += moved
        }
    }
}

@Suite("MeltypeCoreKit Unit & Integration Tests")
struct MeltypeCoreKitTests {
    @Test("FieldPolicy maps password, email, and numeric fields accurately")
    func fieldPolicyMapping() {
        let pw = FieldPolicy.evaluate(isSecureTextEntry: true, keyboardKind: .standard)
        #expect(pw.isPassword)
        #expect(pw.isPassthrough)
        #expect(!pw.recordsEmoji)
        #expect(!pw.showsRecentEmoji)

        let email = FieldPolicy.evaluate(isSecureTextEntry: false, keyboardKind: .emailAddress)
        #expect(email.traits == ["Email"])
        #expect(email.isPassthrough)
        #expect(!email.startsOnSymbols)

        let num = FieldPolicy.evaluate(isSecureTextEntry: false, keyboardKind: .decimalPad)
        #expect(num.traits == ["Numeric"])
        #expect(num.startsOnSymbols)

        let normal = FieldPolicy.evaluate(isSecureTextEntry: false, keyboardKind: .standard)
        #expect(normal.traits.isEmpty)
        #expect(!normal.isPassthrough)
        #expect(!normal.startsInAlphanumeric)

        let url = FieldPolicy.evaluate(isSecureTextEntry: false, keyboardKind: .url)
        #expect(url.traits.isEmpty)
        #expect(!url.isPassthrough)
        #expect(url.startsInAlphanumeric)

        let ascii = FieldPolicy.evaluate(isSecureTextEntry: false, keyboardKind: .asciiCapable)
        #expect(!ascii.isPassthrough)
        #expect(ascii.startsInAlphanumeric)

        let webSearch = FieldPolicy.evaluate(isSecureTextEntry: false, keyboardKind: .webSearch)
        #expect(!webSearch.startsInAlphanumeric)
    }

    @Test("ImeEventFactory builds AlphanumericModeSelected and CoreInputAdapter preserves up to 256 before chars")
    @MainActor
    func alphanumericEventAndExtendedBeforeContext() throws {
        let json = ImeEventFactory.alphanumericModeSelected(field: nil)
        let data = try #require(json.data(using: .utf8))
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(obj["type"] as? String == "AlphanumericModeSelected")

        let proxy = MockTextProxy()
        proxy.before = String(repeating: "a", count: 300)
        let adapter = CoreInputAdapter()
        let facts = adapter.fieldFacts(from: proxy)
        #expect(facts.before?.count == 256)
    }

    @Test("KeyLayouts defines Romaji, QWERTY, and two symbol pages with punctuation")
    func keyLayoutsCompleteness() {
        let romaji = KeyLayouts.romaji(needsGlobeKey: true)
        #expect(romaji.rows.count == 4)
        #expect(romaji.rows[1].contains(where: { $0.label == "ー" }))
        #expect(romaji.rows[3].contains(where: { $0.action == .nextInputMode }))
        #expect(romaji.rows[3].contains(where: { $0.label == "abc" }))
        #expect(romaji.rows[3].contains(where: { $0.label == "、" }))
        #expect(romaji.rows[3].contains(where: { $0.label == "。" }))
        #expect(romaji.rows[3].contains(where: { $0.action == .emoji }))

        let qwerty = KeyLayouts.qwerty(needsGlobeKey: false)
        #expect(qwerty.rowSpecs[1].leadingIndentWeight == 0.5)
        #expect(qwerty.rowSpecs[1].trailingIndentWeight == 0.5)
        #expect(qwerty.rows[2].first?.action == .shift)
        #expect(romaji.rows[2].first?.action == .shift)

        let sym1 = KeyLayouts.symbols(needsGlobeKey: false, origin: .romaji)
        #expect(sym1.rows[2].contains(where: { $0.action == .switchLayout(.symbols2) && $0.id == "sym2" }))
        #expect(!sym1.rows.contains(where: { row in row.contains(where: { $0.id == "sym1" }) }))
        #expect(sym1.rows[3].contains(where: { $0.action == .backToLetters && $0.label == "あa" }))
        #expect(sym1.rows[3].contains(where: { $0.action == .emoji }))

        let sym2 = KeyLayouts.symbols2(needsGlobeKey: false, origin: .qwerty)
        #expect(sym2.rows[2].contains(where: { $0.action == .switchLayout(.symbols) && $0.id == "sym1" }))
        #expect(!sym2.rows.contains(where: { row in row.contains(where: { $0.id == "sym2" }) }))
        #expect(sym2.rows[3].contains(where: { $0.action == .backToLetters && $0.label == "abc" }))

        let searchRomaji = KeyLayouts.layout(for: .romaji, needsGlobeKey: false, enterLabel: ReturnKeyLabel.search.rawValue)
        #expect(searchRomaji.rows[3].last?.label == "検索")

        let ipadRomaji = KeyLayouts.layout(for: .romaji, needsGlobeKey: true, includeDismissKey: true)
        #expect(ipadRomaji.isPadStyle)
        #expect(ipadRomaji.rows[0].first?.id == "tab")
        #expect(ipadRomaji.rows[0].contains(where: { $0.label == "q" }))
        #expect(ipadRomaji.rows[2].last?.action == .delete)
        #expect(ipadRomaji.rows[3].last?.action == .dismissKeyboard)
    }

    @Test("Theme keyboard layout moves and hides configurable keys")
    func themeKeyboardLayoutCustomization() {
        var layout = ThemeKeyboardLayout.default
        layout.globe.isEnabled = false
        layout.emoji.isEnabled = false
        layout.language.row = 0
        layout.language.align = .leading
        layout.language.order = 0
        layout.enter.row = 1
        layout.enter.align = .trailing
        layout.enter.order = 8

        let spec = KeyLayouts.layout(for: .romaji, needsGlobeKey: true, layoutConfig: layout)
        #expect(spec.rows[0].first?.action == .toggleLanguage)
        #expect(spec.rows[1].last?.action == .enter)
        #expect(!spec.rows.contains(where: { row in row.contains(where: { $0.action == .nextInputMode || $0.action == .emoji }) }))

        let noGlobe = KeyLayouts.layout(for: .qwerty, needsGlobeKey: false, layoutConfig: .default)
        #expect(!noGlobe.rows.contains(where: { row in row.contains(where: { $0.action == .nextInputMode }) }))
    }

    @Test("Key layouts keep separate configs and allow moving shift and symbol page keys")
    func keyLayoutsPerLayoutCustomization() {
        var theme = KeyboardTheme()
        theme.keyboardLayouts.qwerty.shift.row = 1
        theme.keyboardLayouts.qwerty.shift.align = .trailing
        theme.keyboardLayouts.qwerty.shift.order = 9
        theme.keyboardLayouts.symbols.symbolPage2.isEnabled = false
        theme.keyboardLayouts.symbols2.symbolPage1.row = 0
        theme.keyboardLayouts.symbols2.symbolPage1.align = .leading
        theme.keyboardLayouts.symbols2.symbolPage1.order = 0

        let qwerty = KeyLayouts.layout(for: .qwerty, needsGlobeKey: true, layoutConfig: theme.keyboardLayouts.qwerty)
        let romaji = KeyLayouts.layout(for: .romaji, needsGlobeKey: true, layoutConfig: theme.keyboardLayouts.romaji)
        let symbols = KeyLayouts.layout(for: .symbols, needsGlobeKey: true, layoutConfig: theme.keyboardLayouts.symbols)
        let symbols2 = KeyLayouts.layout(for: .symbols2, needsGlobeKey: true, layoutConfig: theme.keyboardLayouts.symbols2)

        #expect(qwerty.rows[1].last?.action == .shift)
        #expect(!qwerty.rows[2].contains(where: { $0.action == .shift }))
        #expect(romaji.rows[2].first?.action == .shift)
        #expect(!symbols.rows.contains(where: { row in row.contains(where: { $0.id == "sym2" }) }))
        #expect(symbols2.rows[0].first?.id == "sym1")
        #expect(symbols2.rows[0].first?.action == .switchLayout(.symbols))

        let encoded = try! JSONEncoder().encode(theme)
        let decoded = try! JSONDecoder().decode(KeyboardTheme.self, from: encoded)
        #expect(decoded == theme)
        #expect(decoded.keyboardLayouts.qwerty.shift.row == 1)
        #expect(decoded.keyboardLayouts.romaji.shift.row == 2)
        #expect(!decoded.keyboardLayouts.symbols.symbolPage2.isEnabled)
        #expect(decoded.keyboardLayouts.symbols2.symbolPage1.row == 0)

        #expect(ThemeConfigurableKey(keySpec: KeySpec(id: "shift", action: .shift, label: "⇧")) == .shift)
        #expect(ThemeConfigurableKey(keySpec: KeySpec(id: "sym1", action: .switchLayout(.symbols), label: "123")) == .symbolPage1)
        #expect(ThemeConfigurableKey(keySpec: KeySpec(id: "sym2", action: .switchLayout(.symbols2), label: "#+=")) == .symbolPage2)
        #expect(ThemeConfigurableKey.shift.isAvailable(in: .qwerty))
        #expect(!ThemeConfigurableKey.shift.isAvailable(in: .symbols))
        #expect(ThemeConfigurableKey.symbolPage1.isAvailable(in: .symbols2))
        #expect(!ThemeConfigurableKey.symbolPage1.isAvailable(in: .symbols))
        #expect(ThemeConfigurableKey.symbolPage2.isAvailable(in: .symbols))
        #expect(!ThemeConfigurableKey.symbolPage2.isAvailable(in: .symbols2))
    }

    @Test("KeyboardTheme migrates the legacy single layout to every layout")
    func keyboardThemeLegacyLayoutMigration() throws {
        var legacy = ThemeKeyboardLayout.default
        legacy.emoji.isEnabled = false
        legacy.language.row = 1
        legacy.language.align = .leading
        legacy.language.order = 0

        var layoutObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as! [String: Any]
        // 前の版には shift / symbolPage1 / symbolPage2 が無い
        layoutObject.removeValue(forKey: "shift")
        layoutObject.removeValue(forKey: "symbolPage1")
        layoutObject.removeValue(forKey: "symbolPage2")

        var themeObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(KeyboardTheme())) as! [String: Any]
        themeObject.removeValue(forKey: "keyboardLayouts")
        // 前の版には変換候補の文字色も無い
        themeObject.removeValue(forKey: "candidateTextColor")
        themeObject.removeValue(forKey: "keySpacingScale")
        themeObject["keyboardLayout"] = layoutObject
        let data = try JSONSerialization.data(withJSONObject: themeObject)
        let decoded = try JSONDecoder().decode(KeyboardTheme.self, from: data)

        for layout in LayoutId.allCases {
            #expect(!decoded.keyboardLayouts[layout].emoji.isEnabled)
            #expect(decoded.keyboardLayouts[layout].language.row == 1)
            #expect(decoded.keyboardLayouts[layout].shift.isEnabled)
            #expect(decoded.keyboardLayouts[layout].symbolPage1.isEnabled)
            #expect(decoded.keyboardLayouts[layout].symbolPage2.isEnabled)
        }
        #expect(decoded.candidateTextColor == decoded.representativeBackgroundColor.contrastingTextColor)
        #expect(decoded.keySpacingScale == 1)
    }

    @Test("KeyCountLog reads keycount.json and maps counts to keyboard keys")
    func keyCountLogMapping() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("meltype-keycount-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let json = #"{"Total":12,"Keys":{"Q":5," ":3,"BackSpace":2,"Enter":1,"。":1},"Days":{"2027-01-01":12},"Hours":[0,0,0,0,0,0,0,0,0,0,0,0,12,0,0,0,0,0,0,0,0,0,0,0]}"#
        try Data(json.utf8).write(to: directory.appendingPathComponent(KeyCountLog.fileName))

        let snapshot = try #require(KeyCountLog.load(directory: directory))
        #expect(snapshot.total == 12)
        #expect(snapshot.keys["Q"] == 5)
        #expect(KeyCountLog.count(for: KeySpec(id: "r0_0_q", action: .romaji("q"), label: "q"), in: snapshot.keys) == 5)
        #expect(KeyCountLog.count(for: KeySpec(id: "space", action: .space, label: "空白"), in: snapshot.keys) == 3)
        #expect(KeyCountLog.count(for: KeySpec(id: "del", action: .delete, label: "⌫"), in: snapshot.keys) == 2)
        #expect(KeyCountLog.count(for: KeySpec(id: "enter", action: .enter, label: "改行"), in: snapshot.keys) == 1)
        #expect(KeyCountLog.count(for: KeySpec(id: "s_period", action: .text("。"), label: "。"), in: snapshot.keys) == 1)
        #expect(KeyCountLog.count(for: KeySpec(id: "s_kaomoji", action: .text("^^"), label: "^^"), in: snapshot.keys) == 0)
        #expect(KeyCountLog.count(for: KeySpec(id: "shift", action: .shift, label: "⇧"), in: snapshot.keys) == 0)
        #expect(KeyCountLog.load(directory: directory.appendingPathComponent("missing")) == nil)
    }

    @Test("KeyboardTheme round-trips and color helpers classify contrast")
    func keyboardThemeCodable() throws {
        var theme = KeyboardTheme()
        theme.backgroundMode = .gradient
        theme.gradientStartColor = RGBAColor(hex: 0x112233)
        theme.gradientEndColor = RGBAColor(hex: 0xAABBCC)
        theme.gradientAngle = 90
        theme.backgroundBrightness = 0.7
        theme.backgroundImageCrop = ThemeImageCrop.aspectFit(imageWidth: 4000, imageHeight: 3000)
        theme.keyboardHeightScale = 1.2
        theme.keySpacingScale = 1.4
        theme.keyBackgroundEnabled = false
        theme.keyTextColor = RGBAColor(hex: 0x123456)
        theme.specialKeyTextColor = RGBAColor(hex: 0xABCDEF)
        theme.specialKeyBorderColor = RGBAColor(hex: 0xFF0000, alpha: 0.5)
        theme.candidateTextColor = RGBAColor(hex: 0x336699)
        theme.popupSize = 1.3
        theme.keyboardLayouts.romaji.emoji.row = 1
        theme.keyboardLayouts.romaji.comma.isEnabled = false

        let data = try JSONEncoder().encode(theme)
        let decoded = try JSONDecoder().decode(KeyboardTheme.self, from: data)
        #expect(decoded == theme)
        #expect(abs((decoded.backgroundImageCrop.width * 4000) / (decoded.backgroundImageCrop.height * 3000) - ThemeImageCrop.keyboardAspectRatio) < 0.001)
        let moved = decoded.backgroundImageCrop.moved(dx: 1, dy: 1)
        #expect(moved.x == 0 && moved.y == 0)
        let zoomed = decoded.backgroundImageCrop.zoomed(by: 2, imageWidth: 4000, imageHeight: 3000)
        #expect(zoomed.width < decoded.backgroundImageCrop.width)
        #expect(abs((zoomed.width * 4000) / (zoomed.height * 3000) - ThemeImageCrop.keyboardAspectRatio) < 0.001)
        #expect(decoded.keyTextColor == RGBAColor(hex: 0x123456))
        #expect(decoded.specialKeyTextColor == RGBAColor(hex: 0xABCDEF))
        #expect(decoded.candidateTextColor == RGBAColor(hex: 0x336699))
        #expect(decoded.keySpacingScale == 1.4)
        #expect(decoded.keyboardLayouts.romaji.emoji.row == 1)
        #expect(!decoded.keyboardLayouts.romaji.comma.isEnabled)
        #expect(decoded.keyboardLayouts.qwerty == .default)

        #expect(RGBAColor(hex: 0x000000).contrastingTextColor.luminance > 0.9)
        #expect(RGBAColor(hex: 0xFFFFFF).contrastingTextColor.luminance < 0.1)
        #expect(ThemeConfigurableKey(keySpec: KeySpec(id: "lang", action: .toggleLanguage, label: "abc")) == .language)
        #expect(ThemeConfigurableKey(keySpec: KeySpec(id: "emoji", action: .emoji, label: "😊")) == .emoji)
        #expect(ThemeConfigurableKey(keySpec: KeySpec(id: "q", action: .romaji("q"), label: "q")) == nil)
        #expect(KeySpec(id: "q", action: .romaji("q"), label: "q").isAlphanumeric)
        #expect(KeySpec(id: "1", action: .text("1"), label: "1").isAlphanumeric)
        #expect(!KeySpec(id: "space", action: .space, label: "空白").isAlphanumeric)
        #expect(!KeySpec(id: "comma", action: .text("、"), label: "、").isAlphanumeric)
    }

    @Test("ThemeImageCrop zoom keeps the pinch anchor and conforms to a new aspect ratio")
    func themeImageCropZoomAndConform() {
        let fit = ThemeImageCrop.aspectFit(imageWidth: 4000, imageHeight: 3000, aspectRatio: 1.4)
        let zoomed = fit.zoomed(by: 2, anchorU: 0.3, anchorV: 0.6, imageWidth: 4000, imageHeight: 3000, aspectRatio: 1.4)
        #expect(abs(zoomed.width - fit.width / 2) < 0.0001)
        let anchorX = fit.x + 0.3 * fit.width
        let newAnchorX = zoomed.x + 0.3 * zoomed.width
        #expect(abs(anchorX - newAnchorX) < 0.0001)
        let anchorY = fit.y + 0.6 * fit.height
        let newAnchorY = zoomed.y + 0.6 * zoomed.height
        #expect(abs(anchorY - newAnchorY) < 0.0001)

        let conformed = fit.conformed(to: 2.0, imageWidth: 4000, imageHeight: 3000)
        #expect(abs((conformed.width * 4000) / (conformed.height * 3000) - 2.0) < 0.001)

        var theme = KeyboardTheme()
        theme.backgroundImageCrop = zoomed
        let saved = SavedKeyboardTheme(id: "theme-1", name: "テスト", theme: theme)
        let data = try! JSONEncoder().encode([saved])
        let decoded = try! JSONDecoder().decode([SavedKeyboardTheme].self, from: data)
        #expect(decoded == [saved])
    }

    @Test("SpaceGestureTracker handles tap, long-press horizontal slide, and vertical swipe")
    func spaceGestureBehavior() {
        var tracker = SpaceGestureTracker(stepPoints: 10.0)
        tracker.begin(x: 100, y: 50, timeMs: 0)
        let activated = tracker.activateLongPress(timeMs: 300)
        let stepRight = tracker.move(x: 125, y: 52)
        // anchorX が 100 から 120 に進み (+2 * 10pt)、108 に戻す (-12pt) と -1 ステップになる。
        let stepLeft = tracker.move(x: 108, y: 52)
        let slideOutcome = tracker.end()
        #expect(activated)
        #expect(stepRight == 2)
        #expect(stepLeft == -1)
        #expect(slideOutcome == .consumedHorizontalSlide)

        tracker.begin(x: 100, y: 50, timeMs: 1000)
        _ = tracker.move(x: 102, y: 20)
        let verticalOutcome = tracker.end()
        #expect(verticalOutcome == .verticalLanguageSwipe)

        tracker.begin(x: 100, y: 50, timeMs: 2000)
        let tapOutcome = tracker.end()
        #expect(tapOutcome == .normalTap)

        // 長押しの時間と左右ドラッグの感度を変えられる
        var custom = SpaceGestureTracker(stepPoints: SpaceGestureTracker.stepPoints(forSensitivity: 2.0), longPressMs: 500)
        #expect(SpaceGestureTracker.stepPoints(forSensitivity: 2.0) == 6.0)
        #expect(SpaceGestureTracker.stepPoints(forSensitivity: 0) == SpaceGestureTracker.defaultStepPoints)
        custom.begin(x: 100, y: 50, timeMs: 0)
        let early = custom.activateLongPress(timeMs: 499)
        #expect(!early)
        let customActivated = custom.activateLongPress(timeMs: 500)
        #expect(customActivated)
        let moved = custom.move(x: 106, y: 50)
        #expect(moved == 1)
    }

    @Test("CoreConfig clamps and remembers space gesture settings")
    func spaceGestureConfig() {
        let previousMs = CoreConfig.spaceLongPressMs
        let previousSensitivity = CoreConfig.spaceSlideSensitivity
        defer {
            CoreConfig.spaceLongPressMs = previousMs
            CoreConfig.spaceSlideSensitivity = previousSensitivity
        }

        CoreConfig.spaceLongPressMs = 10
        #expect(CoreConfig.spaceLongPressMs == CoreConfig.minSpaceLongPressMs)
        CoreConfig.spaceLongPressMs = 5000
        #expect(CoreConfig.spaceLongPressMs == CoreConfig.maxSpaceLongPressMs)
        CoreConfig.spaceLongPressMs = 450
        #expect(CoreConfig.spaceLongPressMs == 450)

        CoreConfig.spaceSlideSensitivity = .nan
        #expect(CoreConfig.spaceSlideSensitivity == CoreConfig.defaultSpaceSlideSensitivity)
        CoreConfig.spaceSlideSensitivity = 0.1
        #expect(CoreConfig.spaceSlideSensitivity == CoreConfig.minSpaceSlideSensitivity)
        CoreConfig.spaceSlideSensitivity = 5
        #expect(CoreConfig.spaceSlideSensitivity == CoreConfig.maxSpaceSlideSensitivity)
        CoreConfig.spaceSlideSensitivity = 1.5
        #expect(CoreConfig.spaceSlideSensitivity == 1.5)
        #expect(abs(SpaceGestureTracker.stepPoints(forSensitivity: 1.5) - 8.0) < 0.0001)
    }

    @MainActor
    @Test("CoreInputAdapter applies composing text as plain text and commits")
    func coreInputAdapterAppliesMarkedTextAndCommits() throws {
        let proxy = MockTextProxy()
        proxy.before = "先頭:"
        let adapter = CoreInputAdapter()

        let composingJSON = """
        {
          "version": 1,
          "state": { "languageMode": "Japanese" },
          "result": {
            "consumed": true,
            "commits": [],
            "view": {
              "text": "今日は天気",
              "converting": true,
              "clauses": ["今日は", "天気"],
              "selectedClause": 1,
              "caretBack": 0,
              "typedKeys": "kyouhatenki",
              "candidates": {
                "items": ["天気", "転機"],
                "selected": 0
              }
            }
          }
        }
        """
        let consumed = try adapter.apply(json: composingJSON, to: proxy)
        #expect(consumed)
        #expect(proxy.marked == nil)
        #expect(proxy.before == "先頭:今日は天気")
        #expect(adapter.shownComposing == "今日は天気")
        #expect(adapter.typedKeys == "kyouhatenki")
        #expect(adapter.candidates.map(\.label) == ["天気", "転機"])
        #expect(adapter.selectedCandidateIndex == 0)

        let facts = adapter.fieldFacts(from: proxy)
        #expect(facts.before == "先頭:")
        #expect(facts.composing)

        let commitJSON = """
        {
          "version": 1,
          "state": { "languageMode": "Japanese" },
          "result": {
            "consumed": true,
            "commits": [
              { "text": "今日は天気", "moveCaretBack": 0 }
            ],
            "view": null
          }
        }
        """
        try adapter.apply(json: commitJSON, to: proxy)
        #expect(proxy.marked == nil)
        #expect(proxy.before == "先頭:今日は天気")
        #expect(!adapter.isComposing)
        #expect(adapter.typedKeys == "")
        // 自分の編集直後に非同期で届く textDidChange は自分の編集として吸収する
        #expect(adapter.consumeOwnTextChange(from: proxy))
        // ユーザーが外部タップでカーソルを動かした場合は false (CaretMoved を送るべき)
        proxy.adjustTextPosition(byCharacterOffset: -3)
        #expect(!adapter.consumeOwnTextChange(from: proxy))
    }

    @MainActor
    @Test("CoreInputAdapter caches surrounding context during composition to avoid redundant XPC reads")
    func coreInputAdapterCachesContextDuringComposition() throws {
        let proxy = MockTextProxy()
        proxy.before = "前文"
        proxy.after = "後文"
        let adapter = CoreInputAdapter()

        // 1 打鍵目 (非変換中): proxy から前後文脈を読み出してキャッシュする
        let firstFacts = adapter.fieldFacts(from: proxy)
        #expect(firstFacts.before == "前文")
        #expect(firstFacts.after == "後文")
        #expect(proxy.beforeReadCount == 1)
        #expect(proxy.afterReadCount == 1)

        let composing1 = """
        {
          "version": 1,
          "state": { "languageMode": "Japanese" },
          "result": {
            "consumed": true,
            "commits": [],
            "view": { "text": "か", "converting": false, "clauses": [], "selectedClause": 0, "caretBack": 0, "candidates": null }
          }
        }
        """
        try adapter.apply(json: composing1, to: proxy)
        // 純粋な未確定更新では proxy を再読込せずローカルでスナップショットを組み立てる
        #expect(proxy.beforeReadCount == 1)
        #expect(proxy.afterReadCount == 1)

        // 2 打鍵目 (変換中): キャッシュされた前後文脈を返し、proxy 読み出しは増えない
        let secondFacts = adapter.fieldFacts(from: proxy)
        #expect(secondFacts.before == "前文")
        #expect(secondFacts.after == "後文")
        #expect(secondFacts.composing)
        #expect(proxy.beforeReadCount == 1)
        #expect(proxy.afterReadCount == 1)

        // 自分の未確定文字列の更新による非同期 textDidChange はローカル生成スナップショットで吸収される
        #expect(adapter.consumeOwnTextChange(from: proxy))

        // 確定後はキャッシュが無効化され、次の fieldFacts で最新の前後文脈が再読込される
        let commit = """
        {
          "version": 1,
          "state": { "languageMode": "Japanese" },
          "result": {
            "consumed": true,
            "commits": [{ "text": "蚊", "moveCaretBack": 0 }],
            "view": null
          }
        }
        """
        try adapter.apply(json: commit, to: proxy)
        let afterCommitFacts = adapter.fieldFacts(from: proxy)
        #expect(afterCommitFacts.before == "前文蚊")
        #expect(afterCommitFacts.after == "後文")
        #expect(!afterCommitFacts.composing)
    }

    @Test("CoreConfig writes only known keys atomically")
    func coreConfigPersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("meltype-config-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let config = CoreConfig(directoryURL: tempDir)
        #expect(config.liveConversion == true)
        #expect(config.fullWidthSpace == false)

        config.liveConversion = false
        config.fullWidthSpace = true

        let reloaded = CoreConfig(directoryURL: tempDir)
        #expect(reloaded.liveConversion == false)
        #expect(reloaded.fullWidthSpace == true)
    }

    @MainActor
    @Test("CoreInputAdapter moves committed clauses into the cached before context")
    func coreInputAdapterPartialCommitUpdatesContext() throws {
        let proxy = MockTextProxy()
        proxy.before = "前文"
        proxy.after = "後文"
        let adapter = CoreInputAdapter()
        _ = adapter.fieldFacts(from: proxy)

        let typingJSON = """
        {
          "version": 1,
          "state": { "languageMode": "Japanese" },
          "result": {
            "consumed": true,
            "commits": [],
            "view": { "text": "今日は天気", "converting": true, "clauses": ["今日は", "天気"], "selectedClause": 0, "caretBack": 0, "candidates": null }
          }
        }
        """
        try adapter.apply(json: typingJSON, to: proxy)
        #expect(proxy.before == "前文今日は天気")
        #expect(adapter.consumeOwnTextChange(from: proxy))

        let partial = """
        {
          "version": 1,
          "state": { "languageMode": "Japanese" },
          "result": {
            "consumed": true,
            "commits": [{ "text": "今日は", "moveCaretBack": 0 }],
            "view": { "text": "天気", "converting": true, "clauses": ["天気"], "selectedClause": 0, "caretBack": 0, "candidates": null }
          }
        }
        """
        try adapter.apply(json: partial, to: proxy)
        #expect(proxy.before == "前文今日は天気")
        #expect(adapter.shownComposing == "天気")
        let facts = adapter.fieldFacts(from: proxy)
        #expect(facts.before == "前文今日は")
        #expect(facts.after == "後文")
        #expect(facts.composing)
    }

    @MainActor
    @Test("CoreInputAdapter drops external composition and lets a tap select a clause")
    func coreInputAdapterExternalCompositionAndClauseTap() throws {
        let proxy = MockTextProxy()
        proxy.before = "前文"
        let adapter = CoreInputAdapter()
        _ = adapter.fieldFacts(from: proxy)

        let convertingJSON = """
        {
          "version": 1,
          "state": { "languageMode": "Japanese" },
          "result": {
            "consumed": true,
            "commits": [],
            "view": {
              "text": "今日は天気",
              "converting": true,
              "clauses": ["今日は", "天気"],
              "selectedClause": 0,
              "caretBack": 0,
              "candidates": { "items": ["今日は", "きょうは"], "selected": 0 }
            }
          }
        }
        """
        try adapter.apply(json: convertingJSON, to: proxy)
        #expect(proxy.before == "前文今日は天気")
        #expect(proxy.marked == nil)
        #expect(adapter.consumeOwnTextChange(from: proxy))
        // 同じ自分の編集が textDidChange と selectionDidChange の両方に届いても自分の編集として扱う
        #expect(adapter.consumeOwnTextChange(from: proxy))

        // 入力欄のカーソルが変換中の文節の中を指すときは、その文節の番号を返す
        // 「前文」の後ろの「今日は天気」の 4 文字目 (「天」の後ろ、「気」の前) にタップした
        proxy.before = "前文今日は天"
        proxy.after = "気"
        #expect(!adapter.consumeOwnTextChange(from: proxy))
        #expect(adapter.compositionCaretOffset(from: proxy) == 4)
        #expect(adapter.clauseIndexAtCaret(from: proxy) == 1)
        proxy.before = "前文今"
        proxy.after = "日は天気"
        #expect(adapter.compositionCaretOffset(from: proxy) == 1)
        #expect(adapter.clauseIndexAtCaret(from: proxy) == 0)
        // selectedText があるときは、境界の位置でも選択している文節を選ぶ
        proxy.before = "前文今日は"
        proxy.after = "天気"
        proxy.selection = "天気"
        #expect(adapter.compositionCaretOffset(from: proxy) == 3)
        #expect(adapter.clauseIndexAtCaret(from: proxy) == 1)

        // 文節を選んだあとはカーソルを未確定文字列の末尾に戻せる
        proxy.before = "前文今日は天"
        proxy.after = "気"
        proxy.selection = nil
        adapter.restoreCompositionContext()
        adapter.moveCaretToEndOfComposition(from: proxy, offset: 4)
        #expect(proxy.before == "前文今日は天気")
        #expect(proxy.after == "")
        #expect(adapter.consumeOwnTextChange(from: proxy))

        // アプリが入力欄を空にした (Discord のメッセージ送信など) ときは、古い未確定文字列を残さない
        proxy.before = ""
        proxy.after = ""
        proxy.selection = nil
        #expect(!adapter.consumeOwnTextChange(from: proxy))
        adapter.finishComposingExternally(from: proxy)
        #expect(!adapter.isComposing)
        #expect(adapter.latestView == nil)
        #expect(adapter.candidates.isEmpty)
        #expect(adapter.consumeOwnTextChange(from: proxy))
        let facts = adapter.fieldFacts(from: proxy)
        #expect(facts.before == "")
        #expect(!facts.composing)
    }

    @Test("CoreConfig stamps SettingsVersion before Core reads a fresh iOS config")
    func coreConfigStampsSettingsVersion() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("meltype-config-version-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let schema = """
        {"properties":{"SettingsVersion":{"default":20}}}
        """
        try schema.write(to: tempDir.appendingPathComponent("config.schema.json"), atomically: true, encoding: .utf8)
        let oldConfig = """
        {"$schema":"./config.schema.json","LiveConversion":true,"UseZenzai":false}
        """
        try oldConfig.write(to: tempDir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        let config = CoreConfig(directoryURL: tempDir)
        #expect(config.zenzaiEnabled == false)
        let data = try Data(contentsOf: tempDir.appendingPathComponent("config.json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["SettingsVersion"] != nil)
        #expect(object["UseZenzai"] as? Bool == false)
    }

    @Test("CoreConfig remembers the active saved theme id")
    func activeSavedThemeIDPersistence() {
        let previous = CoreConfig.loadActiveSavedThemeID()
        defer { CoreConfig.saveActiveSavedThemeID(previous) }

        CoreConfig.saveActiveSavedThemeID("theme-active")
        #expect(CoreConfig.loadActiveSavedThemeID() == "theme-active")
        CoreConfig.saveActiveSavedThemeID(nil)
        #expect(CoreConfig.loadActiveSavedThemeID() == nil)
    }

    @Test("CoreConfig clamps keyboard height scale and computes preferred height")
    func keyboardHeightScaleAndPreferredHeight() {
        #expect(CoreConfig.clampKeyboardHeightScale(.nan) == 1.0)
        #expect(CoreConfig.clampKeyboardHeightScale(0.2) == CoreConfig.minKeyboardHeightScale)
        #expect(CoreConfig.clampKeyboardHeightScale(3.0) == CoreConfig.maxKeyboardHeightScale)
        #expect(CoreConfig.clampKeyboardHeightScale(1.15) == 1.15)

        // iPhone 縦向き (base 278)
        #expect(CoreConfig.preferredKeyboardHeight(width: 390, isPadFullWidth: false, scale: 1.0) == 278)
        #expect(CoreConfig.preferredKeyboardHeight(width: 390, isPadFullWidth: false, scale: 0.85) == 236)
        #expect(CoreConfig.preferredKeyboardHeight(width: 390, isPadFullWidth: false, scale: 1.20) == 334)

        // iPhone 横向き / ワイド表示 (base 216)
        #expect(CoreConfig.preferredKeyboardHeight(width: 844, isPadFullWidth: false, scale: 1.0) == 216)
        #expect(CoreConfig.preferredKeyboardHeight(width: 844, isPadFullWidth: false, scale: 1.25) == 270)

        // iPad フル幅 縦向き (base 368) / 横向き (base 420)
        #expect(CoreConfig.preferredKeyboardHeight(width: 768, isPadFullWidth: true, scale: 1.0) == 368)
        #expect(CoreConfig.preferredKeyboardHeight(width: 1024, isPadFullWidth: true, scale: 1.0) == 420)
        #expect(CoreConfig.preferredKeyboardHeight(width: 1024, isPadFullWidth: true, scale: 0.80) == 336)
    }

    @Test("ImeEventFactory sends field facts and key release for the Core protocol")
    func fieldFactsAndKeyReleaseJSON() throws {
        let facts = ImeFieldFacts(
            before: "前",
            after: "後",
            composing: true,
            traits: ["Password"],
            selection: "選",
            app: "app.example",
            showTypingCandidates: true
        )
        let pressed = ImeEventFactory.characterKey("a", shift: true, field: facts)
        let pressedJSON = try JSONSerialization.jsonObject(with: Data(pressed.utf8))
        let pressedObj = try #require(pressedJSON as? [String: Any])
        #expect(pressedObj["version"] as? Int == 1)
        #expect(pressedObj["type"] as? String == "KeyPressed")
        #expect(pressedObj["instance"] as? String == "ios")
        let field = try #require(pressedObj["field"] as? [String: Any])
        #expect(field["before"] as? String == "前")
        #expect(field["after"] as? String == "後")
        #expect(field["composing"] as? Bool == true)
        #expect(field["traits"] as? [String] == ["Password"])
        #expect(field["selection"] as? String == "選")
        #expect(field["app"] as? String == "app.example")
        #expect(field["showTypingCandidates"] as? Bool == true)
        let key = try #require(pressedObj["key"] as? [String: Any])
        #expect(key["ch"] as? Int == 0x61)
        #expect(key["shift"] as? Bool == true)

        let released = ImeEventFactory.keyReleased(vk: ImeEventFactory.vkBack, field: facts)
        let releasedJSON = try JSONSerialization.jsonObject(with: Data(released.utf8))
        let releasedObj = try #require(releasedJSON as? [String: Any])
        #expect(releasedObj["type"] as? String == "KeyReleased")
        let releasedKey = try #require(releasedObj["key"] as? [String: Any])
        #expect(releasedKey["vk"] as? Int == ImeEventFactory.vkBack)
        #expect(releasedKey["interrupted"] as? Bool == false)
    }

    @MainActor
    @Test("CoreInputAdapter strips the marked text from documentContextBeforeInput")
    func stripsMarkedTextFromBeforeContext() throws {
        let proxy = MockTextProxy()
        proxy.before = "前文"
        let adapter = CoreInputAdapter()
        let factsBefore = adapter.fieldFacts(from: proxy)
        #expect(factsBefore.before == "前文")
        let composingJSON = """
        {
          "version": 1,
          "state": { "languageMode": "Japanese" },
          "result": {
            "consumed": true,
            "commits": [],
            "view": { "text": "か", "converting": false, "clauses": [], "selectedClause": 0, "caretBack": 0, "candidates": null }
          }
        }
        """
        try adapter.apply(json: composingJSON, to: proxy)
        let factsComposing = adapter.fieldFacts(from: proxy)
        #expect(factsComposing.before == "前文")
        #expect(factsComposing.composing)
    }
}
