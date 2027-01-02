// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import MeltypeCoreKit
import MeltypeKeyboardUI
import SwiftUI
import UIKit

@MainActor
private final class UITextDocumentProxyWrapper: TextDocumentProxyControlling {
    weak var controller: UIInputViewController?

    init(controller: UIInputViewController) {
        self.controller = controller
    }

    var documentContextBeforeInput: String? {
        controller?.textDocumentProxy.documentContextBeforeInput
    }

    var documentContextAfterInput: String? {
        controller?.textDocumentProxy.documentContextAfterInput
    }

    var selectedText: String? {
        controller?.textDocumentProxy.selectedText
    }

    func insertText(_ text: String) {
        controller?.textDocumentProxy.insertText(text)
    }

    func deleteBackward() {
        controller?.textDocumentProxy.deleteBackward()
    }

    func setMarkedText(_ markedText: String, selectedRange: NSRange) {
        controller?.textDocumentProxy.setMarkedText(markedText, selectedRange: selectedRange)
    }

    func unmarkText() {
        controller?.textDocumentProxy.unmarkText()
    }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        controller?.textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
    }
}

/// 候補バー専用の状態。候補更新時にキーボード本体の 35 キーを再描画させないために分離する。
@MainActor
final class CandidateBarState: ObservableObject {
    @Published var candidates: [CandidateChoice] = []
    @Published var selectedIndex: Int?
    @Published var typedKeys: String = ""
    @Published var isJapaneseMode: Bool = true
}

/// キーボード配列・表示モードの状態。レイアウトや Shift が変わったときだけ更新する。
@MainActor
final class KeyboardPresentationModel: ObservableObject {
    @Published var currentLayout: LayoutId = .romaji
    @Published var originLetterLayout: LayoutId = .romaji
    @Published var shiftMode: ShiftMode = .off
    @Published var showingEmoji: Bool = false
    @Published var showingExpandedCandidates: Bool = false
    @Published var needsGlobeKey: Bool = true
    @Published var showDismissKey: Bool = false
    @Published var coreError: Bool = false
    @Published var recentEmojis: [String] = []
    @Published var enterLabel: String = ReturnKeyLabel.newline.rawValue
    @Published var theme = KeyboardTheme()
    @Published var backgroundImage: UIImage?
    /// 空白キーの長押し操作に入るまでの時間と左右ドラッグの 1 ステップ幅 (設定で変える)。
    @Published var spaceLongPressMs: Int64 = SpaceGestureTracker.longPressMs
    @Published var spaceSlideStepPoints: Double = SpaceGestureTracker.defaultStepPoints

    let candidateBar = CandidateBarState()

    weak var hostController: KeyboardViewController?
    private let adapter = CoreInputAdapter()
    private var session: MeltypeCoreSession?
    private var proxyWrapper: UITextDocumentProxyWrapper?
    private var fieldPolicy = FieldPolicy(traits: [], startsOnSymbols: false)
    private var lastShiftTapTime: TimeInterval = 0
    private var feedbackGenerator: UIImpactFeedbackGenerator?
    private var longPressFeedbackGenerator: UIImpactFeedbackGenerator?
    private var spaceStepFeedbackGenerator: UIImpactFeedbackGenerator?
    private var cachedHapticsEnabled: Bool = true
    private var cachedHasFullAccess: Bool = false
    private var cachedReturnKeyLabel: String = ReturnKeyLabel.newline.rawValue

    private static let recentEmojiDefaultsKey = "ios.recentEmojis"

    func attach(to controller: KeyboardViewController) {
        self.hostController = controller
        self.proxyWrapper = UITextDocumentProxyWrapper(controller: controller)
        self.needsGlobeKey = controller.needsInputModeSwitchKey
        adapter.clear()
        candidateBar.candidates = []
        candidateBar.selectedIndex = nil
        candidateBar.typedKeys = ""

        let hasFullAccess = controller.hasFullAccess
        self.cachedHasFullAccess = hasFullAccess
        self.cachedHapticsEnabled = CoreConfig.hapticsEnabled
        let dataDir = CoreConfig.resolveDataDirectory(hasFullAccess: hasFullAccess)
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)

