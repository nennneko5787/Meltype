// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import Foundation

public enum LayoutId: String, Sendable, Equatable, CaseIterable {
    case romaji
    case qwerty
    case symbols
    case symbols2

    public var isEnglish: Bool { self == .qwerty }
}

public enum KeyAction: Sendable, Equatable {
    case romaji(Character)
    case text(String)
    case shift
    case delete
    case space
    case enter
    case switchLayout(LayoutId)
    case backToLetters
    case toggleLanguage
    case emoji
    case nextInputMode // iOS 地球儀キー (advanceToNextInputMode)
    case dismissKeyboard // iPad 用キーボード収納キー (dismissKeyboard)
}

public struct KeySpec: Sendable, Equatable, Identifiable {
    public let id: String
    public let action: KeyAction
    public let label: String
    /// iPad 純正キーボード風のキー上部サブラベル (下フリックで入力)。
    public let secondaryLabel: String?
    public let accessibilityLabel: String
    public let widthWeight: Double

    public init(
        id: String,
        action: KeyAction,
        label: String,
        secondaryLabel: String? = nil,
        accessibilityLabel: String? = nil,
        widthWeight: Double = 1.0
    ) {
        self.id = id
        self.action = action
        self.label = label
        self.secondaryLabel = secondaryLabel
        self.accessibilityLabel = accessibilityLabel ?? label
        self.widthWeight = widthWeight
    }

    /// 英数字のキーか。テーマの「キー」と「英数字以外のキー」の色を分けるのに使う。
    public var isAlphanumeric: Bool {
        switch action {
        case .romaji:
            return true
        case .text(let text):
            return !text.isEmpty && text.allSatisfy { $0.isLetter || $0.isNumber }
        default:
            return false
        }
    }
}

public struct KeyRowSpec: Sendable, Equatable {
    public let leadingIndentWeight: Double
    public let trailingIndentWeight: Double
    public let keys: [KeySpec]

    public init(leadingIndentWeight: Double = 0.0, trailingIndentWeight: Double = 0.0, keys: [KeySpec]) {
        self.leadingIndentWeight = leadingIndentWeight
        self.trailingIndentWeight = trailingIndentWeight
        self.keys = keys
    }
}

public struct KeyboardLayoutSpec: Sendable, Equatable {
    public let id: LayoutId
    public let rowSpecs: [KeyRowSpec]
    public let isPadStyle: Bool

    public var rows: [[KeySpec]] { rowSpecs.map(\.keys) }

    public init(id: LayoutId, rows: [[KeySpec]], isPadStyle: Bool = false) {
        self.id = id
        self.rowSpecs = rows.map { KeyRowSpec(keys: $0) }
        self.isPadStyle = isPadStyle
    }

    public init(id: LayoutId, rowSpecs: [KeyRowSpec], isPadStyle: Bool = false) {
        self.id = id
        self.rowSpecs = rowSpecs
        self.isPadStyle = isPadStyle
    }
}

/// Shift キーの状態 (通常・1文字のみ大文字・CapsLock)。
public enum ShiftMode: Sendable, Equatable {
    case off
    case oneShot
    case capsLock

    public var isUppercase: Bool { self != .off }

    public mutating func tap(isDoubleTap: Bool) {
        if isDoubleTap {
            self = .capsLock
            return
        }
        switch self {
        case .off:
            self = .oneShot
        case .oneShot, .capsLock:
            self = .off
        }
    }

    public mutating func consumeAfterCharacter() {
        if self == .oneShot {
            self = .off
        }
    }
}

