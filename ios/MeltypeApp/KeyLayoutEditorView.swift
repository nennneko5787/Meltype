// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import MeltypeCoreKit
import MeltypeKeyboardUI
import SwiftUI
import UIKit

/// キー配置を、実際のキーボード表示の上でドラッグアンドドロップして編集する画面。
/// フォーム (スクロールする画面) の外に置き、独自のドラッグ操作で動かすので、編集画面自体は動かない。
struct KeyLayoutEditorView: View {
    @ObservedObject var model: SettingsViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var layout: LayoutId = .romaji
    @State private var originLetterLayout: LayoutId = .romaji
    @State private var dragState: DragState?
    @State private var frames: [String: CGRect] = [:]

    private enum DragSource: Equatable {
        case keyboard
        case tray
    }

    private struct DragState: Equatable {
        let key: ThemeConfigurableKey
        let source: DragSource
        var location: CGPoint
    }

    private var keyboardAspectRatio: Double {
        SettingsViewModel.keyboardAspectRatio(scale: model.theme.keyboardHeightScale)
    }

    private var hiddenKeys: [ThemeConfigurableKey] {
        ThemeConfigurableKey.allCases.filter { !model.theme.keyboardLayout[$0].isEnabled }
    }

    var body: some View {
        VStack(spacing: 10) {
            Picker("表示する配列", selection: $layout) {
                Text("日本語").tag(LayoutId.romaji)
                Text("英語").tag(LayoutId.qwerty)
                Text("記号").tag(LayoutId.symbols)
                Text("記号2").tag(LayoutId.symbols2)
            }
            .pickerStyle(.segmented)

            Color.clear
                .aspectRatio(CGFloat(keyboardAspectRatio), contentMode: .fit)
                .overlay(
                    GeometryReader { geometry in
                        keyboardEditor(size: geometry.size)
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                )
                .background(frameReader(key: "keyboard"))

            VStack(alignment: .leading, spacing: 4) {
                Text("非表示のキー (キーボードへドラッグすると表示、ここへドラッグすると非表示)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                KeyChipFlowLayout(spacing: 4) {
                    ForEach(hiddenKeys, id: \.self) { key in
                        EditorKeyChip(label: key.displayName, theme: model.theme)
                            .highPriorityGesture(chipDragGesture(key: key, source: .tray))
                    }
                    if hiddenKeys.isEmpty {
                        Text("すべてのキーを表示しています")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(.vertical, 9)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.secondary.opacity(0.06))
                        .background(frameReader(key: "tray"))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4]))
                )
            }