        let dictionaryDir = Bundle(for: KeyboardViewController.self).resourceURL ?? Bundle.main.resourceURL
        // 端末内 Zenzai の設定を読み、Core の設定より先に既定 (OFF) を書いておく。
        // 有効なら、Core の ZenzaiConverter が使うローカルサーバーの URL を環境変数に入れる。
        let config = CoreConfig(directoryURL: dataDir)
        let zenzaiRequested = config.zenzaiEnabled
        ZenzaiInProcess.configure(
            enabled: zenzaiRequested,
            hasFullAccess: hasFullAccess,
            dataDirectoryURL: dataDir,
            resourcesURL: dictionaryDir
        )
        let ok = MeltypeCoreSession.initializeProcessIfNeeded(
            dataDirectoryURL: dataDir,
            dictionaryDirectoryURL: dictionaryDir
        )
        if ok {
            let created = MeltypeCoreSession()
            if created.isAvailable {
                self.session = created
                self.coreError = false
                MeltypeCoreSession.setConversionReadyHandler { [weak self] in
                    Task { @MainActor in
                        self?.handleConversionReady()
                    }
                }
            } else {
                self.coreError = true
            }
        } else {
            self.coreError = true
        }
        loadRecentEmojis()
        reloadTheme()
        reloadInteractionSettings()
        refreshFieldTraitsAndFocus(entered: true)
    }

    /// 空白キーの長押し時間と左右ドラッグの感度を読み直す。アプリで変えた設定は、次にキーボードを出すときに反映される。
    func reloadInteractionSettings() {
        let nextLongPressMs = CoreConfig.spaceLongPressMs
        if spaceLongPressMs != nextLongPressMs {
            spaceLongPressMs = nextLongPressMs
        }
        let nextStepPoints = SpaceGestureTracker.stepPoints(forSensitivity: CoreConfig.spaceSlideSensitivity)
        if abs(spaceSlideStepPoints - nextStepPoints) > 0.0001 {
            spaceSlideStepPoints = nextStepPoints
        }
    }

    /// テーマと背景画像を読み直す。アプリで変えた設定は、次にキーボードを出すときに反映される。
    func reloadTheme() {
        let nextTheme = CoreConfig.loadTheme()
        theme = nextTheme
        let hasFullAccess = hostController?.hasFullAccess ?? cachedHasFullAccess
        if let fileName = nextTheme.backgroundImageFileName, !fileName.isEmpty {
            let url = CoreConfig.themeBackgroundImageURL(fileName: fileName, hasFullAccess: hasFullAccess)
            backgroundImage = UIImage(contentsOfFile: url.path).flatMap {
                nextTheme.backgroundImageCrop.croppedImage(from: $0)
            }
        } else {
            backgroundImage = nil
        }
    }

    func refreshFieldTraitsAndFocus(entered: Bool) {
        guard let controller = hostController else { return }

        // 自分の setMarkedText / insertText / deleteBackward 直後に非同期で飛ぶ textDidChange を無視する
        if !entered && adapter.consumeOwnTextChange(from: proxyWrapper) {
            return
        }

        if entered {
            cachedHasFullAccess = controller.hasFullAccess
            cachedHapticsEnabled = CoreConfig.hapticsEnabled
            adapter.invalidateContextCache()
        }

        let nextGlobe = controller.needsInputModeSwitchKey
        if needsGlobeKey != nextGlobe {
            needsGlobeKey = nextGlobe
        }
        let proxy = controller.textDocumentProxy
        let kind = Self.mapKeyboardType(proxy.keyboardType ?? .default)
        let mappedReturn = Self.mapReturnKeyType(proxy.returnKeyType ?? .default)
        cachedReturnKeyLabel = mappedReturn.rawValue
        let nextEnterLabel = adapter.isComposing ? "確定" : cachedReturnKeyLabel
        if enterLabel != nextEnterLabel {
            enterLabel = nextEnterLabel
        }
        let newPolicy = FieldPolicy.evaluate(
            isSecureTextEntry: proxy.isSecureTextEntry ?? false,
            keyboardKind: kind
        )
        fieldPolicy = newPolicy

        if newPolicy.startsOnSymbols {
            if currentLayout != .symbols { currentLayout = .symbols }
        } else if newPolicy.isPassthrough {
            if currentLayout != .qwerty { currentLayout = .qwerty }
            originLetterLayout = .qwerty
        } else if entered && newPolicy.startsInAlphanumeric {
            if currentLayout != .qwerty { currentLayout = .qwerty }
            originLetterLayout = .qwerty
        } else if entered && (currentLayout == .symbols || currentLayout == .symbols2) {
            currentLayout = originLetterLayout
        }

        if !entered && adapter.isComposing {
            handleExternalComposingChange()
            let nextEnter = adapter.isComposing ? "確定" : cachedReturnKeyLabel
            if enterLabel != nextEnter {
                enterLabel = nextEnter
            }
            applyAutoCapitalizationIfNeeded()
            return
        }

        guard let session else {
            applyAutoCapitalizationIfNeeded()
            return
        }
        let facts = currentFacts()
        let event = entered
            ? ImeEventFactory.focusEntered(field: facts)
            : ImeEventFactory.caretMoved(field: facts)
        sendToCore(session: session, eventJSON: event)
        if entered && newPolicy.startsInAlphanumeric && !newPolicy.isPassthrough && adapter.isJapanese {
            let alphaEvent = ImeEventFactory.alphanumericModeSelected(field: currentFacts())
            sendToCore(session: session, eventJSON: alphaEvent)
        }
        applyAutoCapitalizationIfNeeded()
    }

    /// 入力欄のタップ・選択の移動・アプリによる消去で、未確定の表示が外から変わったとき。
    /// 未確定文字列の中なら、タップした位置の文節を選ぶ (変換していなければ文節選択に入る)。
    /// 外なら未確定の内容をそのまま確定して、入力欄に古い未確定文字列を書き戻さない
    /// (アプリが入力欄を空にしたときは、Core の未確定の内容だけを捨てる)。
    private func handleExternalComposingChange() {
        if let offset = adapter.compositionCaretOffset(from: proxyWrapper) {
            let wasConverting = adapter.latestView?.converting == true
            let selectedText = proxyWrapper?.selectedText
            if !wasConverting && offset >= adapter.shownComposing.utf16.count {
                adapter.restoreCompositionContext()
                return
            }
            adapter.restoreCompositionContext()
            // タップで文節を選んだあとも、続く操作 (次の文字・候補のタップ・確定) が未確定文字列の末尾から行えるようにする
            adapter.moveCaretToEndOfComposition(from: proxyWrapper, offset: offset)
            guard let session else { return }
            if !wasConverting {
                // 入力中に右矢印を送ると、Core は文節を区切って変換 (文節選択) に入る
                let enter = ImeEventFactory.virtualKey(ImeEventFactory.vkRight, shift: false, field: currentFacts())
                _ = sendToCore(session: session, eventJSON: enter)
                if coreError { return }
                sendKeyRelease(session: session, vk: ImeEventFactory.vkRight)
                if coreError { return }
                guard adapter.latestView?.converting == true else { return }
            }
            guard let target = adapter.clauseIndex(atOffset: offset, selectedText: selectedText) else { return }
            let current = adapter.latestView?.selectedClause ?? 0
            if target != current {
                let vk = target > current ? ImeEventFactory.vkRight : ImeEventFactory.vkLeft
                for _ in 0..<abs(target - current) {
                    let event = ImeEventFactory.virtualKey(vk, shift: false, field: currentFacts())
                    _ = sendToCore(session: session, eventJSON: event)
                    if coreError { return }
                    sendKeyRelease(session: session, vk: vk)
                    if coreError { return }
                }
            }
            return
        }
        adapter.finishComposingExternally(from: proxyWrapper)
        if let session {
            let event = ImeEventFactory.committedByApp(field: currentFacts(), focusLeft: false)
            _ = sendToCore(session: session, eventJSON: event)
        }
    }

    func handleDisappear() {
        if let session, adapter.isComposing {
            let event = ImeEventFactory.committedByApp(field: currentFacts(), focusLeft: true)
            _ = session.handle(eventJSON: event)
        }
        showingEmoji = false
        showingExpandedCandidates = false
        feedbackGenerator = nil
        longPressFeedbackGenerator = nil
        spaceStepFeedbackGenerator = nil
        adapter.clear()
        candidateBar.candidates = []
        candidateBar.selectedIndex = nil
        candidateBar.typedKeys = ""
    }

    /// iOS の辞書 (UILexicon: よく使う項目の置換・連絡先の名前・共通の語) を Core に渡す。
    /// 変換候補に足すだけで、端末の外には出さない。
    func updateSupplementaryLexicon(_ entries: [SupplementaryLexiconEntry]) {
        guard session != nil else { return }
        MeltypeCoreSession.setSupplementaryLexicon(entries)
    }

    func handleMemoryWarning() {
        feedbackGenerator = nil
        longPressFeedbackGenerator = nil
        spaceStepFeedbackGenerator = nil
        MeltypeKeyboardSurface.clearCaches()
    }

    func performAction(_ action: KeyAction) {
        triggerHapticIfEnabled()
        switch action {
        case .nextInputMode:
            commitPendingCompositionIfNeeded()
            hostController?.advanceToNextInputMode()

        case .dismissKeyboard:
            commitPendingCompositionIfNeeded()
            hostController?.dismissKeyboard()

        case .switchLayout(let target):
            if currentLayout == .romaji || currentLayout == .qwerty {
                originLetterLayout = currentLayout
            }
            showingEmoji = false
            currentLayout = target

        case .backToLetters:
            showingEmoji = false
            currentLayout = originLetterLayout

        case .emoji:
            showingExpandedCandidates = false
            showingEmoji.toggle()

        case .shift:
            let now = ProcessInfo.processInfo.systemUptime
            let isDouble = (now - lastShiftTapTime) < 0.30
            lastShiftTapTime = now
            shiftMode.tap(isDoubleTap: isDouble)

        case .toggleLanguage:
            toggleLanguageMode()

        case .romaji(let ch):
            handleCharacterInput(String(ch), applyShift: true)

        case .text(let str):
            handleCharacterInput(str, applyShift: currentLayout == .qwerty)

        case .space:
            handleSpaceTap()

        case .delete:
            handleDeleteTap()

        case .enter:
            handleEnterTap()
        }
    }

    func selectCandidate(_ choice: CandidateChoice) {
        triggerHapticIfEnabled()
        showingExpandedCandidates = false
        guard let session else { return }
        let event = ImeEventFactory.candidateClicked(index: choice.nativeIndex, field: currentFacts())
        sendToCore(session: session, eventJSON: event)
    }

    func insertEmoji(_ emoji: String) {
        triggerHapticIfEnabled()
        commitPendingCompositionIfNeeded()
        proxyWrapper?.insertText(emoji)
        adapter.recordOwnEdit(from: proxyWrapper)
        if fieldPolicy.recordsEmoji {
            recordRecentEmoji(emoji)
        }
    }

    /// 空白キーの長押しで、文節の伸縮・カーソル移動の操作に入ったとき。
    func handleSpaceLongPressActivated() {
        triggerLongPressHapticIfEnabled()
    }

    func handleSpaceHorizontalSteps(_ steps: Int) {
        guard steps != 0 else { return }
        if adapter.isComposing, let session {
            let vk = steps > 0 ? ImeEventFactory.vkRight : ImeEventFactory.vkLeft
            // 入力中でも Shift + ←→ (文節の区切りを伸縮し、入力中なら文節に分けてから伸縮する) を送る
            for _ in 0..<abs(steps) {
                let event = ImeEventFactory.virtualKey(vk, shift: true, field: currentFacts())
                _ = sendToCore(session: session, eventJSON: event)
                if coreError { return }
                sendKeyRelease(session: session, vk: vk)
                if coreError { return }
                triggerSpaceStepHapticIfEnabled()
            }
        } else {
            proxyWrapper?.adjustTextPosition(byCharacterOffset: steps)
            adapter.recordOwnEdit(from: proxyWrapper)
            for _ in 0..<abs(steps) {
                triggerSpaceStepHapticIfEnabled()
            }
        }
    }

    func toggleLanguageMode() {
        showingEmoji = false
        if fieldPolicy.isPassthrough {
            currentLayout = .qwerty
            originLetterLayout = .qwerty
            candidateBar.isJapaneseMode = false
            return
        }
        if let session {
            let event = ImeEventFactory.modeToggleRequested(field: currentFacts())
            sendToCore(session: session, eventJSON: event)
        } else {
            candidateBar.isJapaneseMode.toggle()
        }
        let target: LayoutId = candidateBar.isJapaneseMode ? .romaji : .qwerty
        currentLayout = target
        originLetterLayout = target
    }

    /// 本家 Android 版 (KeyboardService.kt) と同様に、通常入力欄は英字・記号・2 文字キーも含めて 1 スカラーずつ Core に渡す。
    private func handleCharacterInput(_ raw: String, applyShift: Bool) {
        let wasUppercase = applyShift && shiftMode.isUppercase
        let text = wasUppercase ? raw.uppercased() : raw
        if applyShift {
            shiftMode.consumeAfterCharacter()
        }

        if !fieldPolicy.isPassthrough, let session {
            for scalar in text.unicodeScalars {
                let event = ImeEventFactory.characterKey(scalar, shift: wasUppercase, field: currentFacts())
                let consumed = sendToCore(session: session, eventJSON: event)
                if coreError { return }
                if !consumed {
                    proxyWrapper?.insertText(String(scalar))
                    adapter.recordOwnEdit(from: proxyWrapper)
                }
                sendKeyRelease(session: session, vk: 0)
                if coreError { return }
            }
            return
        }

        commitPendingCompositionIfNeeded()
        proxyWrapper?.insertText(text)
        adapter.recordOwnEdit(from: proxyWrapper)
    }

    /// 本家 Android 版と同じく、空白は characterKey(' ') として Core に送る (全角スペース設定・変換開始に対応)。
    private func handleSpaceTap() {
        if !fieldPolicy.isPassthrough, let session {
            let event = ImeEventFactory.characterKey(" ", shift: false, field: currentFacts())
            let consumed = sendToCore(session: session, eventJSON: event)
            if coreError { return }
            if !consumed {
                proxyWrapper?.insertText(" ")
                adapter.recordOwnEdit(from: proxyWrapper)
                applyAutoCapitalizationIfNeeded()
            }
            sendKeyRelease(session: session, vk: 0)
            return
        }
        proxyWrapper?.insertText(" ")
        adapter.recordOwnEdit(from: proxyWrapper)
        applyAutoCapitalizationIfNeeded()
    }

    /// 未確定がなくてもまず Core に vkBack を送り (直前確定の取り消し等)、consumed == false のときだけ直接削除する。
    private func handleDeleteTap() {
        if !fieldPolicy.isPassthrough, let session {
            let event = ImeEventFactory.virtualKey(ImeEventFactory.vkBack, field: currentFacts())
            let consumed = sendToCore(session: session, eventJSON: event)
            if coreError { return }
            sendKeyRelease(session: session, vk: ImeEventFactory.vkBack)
            if coreError { return }
            if consumed { return }
        }
        proxyWrapper?.deleteBackward()
        adapter.recordOwnEdit(from: proxyWrapper)
    }

    private func handleEnterTap() {
        if !fieldPolicy.isPassthrough, let session {
            let event = ImeEventFactory.virtualKey(ImeEventFactory.vkReturn, field: currentFacts())
            let consumed = sendToCore(session: session, eventJSON: event)
            if coreError { return }
            sendKeyRelease(session: session, vk: ImeEventFactory.vkReturn)
            if coreError { return }
            if consumed { return }
        }
        proxyWrapper?.insertText("\n")
        adapter.recordOwnEdit(from: proxyWrapper)
        applyAutoCapitalizationIfNeeded()
    }

    /// 画面のキーの解放を送る。Core は解放で文字を決める配列や、押下と対になる処理に使う。
    private func sendKeyRelease(session: MeltypeCoreSession, vk: Int) {
        let event = ImeEventFactory.keyReleased(vk: vk, field: currentFacts())
        _ = sendToCore(session: session, eventJSON: event)
    }

    private func commitPendingCompositionIfNeeded() {
        guard adapter.isComposing, let session else { return }
        let event = ImeEventFactory.commitRequested(field: currentFacts())
        _ = sendToCore(session: session, eventJSON: event)
    }

    private func handleConversionReady() {
        guard let session else { return }
        let event = ImeEventFactory.conversionFinished(field: currentFacts())
        _ = sendToCore(session: session, eventJSON: event)
    }

    @discardableResult
    private func sendToCore(session: MeltypeCoreSession, eventJSON: String) -> Bool {
        guard let reply = session.handle(eventJSON: eventJSON) else {
            coreError = true
            return false
        }
        do {
            let consumed = try adapter.apply(json: reply, to: proxyWrapper)
            if candidateBar.candidates != adapter.candidates {
                candidateBar.candidates = adapter.candidates
                if adapter.candidates.isEmpty && showingExpandedCandidates {
                    showingExpandedCandidates = false
                }
            }
            if candidateBar.selectedIndex != adapter.selectedCandidateIndex {
                candidateBar.selectedIndex = adapter.selectedCandidateIndex
            }
            if candidateBar.typedKeys != adapter.typedKeys {
                candidateBar.typedKeys = adapter.typedKeys
            }
            if candidateBar.isJapaneseMode != adapter.isJapanese {
                candidateBar.isJapaneseMode = adapter.isJapanese
            }
            if currentLayout == .romaji || currentLayout == .qwerty {
                let desired: LayoutId = adapter.isJapanese ? .romaji : .qwerty
                if currentLayout != desired {
                    currentLayout = desired
                }
                originLetterLayout = desired
            }
            let nextEnter = adapter.isComposing ? "確定" : cachedReturnKeyLabel
            if enterLabel != nextEnter {
                enterLabel = nextEnter
            }
            return consumed
        } catch {
            coreError = true
            return false
        }
    }

    private func currentFacts() -> ImeFieldFacts {
        adapter.fieldFacts(
            from: proxyWrapper,
            traits: fieldPolicy.traits,
            readable: !fieldPolicy.isPassword
        )
    }

    private func triggerHapticIfEnabled() {
        // フルアクセス不要で iOS の消音スイッチ・キーボードクリック音設定に自動連動する純正クリック音
        UIDevice.current.playInputClick()
        guard cachedHasFullAccess, cachedHapticsEnabled else { return }
        let generator = feedbackGenerator ?? {
            let created = UIImpactFeedbackGenerator(style: .light)
            feedbackGenerator = created
            return created
        }()
        generator.impactOccurred()
        generator.prepare()
    }

    /// 長押しで操作に入ったときの振動 (キー入力の振動より少し強く)。
    private func triggerLongPressHapticIfEnabled() {
        guard cachedHasFullAccess, cachedHapticsEnabled else { return }
        let generator = longPressFeedbackGenerator ?? {
            let created = UIImpactFeedbackGenerator(style: .medium)
            longPressFeedbackGenerator = created
            return created
        }()
        generator.impactOccurred()
        generator.prepare()
    }

    /// 長押しのあとの左右ドラッグで、カーソルや文節の区切りが 1 段動くごとの振動。
    private func triggerSpaceStepHapticIfEnabled() {
        guard cachedHasFullAccess, cachedHapticsEnabled else { return }
        let generator = spaceStepFeedbackGenerator ?? {
            let created = UIImpactFeedbackGenerator(style: .light)
            spaceStepFeedbackGenerator = created
            return created
        }()
        generator.impactOccurred()
        generator.prepare()
    }

    /// QWERTY 英語入力中、アプリの autocapitalizationType に合わせて文頭等を自動で 1 文字大文字にする。
    private func applyAutoCapitalizationIfNeeded() {
        guard currentLayout == .qwerty,
              !adapter.isComposing,
              shiftMode == .off,
              !fieldPolicy.isPassword,
              !fieldPolicy.startsInAlphanumeric,
              !fieldPolicy.traits.contains(FieldPolicy.emailTrait),
              let proxy = hostController?.textDocumentProxy else { return }
        let capType = proxy.autocapitalizationType ?? .none
        guard capType != .none else { return }
        let before = proxy.documentContextBeforeInput ?? ""
        let shouldCapitalize: Bool
        switch capType {
        case .allCharacters:
            shouldCapitalize = true
        case .words:
            shouldCapitalize = before.isEmpty || before.last?.isWhitespace == true || before.last?.isNewline == true
        case .sentences:
            if before.isEmpty || before.last?.isNewline == true {
                shouldCapitalize = true
            } else {
                let trimmed = before.trimmingCharacters(in: .whitespaces)
                shouldCapitalize = trimmed.count < before.count
                    && (trimmed.hasSuffix(".") || trimmed.hasSuffix("!") || trimmed.hasSuffix("?"))
            }
        default:
            shouldCapitalize = false
        }
        if shouldCapitalize {
            shiftMode = .oneShot
        }
    }

    private func loadRecentEmojis() {
        guard fieldPolicy.showsRecentEmoji else {
            recentEmojis = []
            return
        }
        let defaults = UserDefaults(suiteName: CoreConfig.appGroupIdentifier) ?? .standard
        recentEmojis = defaults.stringArray(forKey: Self.recentEmojiDefaultsKey) ?? ["😊", "👍", "🙏", "🎉", "✨", "😂"]
    }

    private func recordRecentEmoji(_ emoji: String) {
        var next = recentEmojis.filter { $0 != emoji }
        next.insert(emoji, at: 0)
        if next.count > 24 { next = Array(next.prefix(24)) }
        recentEmojis = next
        let defaults = UserDefaults(suiteName: CoreConfig.appGroupIdentifier) ?? .standard
        defaults.set(next, forKey: Self.recentEmojiDefaultsKey)
    }

    private static func mapReturnKeyType(_ uiType: UIReturnKeyType) -> ReturnKeyLabel {
        switch uiType {
        case .go:
            return .go
        case .search, .google, .yahoo:
            return .search
        case .send:
            return .send
        case .next:
            return .next
        case .done:
            return .done
        case .join, .route, .continue, .emergencyCall:
            return .execute
        default:
            return .newline
        }
    }

    private static func mapKeyboardType(_ uiType: UIKeyboardType) -> InputKeyboardKind {
        switch uiType {
        case .emailAddress:
            return .emailAddress
        case .URL:
            return .url
        case .numberPad:
            return .numberPad
        case .phonePad:
            return .phonePad
        case .decimalPad:
            return .decimalPad
        case .asciiCapableNumberPad:
            return .asciiCapableNumberPad
        case .webSearch:
            return .webSearch
        case .asciiCapable:
            return .asciiCapable
        default:
            return .standard
        }
    }

}

