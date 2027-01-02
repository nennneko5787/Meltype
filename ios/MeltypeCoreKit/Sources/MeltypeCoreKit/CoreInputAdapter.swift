// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import Foundation

/// UITextDocumentProxy を抽象化し、macOS 上の swift test でも検証できるようにするプロトコル。
@MainActor
public protocol TextDocumentProxyControlling: AnyObject {
    var documentContextBeforeInput: String? { get }
    var documentContextAfterInput: String? { get }
    var selectedText: String? { get }
    func insertText(_ text: String)
    func deleteBackward()
    func setMarkedText(_ markedText: String, selectedRange: NSRange)
    func unmarkText()
    func adjustTextPosition(byCharacterOffset offset: Int)
}

/// 候補バーに並べる 1 件。nativeIndex は Core の CandidateClicked にそのまま渡す番号。
public struct CandidateChoice: Sendable, Equatable, Identifiable {
    public var id: Int { nativeIndex }
    public let label: String
    public let nativeIndex: Int

    public init(label: String, nativeIndex: Int) {
        self.label = label
        self.nativeIndex = nativeIndex
    }
}

/// Core の応答 (ImeOutput) を UITextDocumentProxy に反映するアダプタ。
@MainActor
public final class CoreInputAdapter {
    // 変換中はキャッシュされて XPC を再実行しないため、英文脈・複数行ブロック判定に十分な長さを読む
    private static let beforeMaxLength = 256
    private static let afterMaxLength = 64
    private static let snapshotBeforeLength = 32
    private static let snapshotAfterLength = 16

    private struct ProxySnapshot: Equatable {
        let beforeSuffix: String?
        let afterPrefix: String?
    }

    /// 現在 Marked Text として表示している未確定文字列。
    public private(set) var shownComposing: String = ""
    public var isComposing: Bool { !shownComposing.isEmpty }

    /// 直近の応答の言語モード (true = 日本語、false = 英数)。
    public private(set) var isJapanese: Bool = true

    /// 直近の変換ビュー。
    public private(set) var latestView: ImeView?

    /// 打ったローマ字 (候補バーの左に出す)。打ったキーが表示と同じ・変換していないときは空。
    public private(set) var typedKeys: String = ""

    /// 候補バーに表示する候補一覧。
    public private(set) var candidates: [CandidateChoice] = []

    /// 候補バー内の選択位置。
    public private(set) var selectedCandidateIndex: Int?

    /// 自分の編集直後に非同期で飛んでくる textDidChange を見分けるための期待スナップショット。
    private var expectedSnapshots: [ProxySnapshot] = []

    /// 直近の自分の編集が残したスナップショット。textDidChange と selectionDidChange の両方に
    /// 同じ状態が届くことがあるので、期待キューから消えたあとも同じ通知を見分ける。
    private var lastOwnSnapshot: ProxySnapshot?

    /// 変換中 (isComposing) に変わらない前後文脈を保持し、毎打鍵の XPC (documentContextBeforeInput 等) 往復を避ける。
    private var cachedBefore: String?
    private var cachedAfter: String?
    private var hasCachedContext: Bool = false

    /// 未確定の入力が始まったときの、確定済みの前後文脈。入力欄のタップなどで文脈キャッシュを
    /// 破棄したあとも、未確定文字列の中のカーソル位置を求めるのに使う。
    private var compositionBefore: String?
    private var compositionAfter: String?

    public init() {}

    public func clear() {
        shownComposing = ""
        latestView = nil
        typedKeys = ""
        candidates = []
        selectedCandidateIndex = nil
        expectedSnapshots.removeAll()
        invalidateContextCache()
    }

    /// フォーカス変更や外部からのカーソル移動時に前後文脈キャッシュを破棄する。
    /// preserveComposition なら、未確定の入力が始まったときの前後文脈は残す (変換中の文節のタップに使う)。
    public func invalidateContextCache(preserveComposition: Bool = false) {
        cachedBefore = nil
        cachedAfter = nil
        hasCachedContext = false
        lastOwnSnapshot = nil
        if !preserveComposition {
            compositionBefore = nil
            compositionAfter = nil
        }
    }

