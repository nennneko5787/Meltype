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
        ThemeConfigurableKey.allCases.filter { key in
            key.isAvailable(in: layout) && !model.theme.keyboardLayouts[layout][key].isEnabled
        }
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

            Text("日本語・英語・記号・記号2 の配列ごとに別々に設定できます。光っているキーをドラッグして動かせます。別の光っているキーの上に落とすとそのキーの前へ、英数字やスペースのキーの上に落とすとその行の左/右の端へ移動します。何もないところに落とした場合は移動しません。")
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
        .onChange(of: layout) { newLayout in
            if newLayout == .romaji || newLayout == .qwerty {
                originLetterLayout = newLayout
            }
        }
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
            layoutConfig: model.theme.keyboardLayouts[layout]
        )
        let keyFrames = KeyboardLayoutGeometry.keyFrames(for: spec, in: gridBounds, keySpacingScale: model.theme.keySpacingScale)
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
                if ThemeConfigurableKey(keySpec: item.key) != nil {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(0.16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.accentColor, lineWidth: 2)
                        )
                        .shadow(color: Color.accentColor.opacity(0.75), radius: 4)
                        .frame(width: item.frame.width, height: item.frame.height)
                        .position(x: item.frame.midX, y: item.frame.midY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        // キーごとにジェスチャーを付けず、盤面全体で 1 つのドラッグ操作にする。
        // 押し始めた場所が光っているキーのときだけドラッグを始めるので、何もない場所を触っても動かない。
        .contentShape(Rectangle())
        .gesture(keyboardDragGesture(keyFrames: keyFrames))
    }

    private func rootLocation(fromLocal point: CGPoint) -> CGPoint {
        let origin = frames["keyboard"]?.origin ?? .zero
        return CGPoint(x: origin.x + point.x, y: origin.y + point.y)
    }

    private func keyboardDragGesture(keyFrames: [KeyboardKeyFrame]) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .local)
            .onChanged { value in
                if var current = dragState {
                    current.location = rootLocation(fromLocal: value.location)
                    dragState = current
                    return
                }
                guard let key = keyFrames.compactMap({ item -> ThemeConfigurableKey? in
                    guard let key = ThemeConfigurableKey(keySpec: item.key), item.frame.contains(value.startLocation) else {
                        return nil
                    }
                    return key
                }).first else { return }
                dragState = DragState(key: key, source: .keyboard, location: rootLocation(fromLocal: value.location))
            }
            .onEnded { value in
                guard let drag = dragState else { return }
                finishDrag(key: drag.key, source: .keyboard, location: rootLocation(fromLocal: value.location))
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
            if source == .keyboard, model.theme.keyboardLayouts[layout][key].isEnabled {
                model.hideLayoutKey(key, layout: layout)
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
            layoutConfig: model.theme.keyboardLayouts[layout]
        )
        let keyFrames = KeyboardLayoutGeometry.keyFrames(for: spec, in: gridBounds, keySpacingScale: model.theme.keySpacingScale)

        // もとの位置に落としても何もしない
        if let own = keyFrames.first(where: { ThemeConfigurableKey(keySpec: $0.key) == key }), own.frame.contains(local) {
            return
        }
        if let target = keyFrames.first(where: { item in
            guard let targetKey = ThemeConfigurableKey(keySpec: item.key) else { return false }
            return targetKey != key && item.frame.contains(local)
        }), let targetKey = ThemeConfigurableKey(keySpec: target.key) {
            let targetConfig = model.theme.keyboardLayouts[layout][targetKey]
            model.moveLayoutKey(key, layout: layout, toRow: targetConfig.clampedRow, align: targetConfig.align, before: targetKey)
            return
        }

        // 英数字やスペースなど、土台のキーの上に落としたときだけ、その行の左右へ移動する。
        // 何もないところ (キーの隙間・候補バーの余白など) に落としたら何もしない。
        guard let baseKey = keyFrames.first(where: { item in
            ThemeConfigurableKey(keySpec: item.key) == nil && item.frame.contains(local)
        }) else { return }

        let rowSpacing = spec.isPadStyle ? CGFloat(10) : CGFloat(9)
        let rowCount = spec.rowSpecs.count
        let rowHeight = max(0, (gridBounds.height - rowSpacing * CGFloat(max(0, rowCount - 1))) / CGFloat(max(1, rowCount)))
        let row = (0..<rowCount).first(where: { index in
            let top = gridBounds.minY + CGFloat(index) * (rowHeight + rowSpacing)
            return baseKey.frame.midY >= top && baseKey.frame.midY <= top + rowHeight
        }) ?? 0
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
            splitX = baseKey.frame.midX
        }
        let align: ThemeKeyAlign = local.x < splitX ? .leading : .trailing
        model.moveLayoutKey(key, layout: layout, toRow: row, align: align, before: nil)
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