public final class KeyboardViewController: UIInputViewController {
    private let model = KeyboardPresentationModel()
    private var hostingController: UIHostingController<KeyboardRootView>?
    private var heightConstraint: NSLayoutConstraint?
    private var isRequestingSupplementaryLexicon = false

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        model.attach(to: self)

        let height = view.heightAnchor.constraint(equalToConstant: Self.preferredHeight(for: view.bounds.size))
        height.priority = .defaultHigh
        height.isActive = true
        self.heightConstraint = height
        updatePadLayoutFlags(for: view.bounds.size)

        let rootView = KeyboardRootView(model: model, candidateBar: model.candidateBar)
        let hc = UIHostingController(rootView: rootView)
        hc.view.translatesAutoresizingMaskIntoConstraints = false
        hc.view.backgroundColor = .clear

        addChild(hc)
        view.addSubview(hc.view)
        NSLayoutConstraint.activate([
            hc.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hc.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hc.view.topAnchor.constraint(equalTo: view.topAnchor),
            hc.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        hc.didMove(toParent: self)
        self.hostingController = hc
    }

    override public func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // 設定アプリで変更したテーマ・キーボードの高さ・入力欄の属性を再表示時に即座に反映する
        model.reloadTheme()
        model.reloadInteractionSettings()
        updateHeightConstraint(for: view.bounds.size)
        updatePadLayoutFlags(for: view.bounds.size)
        model.refreshFieldTraitsAndFocus(entered: true)
        loadSupplementaryLexicon()
    }

