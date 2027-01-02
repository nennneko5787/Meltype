// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

#if canImport(UIKit) && canImport(SwiftUI)
import MeltypeCoreKit
import SwiftUI
import UIKit

/// 変換候補バーを UIKit で描く View。
/// SwiftUI の横スクロールの Button は、キーボード拡張でスクロールのジェスチャにタップを取られて反応しないことがあるため、
/// UIControl のタップを直接受ける。候補の一覧 (展開パネル) は対象外。
public struct CandidateBarRepresentable: UIViewRepresentable {
    public let theme: KeyboardTheme
    public let candidates: [CandidateChoice]
    public let selectedIndex: Int?
    public let typedKeys: String
    public let isJapaneseMode: Bool
    public let isPadStyle: Bool
    public let isExpanded: Bool
    public let onSelect: (CandidateChoice) -> Void
    public let onToggleExpand: () -> Void

    public init(
        theme: KeyboardTheme,
        candidates: [CandidateChoice],
        selectedIndex: Int?,
        typedKeys: String = "",
        isJapaneseMode: Bool,
        isPadStyle: Bool,
        isExpanded: Bool,
        onSelect: @escaping (CandidateChoice) -> Void,
        onToggleExpand: @escaping () -> Void
    ) {
        self.theme = theme
        self.candidates = candidates
        self.selectedIndex = selectedIndex
        self.typedKeys = typedKeys
        self.isJapaneseMode = isJapaneseMode
        self.isPadStyle = isPadStyle
        self.isExpanded = isExpanded
        self.onSelect = onSelect
        self.onToggleExpand = onToggleExpand
    }

    public func makeUIView(context: Context) -> UIView {
        let view = CandidateBarUIView()
        view.onSelect = onSelect
        view.onToggleExpand = onToggleExpand
        view.apply(
            theme: theme,
            candidates: candidates,
            selectedIndex: selectedIndex,
            typedKeys: typedKeys,
            isJapaneseMode: isJapaneseMode,
            isPadStyle: isPadStyle,
            isExpanded: isExpanded
        )
        return view
    }

    public func updateUIView(_ uiView: UIView, context: Context) {
        guard let uiView = uiView as? CandidateBarUIView else { return }
        uiView.onSelect = onSelect
        uiView.onToggleExpand = onToggleExpand
        uiView.apply(
            theme: theme,
            candidates: candidates,
            selectedIndex: selectedIndex,
            typedKeys: typedKeys,
            isJapaneseMode: isJapaneseMode,
            isPadStyle: isPadStyle,
            isExpanded: isExpanded
        )
    }
}

/// 候補バー本体。候補は UIControl を横に並べ、タップは UIScrollView のジェスチャに奪われずに control へ届ける。
private final class CandidateBarUIView: UIView {
    private enum PendingScroll {
        case leading
        case selected(Int)
    }

    var onSelect: ((CandidateChoice) -> Void)?
    var onToggleExpand: (() -> Void)?

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let emptyLabel = UILabel()
    private let typedLabel = UILabel()
    private let expandButton = UIButton(type: .custom)

    private var controls: [CandidateChoiceControl] = []
    private var separators: [UIView] = []
    private var choices: [CandidateChoice] = []
    private var appliedSelectedIndex: Int?
    private var pendingScroll: PendingScroll?
    private var contentBuilt = false

    private var expandWidthConstraint: NSLayoutConstraint?
    private var scrollTrailingToExpand: NSLayoutConstraint?
    private var scrollTrailingToSelf: NSLayoutConstraint?
    private var scrollLeadingToTyped: NSLayoutConstraint?
    private var scrollLeadingToSelf: NSLayoutConstraint?
    private var typedWidthLimit: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.bounces = false
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        scrollView.contentInsetAdjustmentBehavior = .never

