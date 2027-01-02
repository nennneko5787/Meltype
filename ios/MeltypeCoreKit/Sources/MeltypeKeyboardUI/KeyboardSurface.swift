// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

#if canImport(UIKit) && canImport(SwiftUI)
import MeltypeCoreKit
import SwiftUI
import UIKit

private extension RGBAColor {
    /// 押している間の色。半透明のキーは濃く、不透明なキーは明るさを変える。
    var pressedVariant: RGBAColor {
        let delta = luminance > 0.55 ? -0.10 : 0.16
        return RGBAColor(
            red: red + delta,
            green: green + delta,
            blue: blue + delta,
            alpha: alpha >= 0.75 ? alpha : min(1, alpha + 0.18)
        )
    }
}


/// テーマの背景 (単色・グラデーション・画像) と明るさの調整。
public struct ThemeBackgroundView: View {
    public let theme: KeyboardTheme
    public let image: UIImage?

    public init(theme: KeyboardTheme, image: UIImage?) {
        self.theme = theme
        self.image = image
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack {
                backgroundContent(size: geometry.size)
                let darkness = (1 - min(1, max(0, theme.backgroundBrightness))) * 0.85
                if darkness > 0 {
                    Color.black.opacity(darkness)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func backgroundContent(size: CGSize) -> some View {
        switch theme.backgroundMode {
        case .solid:
            theme.backgroundColor.swiftUIColor
        case .gradient:
            gradient
        case .image:
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
            } else {
                theme.gradientStartColor.swiftUIColor
            }
        }
    }

    private var gradient: LinearGradient {
        let radians = theme.gradientAngle * .pi / 180
        let dx = cos(radians) / 2
        let dy = sin(radians) / 2
        return LinearGradient(
            colors: [theme.gradientStartColor.swiftUIColor, theme.gradientEndColor.swiftUIColor],
            startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
            endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)
        )
    }
}


private enum KeyCapMetrics {
    /// 素早いタップでも押下時のハイライトが視認できるよう、離した直後に維持する時間 (ms)。
    static let pressHighlightHoldMs = 65
    /// iPadOS 26 / iOS 26 準拠の柔らかくモダンな角丸半径。
    static let padCornerRadius: CGFloat = 11
    static let phoneCornerRadius: CGFloat = 8
}

/// UIKit ベースの高速マルチタッチキー盤面を SwiftUI へブリッジする View。
public struct FastKeyGridRepresentable: UIViewRepresentable {
    public let spec: KeyboardLayoutSpec
    public let shiftMode: ShiftMode
    public let theme: KeyboardTheme
    public let spaceLongPressMs: Int64
    public let spaceSlideStepPoints: Double
    public let onAction: (KeyAction) -> Void
    public let onSecondaryText: (String) -> Void
    public let onSpaceSlide: (Int) -> Void
    public let onSpaceVerticalSwipe: () -> Void
    public let onSpaceLongPress: () -> Void

    public init(
        spec: KeyboardLayoutSpec,
        shiftMode: ShiftMode,
        theme: KeyboardTheme,
        spaceLongPressMs: Int64 = SpaceGestureTracker.longPressMs,
        spaceSlideStepPoints: Double = SpaceGestureTracker.defaultStepPoints,
        onAction: @escaping (KeyAction) -> Void,
        onSecondaryText: @escaping (String) -> Void,
        onSpaceSlide: @escaping (Int) -> Void,
        onSpaceVerticalSwipe: @escaping () -> Void,
        onSpaceLongPress: @escaping () -> Void = {}
    ) {
        self.spec = spec
        self.shiftMode = shiftMode
        self.theme = theme
        self.spaceLongPressMs = spaceLongPressMs
        self.spaceSlideStepPoints = spaceSlideStepPoints
        self.onAction = onAction
        self.onSecondaryText = onSecondaryText
        self.onSpaceSlide = onSpaceSlide
        self.onSpaceVerticalSwipe = onSpaceVerticalSwipe
        self.onSpaceLongPress = onSpaceLongPress
    }

    public func makeUIView(context: Context) -> UIView {
        let view = FastKeyGridUIView()
        view.spaceLongPressMs = spaceLongPressMs
        view.spaceSlideStepPoints = spaceSlideStepPoints
        view.onAction = onAction
        view.onSecondaryText = onSecondaryText
        view.onSpaceSlide = onSpaceSlide
        view.onSpaceVerticalSwipe = onSpaceVerticalSwipe
        view.onSpaceLongPress = onSpaceLongPress
        view.apply(spec: spec, shiftMode: shiftMode, theme: theme)
        return view
    }

    public func updateUIView(_ uiView: UIView, context: Context) {
        guard let uiView = uiView as? FastKeyGridUIView else { return }
        uiView.spaceLongPressMs = spaceLongPressMs
        uiView.spaceSlideStepPoints = spaceSlideStepPoints
        uiView.onAction = onAction
        uiView.onSecondaryText = onSecondaryText
        uiView.onSpaceSlide = onSpaceSlide
        uiView.onSpaceVerticalSwipe = onSpaceVerticalSwipe
        uiView.onSpaceLongPress = onSpaceLongPress
        uiView.apply(spec: spec, shiftMode: shiftMode, theme: theme)
    }
}

/// 1 キー分の描画を担う軽量 UIView。
/// ぼかしなしシャドウ + 明示的 shadowPath + CATransaction 無効化により、低負荷かつ 0 フレーム遅延でハイライトする。
private final class KeyCapUIView: UIView {
    private enum ContentAlignment {
        case center
        case bottomLeading
        case bottomTrailing
    }