    /// iOS の辞書 (よく使う項目の置換・連絡先の名前・共通の語) を読み、Core の候補に足す。
    private func loadSupplementaryLexicon() {
        guard !isRequestingSupplementaryLexicon else { return }
        isRequestingSupplementaryLexicon = true
        requestSupplementaryLexicon { [weak self] lexicon in
            let entries = lexicon.entries.compactMap { entry -> SupplementaryLexiconEntry? in
                let text = entry.documentText
                guard !text.isEmpty else { return nil }
                return SupplementaryLexiconEntry(input: entry.userInput, text: text)
            }
            Task { @MainActor [weak self] in
                self?.isRequestingSupplementaryLexicon = false
                self?.model.updateSupplementaryLexicon(entries)
            }
        }
    }

    override public func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate { [weak self] _ in
            guard let self else { return }
            self.updateHeightConstraint(for: size)
            self.updatePadLayoutFlags(for: size)
            self.view.layoutIfNeeded()
        }
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        updateHeightConstraint(for: size)
        updatePadLayoutFlags(for: size)
    }

    override public func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateHeightConstraint(for: view.bounds.size)
        updatePadLayoutFlags(for: view.bounds.size)
    }

    private func updateHeightConstraint(for size: CGSize) {
        let targetHeight = Self.preferredHeight(for: size)
        if let constraint = heightConstraint, abs(constraint.constant - targetHeight) > 0.5 {
            constraint.constant = targetHeight
        }
    }

    private func updatePadLayoutFlags(for size: CGSize) {
        let isPadFull = Self.isPadFullWidth(for: size)
        if model.showDismissKey != isPadFull {
            model.showDismissKey = isPadFull
        }
    }

    private static func isPadFullWidth(for size: CGSize) -> Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }
        // iPad のフローティングキーボード (幅約 320pt) では iPhone 相当のコンパクト構成にする
        return size.width == 0 || size.width >= 500
    }

    private static func preferredHeight(for size: CGSize) -> CGFloat {
        CGFloat(CoreConfig.preferredKeyboardHeight(
            width: Double(size.width),
            isPadFullWidth: isPadFullWidth(for: size)
        ))
    }

    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        model.handleDisappear()
    }

    override public func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        model.handleMemoryWarning()
    }

    override public func textWillChange(_ textInput: UITextInput?) {
        super.textWillChange(textInput)
    }

    override public func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        model.refreshFieldTraitsAndFocus(entered: false)
    }

    override public func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        model.refreshFieldTraitsAndFocus(entered: false)
    }
}