        contentStack.axis = .horizontal
        contentStack.alignment = .center
        contentStack.isLayoutMarginsRelativeArrangement = true
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentStack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
        ])

        emptyLabel.numberOfLines = 1

        // 打ったローマ字 (konnnichiha) を候補の左に出す。長いときは末尾を残す (今打っている所が見える)
        typedLabel.numberOfLines = 1
        typedLabel.lineBreakMode = .byTruncatingHead
        typedLabel.textAlignment = .left
        typedLabel.isAccessibilityElement = false
        typedLabel.setContentHuggingPriority(.required, for: .horizontal)
        typedLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        typedLabel.isHidden = true
        typedLabel.translatesAutoresizingMaskIntoConstraints = false

        expandButton.backgroundColor = .clear
        expandButton.addTarget(self, action: #selector(expandTapped), for: .touchUpInside)
        expandButton.translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(typedLabel)
        addSubview(scrollView)
        addSubview(expandButton)

        let width = expandButton.widthAnchor.constraint(equalToConstant: 32)
        let height = expandButton.heightAnchor.constraint(equalToConstant: 32)
        let trailingToExpand = scrollView.trailingAnchor.constraint(equalTo: expandButton.leadingAnchor, constant: -2)
        let trailingToSelf = scrollView.trailingAnchor.constraint(equalTo: trailingAnchor)
        let leadingToTyped = scrollView.leadingAnchor.constraint(equalTo: typedLabel.trailingAnchor, constant: 6)
        let leadingToSelf = scrollView.leadingAnchor.constraint(equalTo: leadingAnchor)
        let typedLimit = typedLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 112)
        typedLimit.priority = .required - 1
        expandWidthConstraint = width
        scrollTrailingToExpand = trailingToExpand
        scrollTrailingToSelf = trailingToSelf
        scrollLeadingToTyped = leadingToTyped
        scrollLeadingToSelf = leadingToSelf
        typedWidthLimit = typedLimit
        NSLayoutConstraint.activate([
            typedLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            typedLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            typedLimit,
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            expandButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            expandButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            width,
            height,
            trailingToSelf,
            leadingToSelf,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(
        theme: KeyboardTheme,
        candidates: [CandidateChoice],
        selectedIndex: Int?,
        typedKeys: String,
        isJapaneseMode: Bool,
        isPadStyle: Bool,
        isExpanded: Bool
    ) {
        let firstChoiceChanged = choices.first != candidates.first
        let selectedChanged = appliedSelectedIndex != selectedIndex
        let structureChanged = choices.map(\.nativeIndex) != candidates.map(\.nativeIndex)
        let wasEmpty = choices.isEmpty
        let isEmpty = candidates.isEmpty

        if !contentBuilt || structureChanged || wasEmpty != isEmpty {
            rebuild(candidates: candidates)
            contentBuilt = true
        } else {
            for (index, control) in controls.enumerated() where index < candidates.count {
                control.updateChoice(candidates[index])
            }
        }

        let fontSize: CGFloat = isPadStyle ? 18 : 16
        let horizontalPadding: CGFloat = isPadStyle ? 14 : 11
        for (index, control) in controls.enumerated() where index < candidates.count {
            control.apply(
                choice: candidates[index],
                fontSize: fontSize,
                horizontalPadding: horizontalPadding,
                theme: theme,
                selected: index == selectedIndex
            )
        }
        let dividerColor = theme.secondaryCandidateTextColor.uiColor.withAlphaComponent(
            CGFloat(theme.secondaryCandidateTextColor.alpha * 0.3)
        )
        for separator in separators {
            separator.backgroundColor = dividerColor
        }
        contentStack.spacing = isPadStyle ? 4 : 6
        contentStack.directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: 0,
            leading: isEmpty ? 18 : 6,
            bottom: 0,
            trailing: isEmpty ? 18 : 6
        )

        emptyLabel.text = isJapaneseMode ? "あ  Meltype" : "A  Meltype"
        emptyLabel.font = .systemFont(ofSize: isPadStyle ? 13 : 12, weight: .regular)
        emptyLabel.textColor = theme.secondaryCandidateTextColor.uiColor

        let showsTypedKeys = !typedKeys.isEmpty
        typedLabel.text = typedKeys
        typedLabel.font = .systemFont(ofSize: isPadStyle ? 15 : 13, weight: .regular)
        typedLabel.textColor = theme.secondaryCandidateTextColor.uiColor
        typedWidthLimit?.constant = isPadStyle ? 180 : 112
        if typedLabel.isHidden == showsTypedKeys {
            scrollLeadingToTyped?.isActive = false
            scrollLeadingToSelf?.isActive = false
            typedLabel.isHidden = !showsTypedKeys
            if showsTypedKeys {
                scrollLeadingToTyped?.isActive = true
            } else {
                scrollLeadingToSelf?.isActive = true
            }
        }

        let showsExpand = candidates.count > 3 || isExpanded
        expandButton.isHidden = !showsExpand
        if showsExpand {
            scrollTrailingToSelf?.isActive = false
            scrollTrailingToExpand?.isActive = true
        } else {
            scrollTrailingToExpand?.isActive = false
            scrollTrailingToSelf?.isActive = true
        }
        expandButton.tintColor = theme.secondaryCandidateTextColor.uiColor
        let symbolName = isExpanded ? "chevron.up" : "chevron.down"
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: isPadStyle ? 15 : 13, weight: .medium)
        expandButton.setImage(UIImage(systemName: symbolName, withConfiguration: symbolConfig), for: .normal)
        expandButton.accessibilityLabel = isExpanded ? "候補一覧を閉じる" : "すべての候補を表示"
        expandWidthConstraint?.constant = isPadStyle ? 36 : 32

        if selectedChanged, let selectedIndex, selectedIndex >= 0, selectedIndex < candidates.count {
            pendingScroll = .selected(selectedIndex)
        } else if firstChoiceChanged, selectedIndex == nil || selectedIndex == 0 {
            pendingScroll = .leading
        }

        choices = candidates
        appliedSelectedIndex = selectedIndex
        if pendingScroll != nil {
            setNeedsLayout()
        }
    }

    private func rebuild(candidates: [CandidateChoice]) {
        for view in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        controls.removeAll(keepingCapacity: true)
        separators.removeAll(keepingCapacity: true)

        if candidates.isEmpty {
            contentStack.addArrangedSubview(emptyLabel)
            return
        }

        for (index, choice) in candidates.enumerated() {
            let control = CandidateChoiceControl(choice: choice)
            control.addTarget(self, action: #selector(candidateTapped(_:)), for: .touchUpInside)
            contentStack.addArrangedSubview(control)
            controls.append(control)

            if index + 1 < candidates.count {
                let separator = UIView()
                separator.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    separator.widthAnchor.constraint(equalToConstant: 1),
                    separator.heightAnchor.constraint(equalToConstant: 18),
                ])
                contentStack.addArrangedSubview(separator)
                separators.append(separator)
            }
        }
    }

    @objc private func candidateTapped(_ sender: CandidateChoiceControl) {
        onSelect?(sender.choice)
    }

    @objc private func expandTapped() {
        onToggleExpand?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let pendingScroll, bounds.width > 0 else { return }
        scrollView.layoutIfNeeded()
        contentStack.layoutIfNeeded()
        self.pendingScroll = nil

        switch pendingScroll {
        case .leading:
            scrollView.setContentOffset(
                CGPoint(x: -scrollView.adjustedContentInset.left, y: -scrollView.adjustedContentInset.top),
                animated: false
            )
        case .selected(let index):
            guard index >= 0, index < controls.count else { return }
            let control = controls[index]
            let maxOffset = max(0, scrollView.contentSize.width - scrollView.bounds.width)
            let centerX = contentStack.frame.minX + control.frame.midX
            let target = min(max(0, centerX - scrollView.bounds.width / 2), maxOffset)
            UIView.animate(
                withDuration: 0.12,
                delay: 0,
                options: [.curveEaseOut, .allowUserInteraction]
            ) {
                self.scrollView.contentOffset = CGPoint(x: target, y: 0)
            }
        }
    }
}