    /// 自分の編集（直接 insertText / deleteBackward 等を含む）直後の状態を記録する。
    public func recordOwnEdit(from proxy: TextDocumentProxyControlling?) {
        guard let proxy else { return }
        invalidateContextCache()
        appendExpectedSnapshot(Self.captureSnapshot(from: proxy))
    }

    private func recordOwnComposingEditLocally() {
        let combinedBefore: String?
        if let base = cachedBefore {
            combinedBefore = String((base + shownComposing).suffix(Self.snapshotBeforeLength))
        } else if !shownComposing.isEmpty {
            combinedBefore = String(shownComposing.suffix(Self.snapshotBeforeLength))
        } else {
            combinedBefore = nil
        }
        let afterPrefix = cachedAfter.map { String($0.prefix(Self.snapshotAfterLength)) }
        appendExpectedSnapshot(ProxySnapshot(beforeSuffix: combinedBefore, afterPrefix: afterPrefix))
    }

    private func appendExpectedSnapshot(_ snap: ProxySnapshot) {
        lastOwnSnapshot = snap
        if expectedSnapshots.last != snap {
            expectedSnapshots.append(snap)
            if expectedSnapshots.count > 8 {
                expectedSnapshots.removeFirst(expectedSnapshots.count - 8)
            }
        }
    }

    /// textDidChange / selectionDidChange が自分の編集による非同期通知であれば true を返す (CaretMoved を送らない)。
    /// ユーザーやアプリによる外部のカーソル移動であれば false を返し、期待キューと文脈キャッシュをクリアする。
    public func consumeOwnTextChange(from proxy: TextDocumentProxyControlling?) -> Bool {
        guard let proxy else { return false }
        let current = Self.captureSnapshot(from: proxy)
        if let idx = expectedSnapshots.firstIndex(of: current) {
            expectedSnapshots.removeFirst(idx + 1)
            return true
        }
        if current == lastOwnSnapshot { return true }
        if isComposing,
           let before = proxy.documentContextBeforeInput,
           before.hasSuffix(shownComposing),
           !expectedSnapshots.isEmpty {
            return true
        }
        expectedSnapshots.removeAll()
        invalidateContextCache(preserveComposition: true)
        return false
    }

    /// 入力欄のタップやアプリによる消去で未確定の表示が終わったとき、アダプタの未確定状態を捨てる。
    /// 入力欄には書かない。呼び出し側が必要なら先に unmarkText する。
    /// (アプリが入力欄を空にしたときは、古い未確定文字列を書き戻さない。)
    public func finishComposingExternally(from proxy: TextDocumentProxyControlling?) {
        clear()
        if let proxy {
            appendExpectedSnapshot(Self.captureSnapshot(from: proxy))
        }
    }

    /// 未確定の入力が始まったときの確定済み前後文脈をキャッシュに戻す。
    /// 入力欄のタップで文脈キャッシュを破棄したあとも、変換中の文節選択など同じ未確定入力を続けるときに使う。
    public func restoreCompositionContext() {
        guard let before = compositionBefore, let after = compositionAfter else { return }
        cachedBefore = before
        cachedAfter = after
        hasCachedContext = true
    }

    /// 入力欄のカーソルが未確定文字列 (shownComposing) の中の何文字目 (UTF-16) にあるか。
    /// 未確定文字列の外・入力欄を読めないときは null。
    public func compositionCaretOffset(from proxy: TextDocumentProxyControlling?) -> Int? {
        guard isComposing, let proxy, let rawBefore = proxy.documentContextBeforeInput else { return nil }
        return markedCaretUTF16Offset(rawBefore)
    }

    /// 変換中の表示で、offset (未確定文字列の中の UTF-16 の位置) が指す文節の番号。
    public func clauseIndex(atOffset offset: Int, selectedText: String? = nil) -> Int? {
        guard let view = latestView, view.converting, !view.clauses.isEmpty else { return nil }
        let clauses = view.clauses
        if let selectedText, !selectedText.isEmpty {
            var total = 0
            var firstMatch: Int?
            var containingMatch: Int?
            for (index, clause) in clauses.enumerated() {
                let length = clause.utf16.count
                let start = total
                let end = total + length
                total = end
                guard length > 0, clause == selectedText else { continue }
                if firstMatch == nil { firstMatch = index }
                if offset >= start && offset <= end { containingMatch = index }
            }
            if let containingMatch { return containingMatch }
            if let firstMatch { return firstMatch }
        }
        var total = 0
        for (index, clause) in clauses.enumerated() {
            let length = clause.utf16.count
            let start = total
            let end = total + length
            total = end
            guard length > 0 else { continue }
            if offset > start && offset <= end { return index }
            if offset == 0 && start == 0 { return index }
        }
        if offset >= total { return clauses.lastIndex(where: { !$0.isEmpty }) }
        return nil
    }