/// キーボード配列定義 (iPhone コンパクト配列 / iPad 配列)。
/// 英数字のキーは固定で、シフト・記号ページ切り替え・文字/記号切り替えなどのキーは
/// テーマの配列ごとの設定 (ThemeKeyboardLayout) の位置と表示に従って差し込む。
public enum KeyLayouts {
    public static func layout(
        for id: LayoutId,
        needsGlobeKey: Bool,
        originLetterLayout: LayoutId = .romaji,
        enterLabel: String? = nil,
        includeDismissKey: Bool = false,
        layoutConfig: ThemeKeyboardLayout = .default
    ) -> KeyboardLayoutSpec {
        let isPad = includeDismissKey
        let enter = enterLabel ?? (id == .qwerty ? "return" : ReturnKeyLabel.newline.rawValue)
        let baseRows = baseRows(
            for: id,
            isPad: isPad,
            origin: originLetterLayout
        )
        var rowSpecs: [KeyRowSpec] = []
        rowSpecs.reserveCapacity(4)

        for rowIndex in 0..<4 {
            let base = baseRows[rowIndex]
            var leading: [(order: Int, keyIndex: Int, spec: KeySpec)] = []
            var trailing: [(order: Int, keyIndex: Int, spec: KeySpec)] = []
            for (keyIndex, key) in ThemeConfigurableKey.allCases.enumerated() {
                let config = layoutConfig[key]
                guard config.isEnabled, config.clampedRow == rowIndex else { continue }
                guard let spec = spec(
                    for: key,
                    id: id,
                    needsGlobeKey: needsGlobeKey,
                    origin: originLetterLayout,
                    enterLabel: enter,
                    isPad: isPad
                ) else { continue }
                if config.align == .leading {
                    leading.append((config.order, keyIndex, spec))
                } else {
                    trailing.append((config.order, keyIndex, spec))
                }
            }
            leading.sort { $0.order != $1.order ? $0.order < $1.order : $0.keyIndex < $1.keyIndex }
            trailing.sort { $0.order != $1.order ? $0.order < $1.order : $0.keyIndex < $1.keyIndex }

            var keys = leading.map(\.spec) + base.keys + trailing.map(\.spec)
            if isPad, rowIndex == 3 {
                keys.append(KeySpec(id: "dismiss", action: .dismissKeyboard, label: "⌨", accessibilityLabel: "キーボードを閉じる", widthWeight: 1.35))
            }
            rowSpecs.append(KeyRowSpec(
                leadingIndentWeight: base.leadingIndentWeight,
                trailingIndentWeight: base.trailingIndentWeight,
                keys: keys
            ))
        }

        return KeyboardLayoutSpec(id: id, rowSpecs: rowSpecs, isPadStyle: isPad)
    }

    public static func backLabel(for target: LayoutId) -> String {
        target.isEnglish ? "abc" : "あa"
    }

    public static func romaji(needsGlobeKey: Bool, enterLabel: String = "改行", layoutConfig: ThemeKeyboardLayout = .default) -> KeyboardLayoutSpec {
        layout(for: .romaji, needsGlobeKey: needsGlobeKey, enterLabel: enterLabel, layoutConfig: layoutConfig)
    }

    public static func qwerty(needsGlobeKey: Bool, enterLabel: String = "return", layoutConfig: ThemeKeyboardLayout = .default) -> KeyboardLayoutSpec {
        layout(for: .qwerty, needsGlobeKey: needsGlobeKey, enterLabel: enterLabel, layoutConfig: layoutConfig)
    }

    public static func symbols(needsGlobeKey: Bool, origin: LayoutId, enterLabel: String = "改行", layoutConfig: ThemeKeyboardLayout = .default) -> KeyboardLayoutSpec {
        layout(for: .symbols, needsGlobeKey: needsGlobeKey, originLetterLayout: origin, enterLabel: enterLabel, layoutConfig: layoutConfig)
    }

    public static func symbols2(needsGlobeKey: Bool, origin: LayoutId, enterLabel: String = "改行", layoutConfig: ThemeKeyboardLayout = .default) -> KeyboardLayoutSpec {
        layout(for: .symbols2, needsGlobeKey: needsGlobeKey, originLetterLayout: origin, enterLabel: enterLabel, layoutConfig: layoutConfig)
    }

    // MARK: - 英数字のキー (固定)

    private struct BaseRow {
        let keys: [KeySpec]
        let leadingIndentWeight: Double
        let trailingIndentWeight: Double

        init(_ keys: [KeySpec], leadingIndentWeight: Double = 0, trailingIndentWeight: Double = 0) {
            self.keys = keys
            self.leadingIndentWeight = leadingIndentWeight
            self.trailingIndentWeight = trailingIndentWeight
        }
    }