/// 候補 1 件のボタン。タップの判定を自前で行い、指を動かしてスクロールしたときは選ばない。
private final class CandidateChoiceControl: UIControl {
    private(set) var choice: CandidateChoice
    private let label = UILabel()
    private var isPressed = false
    private var horizontalPadding: CGFloat = 11
    private var fontSize: CGFloat = 0
    private var selectedFont = false
    private var leadingConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?

    init(choice: CandidateChoice) {
        self.choice = choice
        super.init(frame: .zero)
        label.numberOfLines = 1
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        let leading = label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding)
        let trailing = label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPadding)
        leadingConstraint = leading
        trailingConstraint = trailing
        NSLayoutConstraint.activate([
            leading,
            trailing,
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
        layer.cornerRadius = 6
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 0
        layer.shadowOffset = CGSize(width: 0, height: 1)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = choice.label
        label.text = choice.label
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        let size = label.intrinsicContentSize
        return CGSize(
            width: size.width + horizontalPadding * 2,
            height: size.height + 12
        )
    }

    func updateChoice(_ next: CandidateChoice) {
        guard choice != next else { return }
        choice = next
        label.text = next.label
        accessibilityLabel = next.label
        invalidateIntrinsicContentSize()
    }

    func apply(
        choice: CandidateChoice,
        fontSize: CGFloat,
        horizontalPadding: CGFloat,
        theme: KeyboardTheme,
        selected: Bool
    ) {
        updateChoice(choice)
        let paddingChanged = self.horizontalPadding != horizontalPadding
        if paddingChanged {
            self.horizontalPadding = horizontalPadding
            leadingConstraint?.constant = horizontalPadding
            trailingConstraint?.constant = -horizontalPadding
        }
        let fontChanged = self.fontSize != fontSize || selectedFont != selected
        if fontChanged {
            self.fontSize = fontSize
            selectedFont = selected
        }
        if paddingChanged || fontChanged {
            invalidateIntrinsicContentSize()
        }

        label.font = .systemFont(ofSize: fontSize, weight: selected ? .medium : .regular)
        label.textColor = theme.candidateTextColor.uiColor
        layer.backgroundColor = (selected && theme.keyBackgroundEnabled ? theme.keyBackgroundColor.uiColor : .clear).cgColor
        layer.shadowOpacity = selected && theme.keyBackgroundEnabled ? 0.2 : 0
        updateAlpha()
        updateShadowPath()
    }

    private func updateAlpha() {
        alpha = isPressed ? 0.6 : 1
    }

    private func updateShadowPath() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateShadowPath()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        isPressed = true
        updateAlpha()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        isPressed = false
        updateAlpha()
        if let touch = touches.first {
            let point = touch.location(in: self)
            if bounds.contains(point) {
                sendActions(for: .touchUpInside)
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        isPressed = false
        updateAlpha()
    }
}
#endif