struct KeyboardRootView: View {
    @ObservedObject var model: KeyboardPresentationModel
    let candidateBar: CandidateBarState

    var body: some View {
        let isPad = model.showDismissKey
        let theme = model.theme
        ZStack {
            ThemeBackgroundView(theme: theme, image: model.backgroundImage)

            Group {
                if model.coreError {
                    FallbackKeyboardView(
                        needsGlobeKey: model.needsGlobeKey,
                        onSwitchKeyboard: { model.performAction(.nextInputMode) },
                        onRetry: {
                            if let vc = model.hostController {
                                model.attach(to: vc)
                            }
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: isPad ? 8 : 5) {
                        CandidateBarView(
                            theme: theme,
                            state: candidateBar,
                            isPadStyle: isPad,
                            isExpanded: model.showingExpandedCandidates,
                            onSelect: { model.selectCandidate($0) },
                            onToggleExpand: {
                                model.showingEmoji = false
                                model.showingExpandedCandidates.toggle()
                            }
                        )

                        if model.showingEmoji {
                            EmojiKeyboardPanel(
                                theme: theme,
                                recents: model.recentEmojis,
                                onSelectEmoji: { model.insertEmoji($0) },
                                onClose: { model.performAction(.emoji) },
                                onDelete: { model.performAction(.delete) }
                            )
                        } else if model.showingExpandedCandidates {
                            ExpandedCandidatesPanel(
                                theme: theme,
                                state: candidateBar,
                                isPadStyle: isPad,
                                onSelect: { model.selectCandidate($0) },
                                onClose: { model.showingExpandedCandidates = false }
                            )
                        } else {
                            FastKeyGridRepresentable(
                                spec: KeyLayouts.layout(
                                    for: model.currentLayout,
                                    needsGlobeKey: model.needsGlobeKey,
                                    originLetterLayout: model.originLetterLayout,
                                    enterLabel: model.enterLabel,
                                    includeDismissKey: isPad,
                                    layoutConfig: theme.keyboardLayouts[model.currentLayout]
                                ),
                                shiftMode: model.shiftMode,
                                theme: theme,
                                spaceLongPressMs: model.spaceLongPressMs,
                                spaceSlideStepPoints: model.spaceSlideStepPoints,
                                onAction: { model.performAction($0) },
                                onSecondaryText: { model.performAction(.text($0)) },
                                onSpaceSlide: { model.handleSpaceHorizontalSteps($0) },
                                onSpaceVerticalSwipe: { model.toggleLanguageMode() },
                                onSpaceLongPress: { model.handleSpaceLongPressActivated() }
                            )
                        }
                    }
                    .padding(.horizontal, isPad ? 9 : 4)
                    .padding(.top, isPad ? 4 : 4)
                    .padding(.bottom, isPad ? 10 : 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
}

private struct CandidateBarView: View {
    let theme: KeyboardTheme
    @ObservedObject var state: CandidateBarState
    let isPadStyle: Bool
    let isExpanded: Bool
    let onSelect: (CandidateChoice) -> Void
    let onToggleExpand: () -> Void

    var body: some View {
        CandidateBarRepresentable(
            theme: theme,
            candidates: state.candidates,
            selectedIndex: state.selectedIndex,
            typedKeys: state.typedKeys,
            isJapaneseMode: state.isJapaneseMode,
            isPadStyle: isPadStyle,
            isExpanded: isExpanded,
            onSelect: onSelect,
            onToggleExpand: onToggleExpand
        )
        .frame(height: isPadStyle ? 46 : 40)
    }
}

/// 候補が多いときに盤面エリアへ複数行グリッドで全候補を展開するパネル。
private struct ExpandedCandidatesPanel: View {
    let theme: KeyboardTheme
    @ObservedObject var state: CandidateBarState
    let isPadStyle: Bool
    let onSelect: (CandidateChoice) -> Void
    let onClose: () -> Void

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: isPadStyle ? 96 : 78), spacing: 6)]
    }

    private func expandedFill(isSelected: Bool) -> Color {
        let enabled = isSelected ? theme.keyBackgroundEnabled : theme.specialKeyBackgroundEnabled
        guard enabled else { return .clear }
        return (isSelected ? theme.keyBackgroundColor : theme.specialKeyBackgroundColor).swiftUIColor
    }

    private func expandedShadow(isSelected: Bool) -> Color {
        let enabled = isSelected ? theme.keyBackgroundEnabled : theme.specialKeyBackgroundEnabled
        return enabled ? Color.black.opacity(0.2) : Color.clear
    }

    var body: some View {
        VStack(spacing: 6) {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(Array(state.candidates.enumerated()), id: \.element.id) { idx, choice in
                        Button {
                            onSelect(choice)
                        } label: {
                            Text(choice.label)
                                .font(.system(size: isPadStyle ? 18 : 16, weight: idx == state.selectedIndex ? .semibold : .regular))
                                .foregroundStyle(theme.candidateTextColor.swiftUIColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(expandedFill(isSelected: idx == state.selectedIndex))
                                        .shadow(color: expandedShadow(isSelected: idx == state.selectedIndex), radius: 0, x: 0, y: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
            }

            HStack {
                Spacer()
                Button("キーボードに戻る", action: onClose)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.foregroundColor.swiftUIColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.specialKeyBackgroundEnabled ? theme.specialKeyBackgroundColor.swiftUIColor : Color.clear)
                            .shadow(color: theme.specialKeyBackgroundEnabled ? Color.black.opacity(0.2) : Color.clear, radius: 0, x: 0, y: 1)
                    )
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)
        }
    }
}

/// キーの角丸と、押下ハイライトを離したあとに見せておく時間 (ms)。
private struct EmojiKeyboardPanel: View {
    let theme: KeyboardTheme
    let recents: [String]
    let onSelectEmoji: (String) -> Void
    let onClose: () -> Void
    let onDelete: () -> Void

    @State private var selectedCategoryId = "recents"

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 8)

    private var selectedCategory: EmojiCategory {
        EmojiCategory.all.first(where: { $0.id == selectedCategoryId }) ?? EmojiCategory.all[0]
    }

    private var emojis: [String] {
        EmojiCatalog.emojis(for: selectedCategory, recents: recents)
    }

    var body: some View {
        VStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(EmojiCategory.all) { category in
                        let isSelected = category.id == selectedCategoryId
                        Button {
                            selectedCategoryId = category.id
                        } label: {
                            VStack(spacing: 1) {
                                Text(category.tabEmoji ?? "🕘")
                                    .font(.system(size: 17))
                                Text(category.title)
                                    .font(.system(size: 8, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? theme.foregroundColor.swiftUIColor : theme.secondaryForegroundColor.swiftUIColor)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected && theme.keyBackgroundEnabled ? theme.keyBackgroundColor.swiftUIColor : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(category.title)
                    }
                }
                .padding(.horizontal, 6)
            }

            if emojis.isEmpty {
                Text("最近使った絵文字はまだありません")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryForegroundColor.swiftUIColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(emojis, id: \.self) { emoji in
                            Button {
                                onSelectEmoji(emoji)
                            } label: {
                                Text(emoji)
                                    .font(.system(size: 24))
                                    .frame(maxWidth: .infinity, minHeight: 32)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }

            HStack {
                Button("あa / ABC", action: onClose)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(theme.foregroundColor.swiftUIColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.specialKeyBackgroundEnabled ? theme.specialKeyBackgroundColor.swiftUIColor : Color.clear)
                            .shadow(color: theme.specialKeyBackgroundEnabled ? Color.black.opacity(0.2) : Color.clear, radius: 0, x: 0, y: 1)
                    )
                Spacer()
                Button(action: onDelete) {
                    Image(systemName: "delete.left")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(theme.foregroundColor.swiftUIColor)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(theme.specialKeyBackgroundEnabled ? theme.specialKeyBackgroundColor.swiftUIColor : Color.clear)
                                .shadow(color: theme.specialKeyBackgroundEnabled ? Color.black.opacity(0.2) : Color.clear, radius: 0, x: 0, y: 1)
                        )
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 6)
        }
        .onAppear {
            if selectedCategoryId == "recents" && recents.isEmpty {
                selectedCategoryId = "smileys"
            }
        }
    }
}

private struct FallbackKeyboardView: View {
    let needsGlobeKey: Bool
    let onSwitchKeyboard: () -> Void
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("Meltype の変換エンジンを初期化できませんでした。")
                .font(.footnote)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                if needsGlobeKey {
                    Button("🌐 別のキーボードへ切替", action: onSwitchKeyboard)
                        .buttonStyle(.borderedProminent)
                }
                Button("再試行", action: onRetry)
                    .buttonStyle(.bordered)
            }
        }
        .padding()
    }
}