    /// 入力欄のカーソル (文節のタップ) が指す文節の番号。入力欄の文脈から求められないときは null。
    public func clauseIndexAtCaret(from proxy: TextDocumentProxyControlling?) -> Int? {
        guard let off = compositionCaretOffset(from: proxy) else { return nil }
        return clauseIndex(atOffset: off, selectedText: proxy?.selectedText)
    }

    /// 未確定文字列の中のカーソルを、文節のタップのあとで未確定文字列の末尾へ戻す。
    public func moveCaretToEndOfComposition(from proxy: TextDocumentProxyControlling?, offset: Int) {
        guard let proxy else { return }
        let remaining = max(0, shownComposing.utf16.count - offset)
        if remaining > 0 {
            proxy.adjustTextPosition(byCharacterOffset: remaining)
        }
        // 文脈キャッシュは呼び出し側が戻している。カーソル移動の通知は自分の編集として覚える。
        appendExpectedSnapshot(Self.captureSnapshot(from: proxy))
    }

    /// 入力欄のカーソルが未確定文字列 (shownComposing) の中の何文字目 (UTF-16) にあるか。
    private func markedCaretUTF16Offset(_ rawBefore: String) -> Int? {
        let raw = rawBefore as NSString
        let marked = shownComposing as NSString
        let rawLength = raw.length
        let markedLength = marked.length
        if rawLength >= markedLength && raw.hasSuffix(shownComposing) { return markedLength }
        if rawLength <= markedLength && marked.hasPrefix(rawBefore) { return rawLength }
        guard let before = compositionBefore ?? cachedBefore else { return nil }
        let base = before as NSString
        let baseLength = base.length
        let maxPrefix = min(markedLength, rawLength)
        for prefixLength in stride(from: maxPrefix, through: 0, by: -1) {
            if prefixLength > 0 {
                let prefix = marked.substring(with: NSRange(location: 0, length: prefixLength))
                if !raw.hasSuffix(prefix) { continue }
            }
            let remaining = rawLength - prefixLength
            let compare = min(baseLength, remaining)
            if baseLength > 0 && compare == 0 {
                if remaining == 0 && rawLength == prefixLength { return prefixLength }
                continue
            }
            if compare == 0 { return prefixLength }
            let rawPart = raw.substring(with: NSRange(location: remaining - compare, length: compare))
            let basePart = base.substring(with: NSRange(location: baseLength - compare, length: compare))
            if rawPart == basePart { return prefixLength }
        }
        return nil
    }

    private static func captureSnapshot(from proxy: TextDocumentProxyControlling) -> ProxySnapshot {
        ProxySnapshot(
            beforeSuffix: proxy.documentContextBeforeInput.map { String($0.suffix(snapshotBeforeLength)) },
            afterPrefix: proxy.documentContextAfterInput.map { String($0.prefix(snapshotAfterLength)) }
        )
    }