    private static func baseRows(
        for id: LayoutId,
        isPad: Bool,
        origin: LayoutId
    ) -> [BaseRow] {
        let space = KeySpec(
            id: "space",
            action: .space,
            label: spaceLabel(for: id, origin: origin, isPad: isPad),
            accessibilityLabel: "空白",
            widthWeight: isPad ? 6.7 : 3.85
        )
        let tab = KeySpec(id: "tab", action: .text("\t"), label: "⇥", accessibilityLabel: "タブ", widthWeight: 1.2)

        switch id {
        case .romaji:
            let row0 = (isPad ? [tab] : []) + romajiLetters("qwertyuiop", row: 0, isPad: isPad)
            let row1 = romajiLetters("asdfghjkl", row: 1, isPad: isPad) + [
                KeySpec(id: "prolonged", action: .romaji("-"), label: "ー", accessibilityLabel: "長音"),
            ]
            let row2 = romajiLetters("zxcvbnm", row: 2, isPad: isPad)
            return [BaseRow(row0), BaseRow(row1), BaseRow(row2), BaseRow([space])]

        case .qwerty:
            let row0 = (isPad ? [tab] : []) + textKeys("qwertyuiop", row: 0, isPad: isPad)
            let row1 = textKeys("asdfghjkl", row: 1, isPad: isPad)
            let row2 = textKeys("zxcvbnm", row: 2, isPad: isPad)
            return [
                BaseRow(row0),
                BaseRow(row1, leadingIndentWeight: isPad ? 0 : 0.5, trailingIndentWeight: isPad ? 0 : 0.5),
                BaseRow(row2),
                BaseRow([space]),
            ]

        case .symbols:
            let row2 = [
                KeySpec(id: "s_period", action: .text("。"), label: "。", widthWeight: 1.3),
                KeySpec(id: "s_comma", action: .text("、"), label: "、", widthWeight: 1.3),
                KeySpec(id: "s_q", action: .text("?"), label: "?", widthWeight: 1.3),
                KeySpec(id: "s_ex", action: .text("!"), label: "!", widthWeight: 1.3),
                KeySpec(id: "s_kaomoji", action: .text("^^"), label: "^^", widthWeight: 1.5),
            ]
            return [
                BaseRow((isPad ? [tab] : []) + textKeys("1234567890", row: 0)),
                BaseRow(textKeys("-/:@()「」¥&", row: 1)),
                BaseRow(row2),
                BaseRow([space]),
            ]

        case .symbols2:
            let row2 = [
                KeySpec(id: "s2_period", action: .text("."), label: ".", widthWeight: 1.3),
                KeySpec(id: "s2_comma", action: .text(","), label: ",", widthWeight: 1.3),
                KeySpec(id: "s2_q", action: .text("?"), label: "?", widthWeight: 1.3),
                KeySpec(id: "s2_ex", action: .text("!"), label: "!", widthWeight: 1.3),
                KeySpec(id: "s2_dot", action: .text("•"), label: "•", widthWeight: 1.5),
            ]
            return [
                BaseRow((isPad ? [tab] : []) + textKeys("[]{}#%^*+=", row: 0)),
                BaseRow(textKeys("_\\;|<>\"'$€", row: 1)),
                BaseRow(row2),
                BaseRow([space]),
            ]
        }
    }

    private static let romajiPadSecondaries: [Character: String] = [
        "q": "1", "w": "2", "e": "3", "r": "4", "t": "5", "y": "6", "u": "7", "i": "8", "o": "9", "p": "0",
        "a": "@", "s": "#", "d": "¥", "f": "-", "g": "*", "h": "(", "j": ")", "k": "「", "l": "」",
        "z": "^^", "x": "%", "c": "~", "v": "…", "b": "/", "n": ";", "m": ":",
    ]

    private static let qwertyPadSecondaries: [Character: String] = [
        "q": "1", "w": "2", "e": "3", "r": "4", "t": "5", "y": "6", "u": "7", "i": "8", "o": "9", "p": "0",
        "a": "@", "s": "#", "d": "$", "f": "&", "g": "*", "h": "(", "j": ")", "k": "'", "l": "\"",
        "z": "%", "x": "-", "c": "+", "v": "=", "b": "/", "n": ";", "m": ":",
    ]

    private static func romajiLetters(_ chars: String, row: Int, isPad: Bool = false) -> [KeySpec] {
        chars.enumerated().map { idx, ch in
            let s = String(ch)
            return KeySpec(
                id: "r\(row)_\(idx)_\(s)",
                action: .romaji(ch),
                label: s,
                secondaryLabel: isPad ? romajiPadSecondaries[ch] : nil
            )
        }
    }

