// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import CMeltypeBridge
import Foundation

/// iOS の辞書 (UILexicon: よく使う項目の置換・連絡先の名前・共通の語) の 1 語。
public struct SupplementaryLexiconEntry: Codable, Sendable, Equatable {
    /// 利用者が打つ語。
    public let input: String
    /// 候補に出す語。
    public let text: String

    public init(input: String, text: String) {
        self.input = input
        self.text = text
    }
}

private struct SupplementaryLexiconPayload: Codable {
    let entries: [SupplementaryLexiconEntry]
}

extension MeltypeCoreSession {
    /// iOS の辞書 (UILexicon) の語を Core に渡し、変換候補に足す。今の入力の後に届く辞書は、次に打つときから候補に出る。
    public static func setSupplementaryLexicon(_ entries: [SupplementaryLexiconEntry]) {
        guard let data = try? JSONEncoder().encode(SupplementaryLexiconPayload(entries: entries)),
              let json = String(data: data, encoding: .utf8) else { return }
        json.withCString { cStr in
            let bytes = UnsafeRawPointer(cStr).assumingMemoryBound(to: UInt8.self)
            cmeltype_set_supplementary_lexicon(bytes)
        }
    }
}