    /// 次のイベントで Core に渡す入力欄の事実 (ImeFieldFacts) を組み立てる。
    public func fieldFacts(
        from proxy: TextDocumentProxyControlling?,
        traits: [String] = [],
        app: String? = nil,
        readable: Bool = true
    ) -> ImeFieldFacts {
        guard readable, let proxy else {
            return ImeFieldFacts(
                before: nil,
                after: nil,
                composing: isComposing,
                traits: traits,
                selection: nil,
                app: app
            )
        }

        if isComposing && hasCachedContext {
            return ImeFieldFacts(
                before: cachedBefore,
                after: cachedAfter,
                composing: true,
                traits: traits,
                selection: nil,
                app: app
            )
        }

        let before: String?
        if let rawBefore = proxy.documentContextBeforeInput {
            if isComposing && rawBefore.hasSuffix(shownComposing) {
                // Substring のまま末尾を削ってから suffix を取ることで長文全体のコピーを避ける
                let stripped = rawBefore.dropLast(shownComposing.count)
                before = String(stripped.suffix(Self.beforeMaxLength))
            } else {
                before = String(rawBefore.suffix(Self.beforeMaxLength))
            }
        } else {
            before = nil
        }

        let after = proxy.documentContextAfterInput.map { String($0.prefix(Self.afterMaxLength)) }
        cachedBefore = before
        cachedAfter = after
        hasCachedContext = true
        compositionBefore = before
        compositionAfter = after

        let selection: String?
        if !isComposing, let sel = proxy.selectedText, !sel.isEmpty {
            selection = sel
        } else {
            selection = nil
        }

        return ImeFieldFacts(
            before: before,
            after: after,
            composing: isComposing,
            traits: traits,
            selection: selection,
            app: app
        )
    }

    /// Core からの JSON 応答を完全にパースしてから proxy に適用する。壊れた JSON では入力欄を触らない。
    @discardableResult
    public func apply(json: String?, to proxy: TextDocumentProxyControlling?) throws -> Bool {
        guard let json else { return false }
        let output = try ImeEventFactory.parse(json)
        return apply(output: output, to: proxy)
    }

    @discardableResult
    public func apply(output: ImeOutput, to proxy: TextDocumentProxyControlling?) -> Bool {
        let result = output.result
        let viewText = result.view?.text ?? ""
        let newComposing = result.view != nil ? viewText : ""
        let commitsText = result.commits.reduce(into: "") { $0 += $1.text }
        let newDocumentText = commitsText + newComposing
        if let proxy {
            let oldText = shownComposing
            var changed = false
            if oldText != newDocumentText {
                // 未確定文字列も通常の文字として入力欄に入れる (iOS の marked text はタップすると
                // 入力欄から消え、カーソルや選択の変化も通知されないため)。
                let oldChars = Array(oldText)
                let newChars = Array(newDocumentText)
                var prefix = 0
                while prefix < oldChars.count && prefix < newChars.count && oldChars[prefix] == newChars[prefix] {
                    prefix += 1
                }
                let deleteCount = oldChars.count - prefix
                if deleteCount > 0 {
                    for _ in 0..<deleteCount { proxy.deleteBackward() }
                    changed = true
                }
                if prefix < newChars.count {
                    proxy.insertText(String(newChars[prefix...]))
                    changed = true
                }
            }
            let caretBack = result.commits.reduce(0) { $0 + max(0, $1.moveCaretBack) }
            if caretBack > 0 {
                proxy.adjustTextPosition(byCharacterOffset: -caretBack)
                changed = true
            }
            if !commitsText.isEmpty && hasCachedContext {
                // 一部の文節だけを確定したときは、確定した文字が文脈の前に入る
                if let base = cachedBefore {
                    let updated = String((base + commitsText).suffix(Self.beforeMaxLength))
                    cachedBefore = updated
                    compositionBefore = updated
                }
            }
            shownComposing = newComposing
            if changed {
                // 文脈キャッシュがあるときは XPC を呼ばずに期待スナップショットを作る
                if hasCachedContext && caretBack == 0 && (result.commits.isEmpty || cachedBefore != nil) {
                    recordOwnComposingEditLocally()
                } else {
                    recordOwnEdit(from: proxy)
                }
            }
        } else {
            shownComposing = newComposing
        }

        latestView = (result.view?.text.isEmpty == false) ? result.view : nil
        typedKeys = latestView?.typedKeys ?? ""
        isJapanese = (output.state.languageMode == .japanese)
        refreshCandidates()
        return result.consumed
    }

    private func refreshCandidates() {
        guard let view = latestView, !view.text.isEmpty, let list = view.candidates else {
            candidates = []
            selectedCandidateIndex = nil
            return
        }
        var built: [CandidateChoice] = []
        built.reserveCapacity(list.items.count)
        for (index, item) in list.items.enumerated() {
            if !item.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                built.append(CandidateChoice(label: item, nativeIndex: index))
            }
        }
        candidates = built
        selectedCandidateIndex = built.firstIndex(where: { $0.nativeIndex == list.selected })
    }
}