    private static func textKeys(_ chars: String, row: Int, isPad: Bool = false) -> [KeySpec] {
        chars.enumerated().map { idx, ch in
            let s = String(ch)
            return KeySpec(
                id: "t\(row)_\(idx)_\(s)",
                action: .text(s),
                label: s,
                secondaryLabel: isPad ? qwertyPadSecondaries[ch] : nil
            )
        }
    }

    private static func spaceLabel(for id: LayoutId, origin: LayoutId, isPad: Bool) -> String {
        let japanese = id != .qwerty && !(id == .symbols2 && origin.isEnglish)
        if isPad {
            return japanese ? "あ" : "A"
        }
        return japanese ? "空白" : "space"
    }

    // MARK: - テーマで位置と表示を変えられるキー

    private static func spec(
        for key: ThemeConfigurableKey,
        id: LayoutId,
        needsGlobeKey: Bool,
        origin: LayoutId,
        enterLabel: String,
        isPad: Bool
    ) -> KeySpec? {
        switch key {
        case .language:
            let letter: LayoutId = (id == .romaji || id == .qwerty) ? id : origin
            return KeySpec(
                id: "lang",
                action: .toggleLanguage,
                label: letter.isEnglish ? "あa" : "abc",
                accessibilityLabel: "かな・英字切り替え",
                widthWeight: 1.15
            )
        case .symbols:
            if id == .romaji || id == .qwerty {
                return KeySpec(
                    id: "sym",
                    action: .switchLayout(.symbols),
                    label: isPad ? ".?123" : "123",
                    accessibilityLabel: "数字と記号",
                    widthWeight: isPad ? 1.2 : 1.25
                )
            }
            return KeySpec(
                id: "back",
                action: .backToLetters,
                label: backLabel(for: origin),
                accessibilityLabel: "文字配列に戻る",
                widthWeight: isPad ? 1.2 : 1.25
            )
        case .globe:
            guard needsGlobeKey else { return nil }
            return KeySpec(
                id: "globe",
                action: .nextInputMode,
                label: "🌐",
                accessibilityLabel: "次のキーボード",
                widthWeight: 1.0
            )
        case .comma:
            let text = punctuation(for: id).comma
            return KeySpec(id: "comma", action: .text(text), label: text, accessibilityLabel: text == "," ? "カンマ" : "読点", widthWeight: 0.9)
        case .period:
            let text = punctuation(for: id).period
            return KeySpec(id: "period", action: .text(text), label: text, accessibilityLabel: text == "." ? "ピリオド" : "句点", widthWeight: 0.9)
        case .enter:
            return KeySpec(id: "enter", action: .enter, label: enterLabel, accessibilityLabel: enterLabel, widthWeight: 1.9)
        case .delete:
            return KeySpec(id: "del", action: .delete, label: "⌫", accessibilityLabel: "削除", widthWeight: isPad ? 1.3 : 1.65)
        case .emoji:
            return KeySpec(id: "emoji", action: .emoji, label: "😊", accessibilityLabel: "絵文字", widthWeight: 1.0)
        case .shift:
            guard key.isAvailable(in: id) else { return nil }
            return KeySpec(
                id: "shift",
                action: .shift,
                label: "⇧",
                accessibilityLabel: "シフト",
                widthWeight: isPad ? 2.1 : 1.35
            )
        case .symbolPage1:
            guard key.isAvailable(in: id) else { return nil }
            return KeySpec(id: "sym1", action: .switchLayout(.symbols), label: "123", accessibilityLabel: "記号1ページ", widthWeight: 1.5)
        case .symbolPage2:
            guard key.isAvailable(in: id) else { return nil }
            return KeySpec(id: "sym2", action: .switchLayout(.symbols2), label: "#+=", accessibilityLabel: "記号2ページ", widthWeight: 1.5)
        }
    }

    private static func punctuation(for id: LayoutId) -> (comma: String, period: String) {
        switch id {
        case .romaji, .symbols:
            return ("、", "。")
        case .qwerty, .symbols2:
            return (",", ".")
        }
    }
}