    private static var symbolCache: [String: UIImage] = [:]

    static func clearSymbolCache() {
        symbolCache.removeAll(keepingCapacity: false)
    }

    private static func cachedSymbol(named name: String, pointSize: CGFloat) -> UIImage? {
        let cacheKey = "\(name)_\(Int(pointSize))"
        if let cached = symbolCache[cacheKey] {
            return cached
        }
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        guard let image = UIImage(systemName: name, withConfiguration: config) else { return nil }
        symbolCache[cacheKey] = image
        return image
    }

    private let mainLabelView = UILabel()
    private let secondaryLabelView = UILabel()
    private let iconView = UIImageView()

    private(set) var key: KeySpec
    private var shiftMode: ShiftMode = .off
    private var isPadStyle: Bool = false
    private var theme = KeyboardTheme()
    private var isHighlighted: Bool = false
    private var isFlickingDown: Bool = false

    private var highlightGeneration: UInt64 = 0
    private var releaseTimer: Timer?
    private var lastShadowBounds: CGRect = .zero
    private var lastShadowRadius: CGFloat = -1

    init(key: KeySpec, shiftMode: ShiftMode, isPadStyle: Bool, theme: KeyboardTheme) {
        self.key = key
        self.shiftMode = shiftMode
        self.isPadStyle = isPadStyle
        self.theme = theme
        super.init(frame: .zero)

        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .button

        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.shadowRadius = 0
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowOpacity = 1

        mainLabelView.numberOfLines = 1
        mainLabelView.adjustsFontSizeToFitWidth = true
        mainLabelView.minimumScaleFactor = 0.7
        mainLabelView.baselineAdjustment = .alignCenters
        addSubview(mainLabelView)

        secondaryLabelView.numberOfLines = 1
        secondaryLabelView.textAlignment = .center
        addSubview(secondaryLabelView)

        iconView.contentMode = .center
        addSubview(iconView)

        configure(key: key, shiftMode: shiftMode, isPadStyle: isPadStyle, theme: theme, force: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(key: KeySpec, shiftMode: ShiftMode, isPadStyle: Bool, theme: KeyboardTheme, force: Bool = false) {
        let changed = force
            || self.key.id != key.id
            || self.key.label != key.label
            || self.key.secondaryLabel != key.secondaryLabel
            || self.key.action != key.action
            || self.key.accessibilityLabel != key.accessibilityLabel
            || self.shiftMode != shiftMode
            || self.isPadStyle != isPadStyle
            || self.theme != theme
        guard changed else { return }

        self.key = key
        self.shiftMode = shiftMode
        self.isPadStyle = isPadStyle
        self.theme = theme
        accessibilityLabel = key.accessibilityLabel

        let corner = isPadStyle ? KeyCapMetrics.padCornerRadius : KeyCapMetrics.phoneCornerRadius
        if layer.cornerRadius != corner {
            layer.cornerRadius = corner
            lastShadowBounds = .zero
        }

        updateContent()
        updateAppearance()
        setNeedsLayout()
    }

    func setHighlighted(_ highlighted: Bool, delayedRelease: Bool) {
        releaseTimer?.invalidate()
        releaseTimer = nil
        highlightGeneration &+= 1

        if highlighted {
            guard !isHighlighted else { return }
            isHighlighted = true
            updateAppearance()
        } else if delayedRelease && isHighlighted {
            let gen = highlightGeneration
            let timer = Timer(
                timeInterval: Double(KeyCapMetrics.pressHighlightHoldMs) / 1000.0,
                repeats: false
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.highlightGeneration == gen else { return }
                    self.releaseTimer = nil
                    if self.isHighlighted {
                        self.isHighlighted = false
                        self.updateAppearance()
                    }
                }
            }
            releaseTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else {
            guard isHighlighted else { return }
            isHighlighted = false
            updateAppearance()
        }
    }

    func setFlickingDown(_ flicking: Bool) {
        guard isFlickingDown != flicking else { return }
        isFlickingDown = flicking
        updateContent()
        setNeedsLayout()
    }

    func cancelHighlightImmediately() {
        releaseTimer?.invalidate()
        releaseTimer = nil
        highlightGeneration &+= 1
        let needsUpdate = isHighlighted || isFlickingDown
        isHighlighted = false
        isFlickingDown = false
        if needsUpdate {
            updateContent()
            updateAppearance()
            setNeedsLayout()
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            cancelHighlightImmediately()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            updateAppearance()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        guard b.width > 0, b.height > 0 else { return }

        let corner = layer.cornerRadius
        if lastShadowBounds != b || lastShadowRadius != corner {
            lastShadowBounds = b
            lastShadowRadius = corner
            layer.shadowPath = UIBezierPath(roundedRect: b, cornerRadius: corner).cgPath
        }

        if isFlickablePad {
            let topPad = min(6, b.height * 0.10)
            let bottomPad = min(8, b.height * 0.12)
            let secHeight = min(isFlickingDown ? 20 : 16, b.height * 0.36)
            let mainHeight = max(14, min(28, b.height - topPad - bottomPad - secHeight))
            secondaryLabelView.frame = CGRect(x: 2, y: topPad, width: b.width - 4, height: secHeight)
            mainLabelView.frame = CGRect(x: 2, y: b.height - bottomPad - mainHeight, width: b.width - 4, height: mainHeight)
            return
        }

        let alignment = contentAlignment
        if !iconView.isHidden {
            switch alignment {
            case .center:
                iconView.frame = b
            case .bottomLeading:
                let size = iconView.sizeThatFits(b.size)
                let x = min(14, max(4, b.width - size.width - 4))
                let y = max(2, b.height - 11 - size.height)
                iconView.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
            case .bottomTrailing:
                let size = iconView.sizeThatFits(b.size)
                let x = max(4, b.width - 14 - size.width)
                let y = max(2, b.height - 11 - size.height)
                iconView.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
            }
        } else if !mainLabelView.isHidden {
            switch alignment {
            case .center:
                mainLabelView.frame = b.insetBy(dx: 3, dy: 2)
            case .bottomLeading:
                let maxWidth = max(0, b.width - 18)
                let size = mainLabelView.sizeThatFits(CGSize(width: maxWidth, height: b.height))
                let w = min(size.width, maxWidth)
                let h = min(size.height, b.height - 4)
                let y = max(2, b.height - 10 - h)
                mainLabelView.frame = CGRect(x: 14, y: y, width: w, height: h)
            case .bottomTrailing:
                let trailingPad: CGFloat = (isPadStyle && key.action == .space) ? 12 : 14
                let bottomPad: CGFloat = (isPadStyle && key.action == .space) ? 7 : 10
                let maxWidth = max(0, b.width - trailingPad - 4)
                let size = mainLabelView.sizeThatFits(CGSize(width: maxWidth, height: b.height))
                let w = min(size.width, maxWidth)
                let h = min(size.height, b.height - 4)
                let y = max(2, b.height - bottomPad - h)
                mainLabelView.frame = CGRect(x: b.width - trailingPad - w, y: y, width: w, height: h)
            }
        }
    }

    private var isFlickablePad: Bool {
        isPadStyle && key.secondaryLabel != nil && key.action != .space && key.action != .delete
    }

    /// 英数字以外のキー (シフト・削除・記号・スペース・確定・切替など)。テーマの色を分ける。
    private var isSpecial: Bool {
        !key.isAlphanumeric
    }

    private var keyBackgroundColor: RGBAColor {
        isSpecial ? theme.specialKeyBackgroundColor : theme.keyBackgroundColor
    }

    private var keyBackgroundEnabled: Bool {
        isSpecial ? theme.specialKeyBackgroundEnabled : theme.keyBackgroundEnabled
    }

    private var foregroundTextColor: UIColor {
        (isSpecial ? theme.specialKeyTextColor : theme.keyTextColor).uiColor
    }

    private var secondaryTextColor: UIColor {
        foregroundTextColor.withAlphaComponent(0.62)
    }

    private var isActiveShift: Bool {
        key.action == .shift && shiftMode != .off
    }

    private var contentAlignment: ContentAlignment {
        guard isPadStyle else { return .center }
        if key.action == .space || key.action == .delete {
            return .bottomTrailing
        }
        switch key.id {
        case "tab", "lang", "shift", "back_l", "sym2", "sym1", "globe":
            return .bottomLeading
        case "enter", "dismiss":
            return .bottomTrailing
        default:
            return .center
        }
    }

    var popupLabel: String? {
        switch key.action {
        case .romaji, .text:
            let text = displayLabel
            return text.count == 1 && text != "\t" ? text : nil
        default:
            return nil
        }
    }

    private var displayLabel: String {
        switch key.action {
        case .romaji, .text:
            if key.label.count == 1, shiftMode.isUppercase {
                return key.label.uppercased()
            }
            return key.label
        default:
            return key.label
        }
    }

    private var sfSymbolName: String? {
        switch key.action {
        case .delete:
            return "delete.left"
        case .text("\t"):
            return "arrow.right.to.line"
        case .shift:
            switch shiftMode {
            case .off: return "shift"
            case .oneShot: return "shift.fill"
            case .capsLock: return "capslock.fill"
            }
        case .nextInputMode:
            return "globe"
        case .emoji:
            return "face.smiling"
        case .dismissKeyboard:
            return "keyboard.chevron.compact.down"
        case .enter:
            if isPadStyle {
                if key.label == "改行" || key.label == "return" {
                    return "return"
                }
                if key.label == "検索" {
                    return "magnifyingglass"
                }
            }
            return nil
        default:
            return nil
        }
    }

    private func updateContent() {
        if isFlickablePad, let secondary = key.secondaryLabel {
            iconView.isHidden = true
            secondaryLabelView.isHidden = false
            mainLabelView.isHidden = false

            secondaryLabelView.text = secondary
            secondaryLabelView.font = .systemFont(
                ofSize: isFlickingDown ? 16 : 12,
                weight: isFlickingDown ? .medium : .regular
            )
            secondaryLabelView.textColor = isFlickingDown ? foregroundTextColor : secondaryTextColor

            mainLabelView.text = displayLabel
            mainLabelView.font = .systemFont(ofSize: 24, weight: .regular)
            mainLabelView.textAlignment = .center
            mainLabelView.textColor = isFlickingDown
                ? foregroundTextColor.withAlphaComponent(0.4)
                : foregroundTextColor
            return
        }

        secondaryLabelView.isHidden = true
        let fg: UIColor = foregroundTextColor

        if let symbol = sfSymbolName {
            iconView.isHidden = false
            mainLabelView.isHidden = true
            let pointSize: CGFloat = isPadStyle ? 20 : 17
            iconView.image = Self.cachedSymbol(named: symbol, pointSize: pointSize)
            iconView.tintColor = fg
        } else {
            iconView.isHidden = true
            mainLabelView.isHidden = false
            let text = displayLabel
            mainLabelView.text = text
            if key.action == .space {
                if isPadStyle {
                    mainLabelView.font = .systemFont(ofSize: 13, weight: .regular)
                    mainLabelView.textColor = secondaryTextColor
                    mainLabelView.textAlignment = .right
                } else {
                    mainLabelView.font = .systemFont(ofSize: 15, weight: .regular)
                    mainLabelView.textColor = fg
                    mainLabelView.textAlignment = .center
                }
            } else {
                let fontSize: CGFloat = isPadStyle
                    ? (text.count > 2 ? 16 : 22)
                    : (text.count > 2 ? 14 : 20)
                mainLabelView.font = .systemFont(ofSize: fontSize, weight: .regular)
                mainLabelView.textColor = fg
                switch contentAlignment {
                case .center:
                    mainLabelView.textAlignment = .center
                case .bottomLeading:
                    mainLabelView.textAlignment = .left
                case .bottomTrailing:
                    mainLabelView.textAlignment = .right
                }
            }
        }
    }

    private func updateAppearance() {
        let base = keyBackgroundColor
        let borderEnabled = isSpecial ? theme.specialKeyBorderEnabled : theme.keyBorderEnabled
        let borderColor = isSpecial ? theme.specialKeyBorderColor : theme.keyBorderColor
        let active = isHighlighted || isActiveShift

        let fill: RGBAColor
        if keyBackgroundEnabled {
            fill = active ? base.pressedVariant : base
        } else {
            fill = active ? base.withAlpha(max(0.28, min(1, base.alpha + 0.2))) : .clear
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backgroundColor = fill.uiColor
        layer.borderWidth = borderEnabled ? 0.5 : 0
        layer.borderColor = borderEnabled ? borderColor.uiColor.cgColor : UIColor.clear.cgColor
        layer.shadowColor = UIColor.black.withAlphaComponent(0.28).cgColor
        // キーの背景を消しているのに影だけ残ると、黒い半透明の背景があるように見える
        layer.shadowOpacity = keyBackgroundEnabled ? 1 : 0
        CATransaction.commit()
    }
}

/// iPhone コンパクト盤面で押下中の文字キーを親指の上に拡大表示する軽量ポップアップ。
private final class KeyPopupUIView: UIView {
    private let labelView = UILabel()
    private var theme = KeyboardTheme()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 2)
        layer.shadowOpacity = 0.25

        labelView.font = .systemFont(ofSize: 30, weight: .regular)
        labelView.textAlignment = .center
        addSubview(labelView)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(theme: KeyboardTheme) {
        guard self.theme != theme else { return }
        self.theme = theme
        layer.cornerRadius = 10 * CGFloat(theme.popupSize)
        updateColors()
    }

    func show(text: String, above keyFrame: CGRect, in containerBounds: CGRect) {
        labelView.text = text
        let scale = CGFloat(theme.popupSize)
        labelView.font = .systemFont(ofSize: 30 * scale, weight: .regular)
        let width = max(keyFrame.width + 14, 44) * scale
        let height: CGFloat = 50 * scale
        let x = max(2, min(containerBounds.width - width - 2, keyFrame.midX - width / 2))
        // 上段キーでもキーボード上端 (候補バーの高さ分) で切れないようにクランプする
        let y = max(-38, keyFrame.minY - height - 4)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = CGRect(x: x, y: y, width: width, height: height)
        labelView.frame = bounds
        updateColors()
        isHidden = false
        CATransaction.commit()
    }

    func hide() {
        guard !isHidden else { return }
        isHidden = true
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            updateColors()
        }
    }

    private func updateColors() {
        backgroundColor = theme.popupBackgroundColor.uiColor
        labelView.textColor = theme.popupTextColor.uiColor
        layer.borderColor = theme.keyBorderColor.uiColor.cgColor
        layer.shadowColor = UIColor.black.cgColor
    }
}

/// マルチタッチ同時打鍵・即時ハイライト・スライド追従・Space ジェスチャ・Delete 加速リピートを 1 つの UIView で直接処理する高速キー盤面。
private final class FastKeyGridUIView: UIView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
    private struct LayoutStructureSignature: Equatable {
        let isPadStyle: Bool
        let rowKeyIds: [[String]]
        let leadingIndents: [Double]
        let trailingIndents: [Double]
    }

    private struct RowLayoutEntry {
        let leadingIndentWeight: Double
        let trailingIndentWeight: Double
        let weights: [Double]
        let keyIndices: [Int]
    }

    @MainActor
    private final class ActiveTouch {
        var keyIndex: Int
        var startPoint: CGPoint
        var isFlickingDown: Bool = false
        var isEnded: Bool = false
        var spaceTracker: SpaceGestureTracker?
        var spaceLongPressTimer: Timer?
        var deleteDelayTimer: Timer?
        var deleteRepeatTimer: Timer?
        var deleteRepeatCount: Int = 0

        init(keyIndex: Int, startPoint: CGPoint) {
            self.keyIndex = keyIndex
            self.startPoint = startPoint
        }

        func invalidateTimers() {
            spaceLongPressTimer?.invalidate()
            spaceLongPressTimer = nil
            deleteDelayTimer?.invalidate()
            deleteDelayTimer = nil
            deleteRepeatTimer?.invalidate()
            deleteRepeatTimer = nil
        }
    }

    var spaceLongPressMs: Int64 = SpaceGestureTracker.longPressMs
    var spaceSlideStepPoints: Double = SpaceGestureTracker.defaultStepPoints
    var onAction: ((KeyAction) -> Void)?
    var onSecondaryText: ((String) -> Void)?
    var onSpaceSlide: ((Int) -> Void)?
    var onSpaceVerticalSwipe: (() -> Void)?
    var onSpaceLongPress: (() -> Void)?

    private var isPadStyle: Bool = false
    private var keySpacingScale: CGFloat = 1
    private var structureSignature: LayoutStructureSignature?
    private var rowEntries: [RowLayoutEntry] = []
    private var keyViews: [KeyCapUIView] = []
    private var activeTouches: [ObjectIdentifier: ActiveTouch] = [:]
    private let popupView = KeyPopupUIView()

    private static let flickThreshold: CGFloat = 18

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        addSubview(popupView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(spec: KeyboardLayoutSpec, shiftMode: ShiftMode, theme: KeyboardTheme) {
        popupView.apply(theme: theme)
        let nextScale = CGFloat(min(2, max(0, theme.keySpacingScale)))
        let spacingChanged = keySpacingScale != nextScale
        keySpacingScale = nextScale
        let sig = LayoutStructureSignature(
            isPadStyle: spec.isPadStyle,
            rowKeyIds: spec.rowSpecs.map { $0.keys.map(\.id) },
            leadingIndents: spec.rowSpecs.map(\.leadingIndentWeight),
            trailingIndents: spec.rowSpecs.map(\.trailingIndentWeight)
        )

        if sig == structureSignature {
            // 構造が同一 (Shift 切替や Enter の「改行」↔「確定」など) なら
            // 既存 KeyCapUIView を in-place 更新し、進行中のマルチタッチを一切途切れさせない。
            if spacingChanged { setNeedsLayout() }
            var flatIndex = 0
            for rowSpec in spec.rowSpecs {
                for key in rowSpec.keys {
                    if flatIndex < keyViews.count {
                        keyViews[flatIndex].configure(
                            key: key,
                            shiftMode: shiftMode,
                            isPadStyle: spec.isPadStyle,
                            theme: theme
                        )
                    }
                    flatIndex += 1
                }
            }
            return
        }

        // レイアウト構造が変わった場合のみ再構築
        cancelAllTouches()
        for view in keyViews {
            view.removeFromSuperview()
        }
        keyViews.removeAll(keepingCapacity: true)
        rowEntries.removeAll(keepingCapacity: true)

        self.isPadStyle = spec.isPadStyle
        self.structureSignature = sig

        for rowSpec in spec.rowSpecs {
            var indices: [Int] = []
            var weights: [Double] = []
            indices.reserveCapacity(rowSpec.keys.count)
            weights.reserveCapacity(rowSpec.keys.count)
            for key in rowSpec.keys {
                let cap = KeyCapUIView(key: key, shiftMode: shiftMode, isPadStyle: spec.isPadStyle, theme: theme)
                addSubview(cap)
                indices.append(keyViews.count)
                weights.append(key.widthWeight)
                keyViews.append(cap)
            }
            rowEntries.append(RowLayoutEntry(
                leadingIndentWeight: rowSpec.leadingIndentWeight,
                trailingIndentWeight: rowSpec.trailingIndentWeight,
                weights: weights,
                keyIndices: indices
            ))
        }
        bringSubviewToFront(popupView)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        guard b.width > 0, b.height > 0, !rowEntries.isEmpty else { return }

        let scale = keySpacingScale
        let rowSpacing: CGFloat = (isPadStyle ? 10 : 9) * scale
        let keySpacing: CGFloat = (isPadStyle ? 8 : 6) * scale
        let rowCount = rowEntries.count
        let totalRowSpacing = rowSpacing * CGFloat(max(0, rowCount - 1))
        let rowHeight = max(0, (b.height - totalRowSpacing) / CGFloat(rowCount))

        for (rowIdx, row) in rowEntries.enumerated() {
            guard !row.keyIndices.isEmpty else { continue }
            let y = CGFloat(rowIdx) * (rowHeight + rowSpacing)
            let keysWeight = row.weights.reduce(0.0, +)
            let totalWeight = keysWeight + row.leadingIndentWeight + row.trailingIndentWeight
            let totalKeySpacing = keySpacing * CGFloat(max(0, row.keyIndices.count - 1))
            let usableWidth = max(0, b.width - totalKeySpacing)
            let indentWidth = totalWeight > 0 ? usableWidth * CGFloat(row.leadingIndentWeight / totalWeight) : 0
            var x = indentWidth

            for (pos, keyIdx) in row.keyIndices.enumerated() {
                let weight = row.weights[pos]
                let w = totalWeight > 0 ? usableWidth * CGFloat(weight / totalWeight) : 0
                keyViews[keyIdx].frame = CGRect(x: x, y: y, width: w, height: rowHeight)
                x += w + keySpacing
            }
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            cancelAllTouches()
        }
    }

    // MARK: - Multi-Touch Handling

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let pt = touch.location(in: self)
            guard let idx = keyIndex(at: pt) else { continue }
            let id = ObjectIdentifier(touch)
            let active = ActiveTouch(keyIndex: idx, startPoint: pt)
            activeTouches[id] = active

            let cap = keyViews[idx]
            cap.setHighlighted(true, delayedRelease: false)
            showPopupIfNeeded(for: cap)

            switch cap.key.action {
            case .delete:
                onAction?(.delete)
                scheduleDeleteRepeat(for: active)
            case .space:
                var tracker = SpaceGestureTracker(stepPoints: spaceSlideStepPoints, longPressMs: spaceLongPressMs)
                let nowMs = Int64(ProcessInfo.processInfo.systemUptime * 1000)
                tracker.begin(x: Double(pt.x), y: Double(pt.y), timeMs: nowMs)
                active.spaceTracker = tracker
                let timer = Timer(
                    timeInterval: Double(spaceLongPressMs) / 1000.0,
                    repeats: false
                ) { [weak self, weak active] _ in
                    MainActor.assumeIsolated {
                        guard let active, !active.isEnded else { return }
                        let t = Int64(ProcessInfo.processInfo.systemUptime * 1000)
                        guard active.spaceTracker?.activateLongPress(timeMs: t) == true else { return }
                        // 長押しの操作に入ったことを、指を動かす前に知らせる
                        self?.onSpaceLongPress?()
                    }
                }
                active.spaceLongPressTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            default:
                break
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let active = activeTouches[id],
                  active.keyIndex < keyViews.count else { continue }
            let pt = touch.location(in: self)
            let cap = keyViews[active.keyIndex]

            switch cap.key.action {
            case .space:
                if let steps = active.spaceTracker?.move(x: Double(pt.x), y: Double(pt.y)), steps != 0 {
                    onSpaceSlide?(steps)
                }
            case .delete:
                break
            default:
                if isPadStyle && cap.key.secondaryLabel != nil {
                    let dx = pt.x - active.startPoint.x
                    let dy = pt.y - active.startPoint.y
                    let flick = Self.isDownwardFlick(dx: dx, dy: dy)
                    if active.isFlickingDown != flick {
                        active.isFlickingDown = flick
                        cap.setFlickingDown(flick)
                    }
                } else if Self.isSlideTrackable(cap.key.action),
                          let nextIdx = keyIndex(at: pt),
                          nextIdx != active.keyIndex,
                          Self.isSlideTrackable(keyViews[nextIdx].key.action) {
                    let prevIdx = active.keyIndex
                    active.keyIndex = nextIdx
                    active.startPoint = pt
                    let hasOtherTouchOnPrev = activeTouches.values.contains { $0 !== active && $0.keyIndex == prevIdx }
                    if !hasOtherTouchOnPrev {
                        keyViews[prevIdx].setHighlighted(false, delayedRelease: false)
                    }
                    let nextCap = keyViews[nextIdx]
                    nextCap.setHighlighted(true, delayedRelease: false)
                    showPopupIfNeeded(for: nextCap)
                }
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        // コールバック内でレイアウト再構築 (cancelAllTouches) が走っても安全なよう、
        // 先に対象タッチの状態を回収・終了してからコールバックを実行する。
        enum PendingCallback {
            case action(KeyAction)
            case secondary(String)
            case spaceVerticalSwipe
        }
        var callbacks: [PendingCallback] = []

        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let active = activeTouches.removeValue(forKey: id) else { continue }
            active.isEnded = true
            active.invalidateTimers()

            guard active.keyIndex < keyViews.count else { continue }
            let cap = keyViews[active.keyIndex]
            let key = cap.key
            let pt = touch.location(in: self)
            let hasOtherTouchOnSameKey = activeTouches.values.contains { $0.keyIndex == active.keyIndex }

            switch key.action {
            case .delete:
                if !hasOtherTouchOnSameKey {
                    cap.setHighlighted(false, delayedRelease: true)
                }
            case .space:
                let outcome = active.spaceTracker?.end() ?? .normalTap
                if !hasOtherTouchOnSameKey {
                    cap.setHighlighted(false, delayedRelease: true)
                }
                switch outcome {
                case .normalTap:
                    callbacks.append(.action(.space))
                case .verticalLanguageSwipe:
                    callbacks.append(.spaceVerticalSwipe)
                case .consumedHorizontalSlide:
                    break
                }
            default:
                let dx = pt.x - active.startPoint.x
                let dy = pt.y - active.startPoint.y
                if isPadStyle, let secondary = key.secondaryLabel {
                    let didFlick = Self.isDownwardFlick(dx: dx, dy: dy)
                    let cancelled = !didFlick && (abs(dx) > 65 || dy < -50)
                    cap.setFlickingDown(false)
                    if !hasOtherTouchOnSameKey {
                        cap.setHighlighted(false, delayedRelease: !cancelled)
                    }
                    if didFlick {
                        callbacks.append(.secondary(secondary))
                    } else if !cancelled {
                        callbacks.append(.action(key.action))
                    }
                } else {
                    let cancelled = abs(dx) > 65 || abs(dy) > 65
                    if !hasOtherTouchOnSameKey {
                        cap.setHighlighted(false, delayedRelease: !cancelled)
                    }
                    if !cancelled {
                        callbacks.append(.action(key.action))
                    }
                }
            }
        }

        if activeTouches.isEmpty {
            popupView.hide()
        }

        for callback in callbacks {
            switch callback {
            case .action(let action):
                onAction?(action)
            case .secondary(let text):
                onSecondaryText?(text)
            case .spaceVerticalSwipe:
                onSpaceVerticalSwipe?()
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let active = activeTouches.removeValue(forKey: id) else { continue }
            active.isEnded = true
            active.invalidateTimers()
            active.spaceTracker?.cancel()

            guard active.keyIndex < keyViews.count else { continue }
            let cap = keyViews[active.keyIndex]
            let hasOtherTouchOnSameKey = activeTouches.values.contains { $0.keyIndex == active.keyIndex }
            if !hasOtherTouchOnSameKey {
                cap.setFlickingDown(false)
                cap.setHighlighted(false, delayedRelease: false)
            }
        }
        if activeTouches.isEmpty {
            popupView.hide()
        }
    }

    private func scheduleDeleteRepeat(for active: ActiveTouch) {
        let delayTimer = Timer(timeInterval: 0.40, repeats: false) { [weak self, weak active] _ in
            MainActor.assumeIsolated {
                guard let self, let active, !active.isEnded else { return }
                active.deleteDelayTimer = nil
                active.deleteRepeatCount = 0
                self.onAction?(.delete)
                self.startDeleteRepeatTimer(for: active, interval: 0.075, accelerateAfter: 20)
            }
        }
        active.deleteDelayTimer = delayTimer
        RunLoop.main.add(delayTimer, forMode: .common)
    }

    private func startDeleteRepeatTimer(for active: ActiveTouch, interval: TimeInterval, accelerateAfter: Int?) {
        active.deleteRepeatTimer?.invalidate()
        let repeatTimer = Timer(timeInterval: interval, repeats: true) { [weak self, weak active] timer in
            let shouldStop = MainActor.assumeIsolated { () -> Bool in
                guard let self, let active, !active.isEnded else {
                    return true
                }
                self.onAction?(.delete)
                active.deleteRepeatCount += 1
                if let threshold = accelerateAfter, active.deleteRepeatCount >= threshold {
                    self.startDeleteRepeatTimer(for: active, interval: 0.035, accelerateAfter: nil)
                    return true
                }
                return false
            }
            if shouldStop {
                timer.invalidate()
            }
        }
        active.deleteRepeatTimer = repeatTimer
        RunLoop.main.add(repeatTimer, forMode: .common)
    }

    private func cancelAllTouches() {
        for active in activeTouches.values {
            active.isEnded = true
            active.invalidateTimers()
            active.spaceTracker?.cancel()
        }
        activeTouches.removeAll()
        popupView.hide()
        for cap in keyViews {
            cap.cancelHighlightImmediately()
        }
    }

    private func showPopupIfNeeded(for cap: KeyCapUIView) {
        guard !isPadStyle, let text = cap.popupLabel else {
            popupView.hide()
            return
        }
        popupView.show(text: text, above: cap.frame, in: bounds)
    }

    private static func isSlideTrackable(_ action: KeyAction) -> Bool {
        switch action {
        case .romaji, .text:
            return action != .text("\t")
        default:
            return false
        }
    }

    private func keyIndex(at point: CGPoint) -> Int? {
        for i in 0..<keyViews.count {
            if keyViews[i].frame.contains(point) {
                return i
            }
        }
        // キー間のわずかな隙間 (6〜8pt) に指が落ちた場合は最寄りのキーへフォールバックする
        var bestIdx: Int?
        var bestDistSq: CGFloat = .greatestFiniteMagnitude
        for i in 0..<keyViews.count {
            let frame = keyViews[i].frame
            guard frame.insetBy(dx: -8, dy: -8).contains(point) else { continue }
            let dx = point.x - frame.midX
            let dy = point.y - frame.midY
            let distSq = dx * dx + dy * dy
            if distSq < bestDistSq {
                bestDistSq = distSq
                bestIdx = i
            }
        }
        return bestIdx
    }

    private static func isDownwardFlick(dx: CGFloat, dy: CGFloat) -> Bool {
        dy >= flickThreshold && dy > abs(dx) * 0.9
    }
}


/// キーボードのキーの枠 (配置編集の光るキーとドラッグ先に使う)。
public struct KeyboardKeyFrame: Identifiable {
    public let key: KeySpec
    public let frame: CGRect
    public var id: String { key.id }
}

/// FastKeyGridUIView と同じ割り振りで、キーの枠を計算する。
public enum KeyboardLayoutGeometry {
    public static func keyFrames(
        for spec: KeyboardLayoutSpec,
        in gridBounds: CGRect,
        keySpacingScale: Double = 1
    ) -> [KeyboardKeyFrame] {
        let scale = CGFloat(min(2, max(0, keySpacingScale)))
        let rowSpacing: CGFloat = (spec.isPadStyle ? 10 : 9) * scale
        let keySpacing: CGFloat = (spec.isPadStyle ? 8 : 6) * scale
        let rowCount = spec.rowSpecs.count
        guard rowCount > 0 else { return [] }
        let totalRowSpacing = rowSpacing * CGFloat(max(0, rowCount - 1))
        let rowHeight = max(0, (gridBounds.height - totalRowSpacing) / CGFloat(rowCount))
        var result: [KeyboardKeyFrame] = []
        result.reserveCapacity(spec.rowSpecs.reduce(0) { $0 + $1.keys.count })
        for (rowIdx, row) in spec.rowSpecs.enumerated() {
            guard !row.keys.isEmpty else { continue }
            let y = gridBounds.minY + CGFloat(rowIdx) * (rowHeight + rowSpacing)
            let weights = row.keys.map(\.widthWeight)
            let keysWeight = weights.reduce(0.0, +)
            let totalWeight = keysWeight + row.leadingIndentWeight + row.trailingIndentWeight
            let usableWidth = max(0, gridBounds.width - keySpacing * CGFloat(max(0, row.keys.count - 1)))
            let indentWidth = totalWeight > 0 ? usableWidth * CGFloat(row.leadingIndentWeight / totalWeight) : 0
            var x = gridBounds.minX + indentWidth
            for (index, key) in row.keys.enumerated() {
                let weight = weights[index]
                let w = totalWeight > 0 ? usableWidth * CGFloat(weight / totalWeight) : 0
                result.append(KeyboardKeyFrame(key: key, frame: CGRect(x: x, y: y, width: w, height: rowHeight)))
                x += w + keySpacing
            }
        }
        return result
    }
}

/// 記号キャッシュなど、iOS のキーボード画面が持つキャッシュを解放する (メモリ警告時)。
public enum MeltypeKeyboardSurface {
    @MainActor
    public static func clearCaches() {
        KeyCapUIView.clearSymbolCache()
    }
}

/// テーマ設定のプレビュー。実際のキーボードと同じ盤面 (ThemeBackgroundView + FastKeyGridRepresentable) を描く。
public struct KeyboardPreviewSurface: View {
    public let theme: KeyboardTheme
    public let backgroundImage: UIImage?
    public let layout: LayoutId
    public let originLetterLayout: LayoutId
    public let enterLabel: String
    public let needsGlobeKey: Bool
    public let shiftMode: ShiftMode
    /// キーの右上に出す打鍵数 (Core の keycount.json の Keys)。空なら数字を出さない。
    public let keyCounts: [String: Int64]
    public let onAction: (KeyAction) -> Void
    public let onSecondaryText: (String) -> Void
    public let onSpaceSlide: (Int) -> Void
    public let onSpaceVerticalSwipe: () -> Void

    public init(
        theme: KeyboardTheme,
        backgroundImage: UIImage?,
        layout: LayoutId = .romaji,
        originLetterLayout: LayoutId = .romaji,
        enterLabel: String = "改行",
        needsGlobeKey: Bool = true,
        shiftMode: ShiftMode = .off,
        keyCounts: [String: Int64] = [:],
        onAction: @escaping (KeyAction) -> Void = { _ in },
        onSecondaryText: @escaping (String) -> Void = { _ in },
        onSpaceSlide: @escaping (Int) -> Void = { _ in },
        onSpaceVerticalSwipe: @escaping () -> Void = {}
    ) {
        self.theme = theme
        self.backgroundImage = backgroundImage
        self.layout = layout
        self.originLetterLayout = originLetterLayout
        self.enterLabel = enterLabel
        self.needsGlobeKey = needsGlobeKey
        self.shiftMode = shiftMode
        self.keyCounts = keyCounts
        self.onAction = onAction
        self.onSecondaryText = onSecondaryText
        self.onSpaceSlide = onSpaceSlide
        self.onSpaceVerticalSwipe = onSpaceVerticalSwipe
    }

    public var body: some View {
        let spec = KeyLayouts.layout(
            for: layout,
            needsGlobeKey: needsGlobeKey,
            originLetterLayout: originLetterLayout,
            enterLabel: enterLabel,
            includeDismissKey: false,
            layoutConfig: theme.keyboardLayouts[layout]
        )
        ZStack {
            ThemeBackgroundView(theme: theme, image: backgroundImage)
            FastKeyGridRepresentable(
                spec: spec,
                shiftMode: shiftMode,
                theme: theme,
                onAction: onAction,
                onSecondaryText: onSecondaryText,
                onSpaceSlide: onSpaceSlide,
                onSpaceVerticalSwipe: onSpaceVerticalSwipe
            )
            .padding(.horizontal, 4)
            // 実際のキーボードの候補バー (40pt) + 間隔 (5pt) + 上の余白 (4pt) と同じ位置にキーを置く
            .padding(.top, 49)
            .padding(.bottom, 6)

            if !keyCounts.isEmpty {
                GeometryReader { geometry in
                    let gridBounds = CGRect(
                        x: 4,
                        y: 49,
                        width: max(0, geometry.size.width - 8),
                        height: max(0, geometry.size.height - 55)
                    )
                    let frames = KeyboardLayoutGeometry.keyFrames(for: spec, in: gridBounds, keySpacingScale: theme.keySpacingScale)
                    ZStack(alignment: .topLeading) {
                        ForEach(frames) { item in
                            KeyCountBadge(
                                key: item.key,
                                count: KeyCountLog.count(for: item.key, in: keyCounts),
                                theme: theme
                            )
                            .frame(width: max(0, item.frame.width - 3), alignment: .trailing)
                            .position(x: item.frame.midX, y: item.frame.minY + 8.5)
                        }
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }
}

/// キーボードのプレビューで、キーの右上に出す打鍵数の小さな数字。
private struct KeyCountBadge: View {
    let key: KeySpec
    let count: Int64
    let theme: KeyboardTheme

    var body: some View {
        let isSpecial = !key.isAlphanumeric
        let base = isSpecial ? theme.specialKeyTextColor : theme.keyTextColor
        let isZero = count == 0
        let textColor = base.withAlpha(isZero ? 0.45 : 0.95)
        let pill = base.luminance > 0.55
            ? Color.black.opacity(isZero ? 0.20 : 0.35)
            : Color.white.opacity(isZero ? 0.35 : 0.65)
        Text("\(count)")
            .font(.system(size: 8, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(textColor.swiftUIColor)
            .padding(.horizontal, 2.5)
            .padding(.vertical, 0.5)
            .background(Capsule().fill(pill))
    }
}
#endif
