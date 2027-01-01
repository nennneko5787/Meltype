// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import Foundation

struct EmojiCategory: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let unicodeGroup: String?
    let tabEmoji: String?

    static let all: [EmojiCategory] = [
        EmojiCategory(id: "recents", title: "最近使ったもの", unicodeGroup: nil, tabEmoji: "🕘"),
        EmojiCategory(id: "smileys", title: "顔と気持ち", unicodeGroup: "Smileys & Emotion", tabEmoji: "😀"),
        EmojiCategory(id: "people", title: "人", unicodeGroup: "People & Body", tabEmoji: "🧑"),
        EmojiCategory(id: "animals", title: "動物と自然", unicodeGroup: "Animals & Nature", tabEmoji: "🐶"),
        EmojiCategory(id: "food", title: "食べ物", unicodeGroup: "Food & Drink", tabEmoji: "🍎"),
        EmojiCategory(id: "activities", title: "活動", unicodeGroup: "Activities", tabEmoji: "⚽"),
        EmojiCategory(id: "travel", title: "旅行と場所", unicodeGroup: "Travel & Places", tabEmoji: "🚗"),
        EmojiCategory(id: "objects", title: "物", unicodeGroup: "Objects", tabEmoji: "💡"),
        EmojiCategory(id: "symbols", title: "記号", unicodeGroup: "Symbols", tabEmoji: "🔣"),
        EmojiCategory(id: "flags", title: "旗", unicodeGroup: "Flags", tabEmoji: "🏁"),
    ]
}

/// iOS の絵文字の一覧 (emoji.txt。Unicode Emoji の fully-qualified を全件、グループごとに読む)。
enum EmojiCatalog {
    private final class BundleToken {}

    static let byGroup: [String: [String]] = load()

    static func emojis(for category: EmojiCategory, recents: [String]) -> [String] {
        if let group = category.unicodeGroup {
            return byGroup[group] ?? []
        }
        return recents
    }

    private static func load() -> [String: [String]] {
        let bundle = Bundle(for: BundleToken.self)
        guard let url = bundle.url(forResource: "emoji", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return [:]
        }
        var result: [String: [String]] = [:]
        var currentGroup: String?
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("@") {
                currentGroup = String(line.dropFirst())
                if result[currentGroup!] == nil { result[currentGroup!] = [] }
                continue
            }
            guard let group = currentGroup else { continue }
            let emojis = line.split(separator: " ").map(String.init)
            result[group, default: []].append(contentsOf: emojis)
        }
        return result
    }
}
