// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import Foundation

/// 打鍵数の保存ファイル (keycount.json) のうち、画面に出す合計とキーごとの回数。
public struct KeyCountSnapshot: Equatable, Sendable {
    public var total: Int64
    /// キーの名前ごとの回数。キーの名前は Core の KeyCounter が決める (A・Enter・BackSpace など)。
    public var keys: [String: Int64]

    public init(total: Int64, keys: [String: Int64]) {
        self.total = total
        self.keys = keys
    }
}

/// 打鍵数 (keycount.json) を読み、キーボードのキー (KeySpec) に当たる回数を引く。
public enum KeyCountLog {
    public static let fileName = "keycount.json"

    /// データフォルダーの keycount.json を読む。ファイルが無い・読めないときは nil。
    public static func load(directory: URL) -> KeyCountSnapshot? {
        let url = directory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let total = (object["Total"] as? NSNumber)?.int64Value
            ?? (object["total"] as? NSNumber)?.int64Value
            ?? 0
        var keys: [String: Int64] = [:]
        if let raw = object["Keys"] as? [String: Any] ?? object["keys"] as? [String: Any] {
            for (name, value) in raw {
                if let number = value as? NSNumber {
                    keys[name] = number.int64Value
                }
            }
        }
        return KeyCountSnapshot(total: total, keys: keys)
    }

    /// キー (KeySpec) の打鍵数。Core の KeyCounter が返す名前に合わせる。
    public static func count(for key: KeySpec, in keys: [String: Int64]) -> Int64 {
        switch key.action {
        case .space:
            return keys[" "] ?? keys["Space"] ?? 0
        case .delete:
            return keys["BackSpace"] ?? keys["Backspace"] ?? keys["Delete"] ?? 0
        case .enter:
            return keys["Enter"] ?? 0
        case .romaji(let ch):
            return count(forCharacter: String(ch), in: keys)
        case .text(let text):
            if text == " " {
                return keys[" "] ?? keys["Space"] ?? 0
            }
            if text == "\t" {
                return keys["\t"] ?? keys["Tab"] ?? 0
            }
            // 1 回のキーで複数の文字が入るキー (^^ など) は、押したキーごとの回数にならない
            return text.count == 1 ? count(forCharacter: text, in: keys) : 0
        case .shift, .switchLayout, .backToLetters, .toggleLanguage, .emoji, .nextInputMode, .dismissKeyboard:
            return 0
        }
    }

    private static func count(forCharacter character: String, in keys: [String: Int64]) -> Int64 {
        let upper = character.uppercased()
        if let exact = keys[upper] { return exact }
        if let exact = keys[character] { return exact }
        // 取り込んだデータなどで大文字・小文字が混ざっていても引けるようにする。
        return keys.first(where: { $0.key.uppercased() == upper })?.value ?? 0
    }
}