            Text("光っているキーをドラッグして動かせます。別の光っているキーの上に落とすとそのキーの前へ、キーボードの左右に落とすとその行の左/右の端へ移動します。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(16)
        .coordinateSpace(name: "keyLayoutEditor")
        .navigationTitle("キーの配置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("閉じる") { dismiss() }
            }
        }
        .onPreferenceChange(EditorFramesKey.self) { frames = $0 }
        .overlay(alignment: .topLeading) {
            if let dragState {
                Text(dragState.key.displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.accentColor.opacity(0.92))
                    )
                    .shadow(color: Color.accentColor.opacity(0.65), radius: 6)
                    .position(dragState.location)
                    .allowsHitTesting(false)
            }
        }
    }

    private func frameReader(key: String) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: EditorFramesKey.self,
                value: [key: proxy.frame(in: .named("keyLayoutEditor"))]
            )
        }
    }

    private func keyboardEditor(size: CGSize) -> some View {
        let gridBounds = CGRect(x: 4, y: 49, width: max(0, size.width - 8), height: max(0, size.height - 55))
        let spec = KeyLayouts.layout(
            for: layout,
            needsGlobeKey: true,
            originLetterLayout: originLetterLayout,
            enterLabel: "改行",
            includeDismissKey: false,
            layoutConfig: model.theme.keyboardLayout
        )
        let keyFrames = KeyboardLayoutGeometry.keyFrames(for: spec, in: gridBounds)
        return ZStack(alignment: .topLeading) {
            KeyboardPreviewSurface(
                theme: model.theme,
                backgroundImage: model.themeBackgroundCroppedImage,
                layout: layout,
                originLetterLayout: originLetterLayout,
                enterLabel: "改行",
                needsGlobeKey: true,
                shiftMode: .off
            )
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)

            ForEach(keyFrames) { item in
                if let key = ThemeConfigurableKey(keySpec: item.key) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(0.16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.accentColor, lineWidth: 2)
                        )
                        .shadow(color: Color.accentColor.opacity(0.75), radius: 4)
                        .frame(width: item.frame.width, height: item.frame.height)
                        .position(x: item.frame.midX, y: item.frame.midY)
                        .contentShape(Rectangle())
                        .highPriorityGesture(chipDragGesture(key: key, source: .keyboard))
                        .accessibilityLabel(key.displayName)
                }
            }
        }
    }

    private func chipDragGesture(key: ThemeConfigurableKey, source: DragSource) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("keyLayoutEditor"))
            .onChanged { value in
                if var current = dragState {
                    current.location = value.location
                    dragState = current
                } else {
                    dragState = DragState(key: key, source: source, location: value.location)
                }
            }
            .onEnded { value in
                finishDrag(key: key, source: source, location: value.location)
            }
    }

    private func finishDrag(key: ThemeConfigurableKey, source: DragSource, location: CGPoint) {
        defer { dragState = nil }
        let keyboardFrame = frames["keyboard"] ?? .zero
        let trayFrame = frames["tray"] ?? .zero

        if trayFrame.contains(location) {
            if source == .keyboard, model.theme.keyboardLayout[key].isEnabled {
                model.hideLayoutKey(key)
            }
            return
        }
        guard keyboardFrame.contains(location) else { return }

        let local = CGPoint(x: location.x - keyboardFrame.minX, y: location.y - keyboardFrame.minY)
        let gridBounds = CGRect(
            x: 4,
            y: 49,
            width: max(0, keyboardFrame.width - 8),
            height: max(0, keyboardFrame.height - 55)
        )
        let spec = KeyLayouts.layout(
            for: layout,
            needsGlobeKey: true,
            originLetterLayout: originLetterLayout,
            enterLabel: "改行",
            includeDismissKey: false,
            layoutConfig: model.theme.keyboardLayout
        )
        let keyFrames = KeyboardLayoutGeometry.keyFrames(for: spec, in: gridBounds)

        // もとの位置に落としても何もしない
        if let own = keyFrames.first(where: { ThemeConfigurableKey(keySpec: $0.key) == key }), own.frame.contains(local) {
            return
        }
        if let target = keyFrames.first(where: { item in
            guard let targetKey = ThemeConfigurableKey(keySpec: item.key) else { return false }
            return targetKey != key && item.frame.contains(local)
        }), let targetKey = ThemeConfigurableKey(keySpec: target.key) {
            let targetConfig = model.theme.keyboardLayout[targetKey]
            model.moveLayoutKey(key, toRow: targetConfig.clampedRow, align: targetConfig.align, before: targetKey)
            return
        }

        let relativeY = (local.y - gridBounds.minY) / max(1, gridBounds.height)
        let row = min(3, max(0, Int(relativeY * 4)))
        // 英数字 (4 行目はスペース) の土台の中央で左右を分ける。
        // キーボード全体の中央で分けると、スペースバーが右に寄っているとき左半分でも右側扱いになる。
        let rowSpacing = spec.isPadStyle ? CGFloat(10) : CGFloat(9)
        let rowCount = spec.rowSpecs.count
        let rowHeight = max(0, (gridBounds.height - rowSpacing * CGFloat(max(0, rowCount - 1))) / CGFloat(max(1, rowCount)))
        let rowTop = gridBounds.minY + CGFloat(row) * (rowHeight + rowSpacing)
        let rowBottom = rowTop + rowHeight
        let baseFrames = keyFrames.filter { item in
            ThemeConfigurableKey(keySpec: item.key) == nil
                && item.frame.midY >= rowTop && item.frame.midY <= rowBottom
        }
        let splitX: CGFloat
        if let minX = baseFrames.map(\.frame.minX).min(), let maxX = baseFrames.map(\.frame.maxX).max() {
            splitX = (minX + maxX) / 2
        } else {
            splitX = keyboardFrame.width / 2
        }
        let align: ThemeKeyAlign = local.x < splitX ? .leading : .trailing
        model.moveLayoutKey(key, toRow: row, align: align, before: nil)
    }
}

private struct EditorFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct EditorKeyChip: View {
    let label: String
    let theme: KeyboardTheme

    var body: some View {
        Text(label)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(theme.foregroundColor.swiftUIColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.keyBackgroundEnabled ? theme.keyBackgroundColor.swiftUIColor : Color.secondary.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3]))
            )
    }
}

private struct KeyChipFlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 200
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
