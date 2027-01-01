// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import MeltypeCoreKit
import MeltypeKeyboardUI
import PhotosUI
import SwiftUI
import UIKit

struct ThemeSettingsView: View {
    @ObservedObject var model: SettingsViewModel
    @State private var photoItem: PhotosPickerItem?
    @State private var photoError: String?
    @State private var previewLayout: LayoutId = .romaji
    @State private var previewOriginLayout: LayoutId = .romaji
    @State private var previewShift: ShiftMode = .off

    private func themeBinding<T>(_ keyPath: WritableKeyPath<KeyboardTheme, T>) -> Binding<T> {
        Binding(
            get: { model.theme[keyPath: keyPath] },
            set: { value in
                var next = model.theme
                next[keyPath: keyPath] = value
                model.updateTheme(next)
            }
        )
    }

    private func colorBinding(_ keyPath: WritableKeyPath<KeyboardTheme, RGBAColor>) -> Binding<Color> {
        Binding(
            get: { model.theme[keyPath: keyPath].swiftUIColor },
            set: { color in
                var next = model.theme
                next[keyPath: keyPath] = RGBAColor(color)
                model.updateTheme(next)
            }
        )
    }

    private var cropBinding: Binding<ThemeImageCrop> {
        Binding(
            get: { model.theme.backgroundImageCrop },
            set: { crop in
                var next = model.theme
                next.backgroundImageCrop = crop
                model.updateTheme(next)
            }
        )
    }

    private var previewHeight: CGFloat {
        let base = CoreConfig.preferredKeyboardHeight(
            width: 390,
            isPadFullWidth: false,
            scale: model.theme.keyboardHeightScale
        )
        return CGFloat(max(180, min(380, base - 40)))
    }

    private func applyPreset(_ preset: KeyboardThemePreset) {
        var next = preset.theme
        next.keyboardLayout = model.theme.keyboardLayout
        next.keyboardHeightScale = model.theme.keyboardHeightScale
        next.backgroundImageFileName = nil
        next.backgroundImageCrop = .full
        next.backgroundBrightness = 1
        model.themeBackgroundImage = nil
        model.themeBackgroundCroppedImage = nil
        model.updateTheme(next)
        photoItem = nil
    }

    private func handlePreviewAction(_ action: KeyAction) {
        switch action {
        case .romaji(let ch):
            let text = previewShift.isUppercase ? String(ch).uppercased() : String(ch)
            model.sampleText += text
            previewShift.consumeAfterCharacter()
        case .text(let str):
            let text = previewLayout == .qwerty && previewShift.isUppercase ? str.uppercased() : str
            model.sampleText += text
            previewShift.consumeAfterCharacter()
        case .space:
            model.sampleText += " "
            previewShift.consumeAfterCharacter()
        case .delete:
            if !model.sampleText.isEmpty { model.sampleText.removeLast() }
        case .enter:
            model.sampleText += "\n"
        case .shift:
            previewShift.tap(isDoubleTap: false)
        case .toggleLanguage:
            togglePreviewLanguage()
        case .switchLayout(let id):
            previewLayout = id
        case .backToLetters:
            previewLayout = previewOriginLayout
        case .emoji:
            model.sampleText += "😊"
        case .nextInputMode, .dismissKeyboard:
            break
        }
    }

    private func togglePreviewLanguage() {
        previewLayout = previewLayout == .qwerty ? .romaji : .qwerty
        previewOriginLayout = previewLayout
        previewShift = .off
    }

    var body: some View {
        Form {
            Section("プリセット") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(KeyboardTheme.presets) { preset in
                            Button {
                                applyPreset(preset)
                            } label: {
                                Text(preset.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(preset.theme.foregroundColor.swiftUIColor)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(
                                        LinearGradient(
                                            colors: [
                                                preset.theme.gradientStartColor.swiftUIColor,
                                                preset.theme.gradientEndColor.swiftUIColor,
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("プレビュー (実際のキーボード)") {
                VStack(spacing: 8) {
                    TextField("ここをタップしてプレビューで試し打ち", text: $model.sampleText)
                        .textFieldStyle(.roundedBorder)
                    KeyboardPreviewSurface(
                        theme: model.theme,
                        backgroundImage: model.themeBackgroundCroppedImage,
                        layout: previewLayout,
                        originLetterLayout: previewOriginLayout,
                        enterLabel: "改行",
                        needsGlobeKey: true,
                        shiftMode: previewShift,
                        onAction: handlePreviewAction,
                        onSecondaryText: { text in
                            model.sampleText += text
                            previewShift.consumeAfterCharacter()
                        },
                        onSpaceSlide: { _ in },
                        onSpaceVerticalSwipe: togglePreviewLanguage
                    )
                    .frame(height: previewHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                }
                .padding(.vertical, 4)
            }

            Section("背景") {
                Picker("背景の種類", selection: themeBinding(\.backgroundMode)) {
                    ForEach(KeyboardThemeBackgroundMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                switch model.theme.backgroundMode {
                case .solid:
                    ColorPicker("背景色", selection: colorBinding(\.backgroundColor), supportsOpacity: true)
                case .gradient:
                    ColorPicker("開始色", selection: colorBinding(\.gradientStartColor), supportsOpacity: true)
                    ColorPicker("終了色", selection: colorBinding(\.gradientEndColor), supportsOpacity: true)
                    HStack {
                        Text("向き")
                        Slider(value: themeBinding(\.gradientAngle), in: 0...360, step: 5)
                        Text("\(Int(model.theme.gradientAngle))°")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                case .image:
                    let pickerTitle = model.theme.backgroundImageFileName == nil ? "背景画像を選ぶ" : "背景画像を変更"
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(pickerTitle, systemImage: "photo.on.rectangle")
                    }
                    .onChange(of: photoItem) { item in
                        guard let item else { return }
                        Task { @MainActor in
                            do {
                                if let data = try await item.loadTransferable(type: Data.self) {
                                    if !model.setThemeBackgroundImage(data) {
                                        photoError = model.errorMessage
                                    }
                                }
                            } catch {
                                photoError = error.localizedDescription
                            }
                        }
                    }
                    if let photoError {
                        Text(photoError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    if let image = model.themeBackgroundImage {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("表示領域 (ドラッグで移動、ピンチで拡大・縮小)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            ThemeImageCropEditor(image: image, crop: cropBinding)
                            Button("表示領域を中央に戻す") {
                                var next = model.theme
                                next.backgroundImageCrop = ThemeImageCrop.aspectFit(
                                    imageWidth: Double(image.size.width),
                                    imageHeight: Double(image.size.height)
                                )
                                model.updateTheme(next)
                            }
                            .font(.footnote)
                        }
                        .padding(.vertical, 4)
                    }
                    if model.theme.backgroundImageFileName != nil {
                        Button("背景画像を外す", role: .destructive) {
                            var next = model.theme
                            next.backgroundImageFileName = nil
                            next.backgroundImageCrop = .full
                            next.backgroundMode = .solid
                            model.themeBackgroundImage = nil
                            model.themeBackgroundCroppedImage = nil
                            model.updateTheme(next)
                            photoItem = nil
                        }
                    }
                }
                HStack {
                    Text("背景の明るさ")
                    Slider(value: themeBinding(\.backgroundBrightness), in: 0...1, step: 0.05)
                    Text("\(Int((model.theme.backgroundBrightness * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Text("0% が暗い、100% が元の明るさです。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("キーの色と枠線") {
                Toggle("キーの背景", isOn: themeBinding(\.keyBackgroundEnabled))
                ColorPicker("キーの背景色", selection: colorBinding(\.keyBackgroundColor), supportsOpacity: true)
                ColorPicker("キーの文字色", selection: colorBinding(\.keyTextColor), supportsOpacity: true)
                Toggle("キーの枠線", isOn: themeBinding(\.keyBorderEnabled))
                ColorPicker("キーの枠線の色", selection: colorBinding(\.keyBorderColor), supportsOpacity: true)
                Toggle("英数字以外のキーの背景", isOn: themeBinding(\.specialKeyBackgroundEnabled))
                ColorPicker("英数字以外のキーの背景色", selection: colorBinding(\.specialKeyBackgroundColor), supportsOpacity: true)
                ColorPicker("英数字以外のキーの文字色", selection: colorBinding(\.specialKeyTextColor), supportsOpacity: true)
                Toggle("英数字以外のキーの枠線", isOn: themeBinding(\.specialKeyBorderEnabled))
                ColorPicker("英数字以外のキーの枠線色", selection: colorBinding(\.specialKeyBorderColor), supportsOpacity: true)
            }

            Section("キーポップアップ") {
                ColorPicker("ポップアップの背景色", selection: colorBinding(\.popupBackgroundColor), supportsOpacity: true)
                ColorPicker("ポップアップの文字色", selection: colorBinding(\.popupTextColor), supportsOpacity: true)
                HStack {
                    Text("ポップアップの大きさ")
                    Slider(value: themeBinding(\.popupSize), in: 0.6...1.6, step: 0.05)
                    Text("\(Int((model.theme.popupSize * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            Section("キーボードの高さ") {
                HStack {
                    Text("サイズ倍率")
                    Slider(value: themeBinding(\.keyboardHeightScale), in: CoreConfig.minKeyboardHeightScale...CoreConfig.maxKeyboardHeightScale, step: 0.05)
                    Text("\(Int((model.theme.keyboardHeightScale * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    ForEach([("小", 0.85), ("標準", 1.0), ("大", 1.15), ("特大", 1.30)], id: \.0) { preset in
                        if abs(model.theme.keyboardHeightScale - preset.1) < 0.01 {
                            Button(preset.0) {
                                var next = model.theme
                                next.keyboardHeightScale = preset.1
                                model.updateTheme(next)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        } else {
                            Button(preset.0) {
                                var next = model.theme
                                next.keyboardHeightScale = preset.1
                                model.updateTheme(next)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                Text("変更は次にキーボードを表示したときから反映されます。設定をキーボードと共有するには「フルアクセスを許可」をオンにしてください。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("キーの配置 (ドラッグアンドドロップ)") {
                KeyLayoutVisualEditor(
                    model: model,
                    layout: previewLayout,
                    originLetterLayout: previewOriginLayout
                )
                Text("光っているキーをドラッグして動かせます。別の光っているキーの上に落とすとそのキーの前へ、キーボードの左右の余白に落とすとその行の左/右の端へ移動します。使わないキーは下の「非表示のキー」へドラッグしてください。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("テーマを初期設定に戻す", role: .destructive) {
                    model.resetTheme()
                    photoItem = nil
                }
            }
        }
        .navigationTitle("テーマとキー配置")
    }
}

/// 背景画像の表示領域を選ぶビューポート。ドラッグで移動、ピンチで拡大・縮小する。
private struct ThemeImageCropEditor: View {
    let image: UIImage
    @Binding var crop: ThemeImageCrop
    @State private var dragStart: ThemeImageCrop?
    @State private var zoomStart: ThemeImageCrop?

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Color.black
                let scaleX = geometry.size.width / CGFloat(max(0.001, crop.width))
                let scaleY = geometry.size.height / CGFloat(max(0.001, crop.height))
                Image(uiImage: image)
                    .resizable()
                    .frame(width: scaleX, height: scaleY)
                    .offset(x: -CGFloat(crop.x) * scaleX, y: -CGFloat(crop.y) * scaleY)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStart == nil { dragStart = crop }
                        guard let start = dragStart else { return }
                        let dx = Double(value.translation.width / max(1, geometry.size.width)) * start.width
                        let dy = Double(value.translation.height / max(1, geometry.size.height)) * start.height
                        crop = start.moved(dx: dx, dy: dy)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { scale in
                        if zoomStart == nil { zoomStart = crop }
                        guard let start = zoomStart else { return }
                        crop = start.zoomed(
                            by: Double(scale),
                            imageWidth: Double(image.size.width),
                            imageHeight: Double(image.size.height)
                        )
                    }
                    .onEnded { _ in zoomStart = nil }
            )
        }
        .aspectRatio(ThemeImageCrop.keyboardAspectRatio, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.secondary.opacity(0.35), lineWidth: 1)
        )
    }
}

/// キー配置のドラッグアンドドロップ編集。行の左右と「非表示のキー」のあいだでキーを動かす。
/// プレビューと同じ実際のキーボードの上で、動かせるキーを光らせてドラッグアンドドロップするエディタ。
private struct KeyLayoutVisualEditor: View {
    @ObservedObject var model: SettingsViewModel
    let layout: LayoutId
    let originLetterLayout: LayoutId

    private var editorHeight: CGFloat {
        let base = CoreConfig.preferredKeyboardHeight(
            width: 390,
            isPadFullWidth: false,
            scale: model.theme.keyboardHeightScale
        )
        return CGFloat(max(180, min(380, base - 40)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geometry in
                let gridBounds = CGRect(
                    x: 4,
                    y: 4,
                    width: max(0, geometry.size.width - 8),
                    height: max(0, geometry.size.height - 10)
                )
                let spec = KeyLayouts.layout(
                    for: layout,
                    needsGlobeKey: true,
                    originLetterLayout: originLetterLayout,
                    enterLabel: "改行",
                    includeDismissKey: false,
                    layoutConfig: model.theme.keyboardLayout
                )
                let frames = KeyboardLayoutGeometry.keyFrames(for: spec, in: gridBounds)

                ZStack(alignment: .topLeading) {
                    KeyboardPreviewSurface(
                        theme: model.theme,
                        backgroundImage: model.themeBackgroundCroppedImage,
                        layout: layout,
                        originLetterLayout: originLetterLayout,
                        enterLabel: "改行",
                        needsGlobeKey: true,
                        shiftMode: .off
                    )
                    .frame(width: geometry.size.width, height: geometry.size.height)

                    ForEach(frames) { item in
                        if let key = ThemeConfigurableKey(keySpec: item.key) {
                            let config = model.theme.keyboardLayout[key]
                            RoundedRectangle(
                                cornerRadius: item.key.isAlphanumeric ? 8 : (spec.isPadStyle ? 11 : 8),
                                style: .continuous
                            )
                            .fill(Color.accentColor.opacity(0.16))
                            .overlay(
                                RoundedRectangle(
                                    cornerRadius: item.key.isAlphanumeric ? 8 : (spec.isPadStyle ? 11 : 8),
                                    style: .continuous
                                )
                                .stroke(Color.accentColor, lineWidth: 2)
                            )
                            .shadow(color: Color.accentColor.opacity(0.75), radius: 4)
                            .frame(width: item.frame.width, height: item.frame.height)
                            .position(x: item.frame.midX, y: item.frame.midY)
                            .contentShape(Rectangle())
                            .draggable(key.rawValue)
                            .dropDestination(for: String.self) { items, _ in
                                guard let raw = items.first,
                                      let dragged = ThemeConfigurableKey(rawValue: raw),
                                      dragged != key else { return true }
                                model.moveLayoutKey(
                                    dragged,
                                    toRow: config.clampedRow,
                                    align: config.align,
                                    before: key
                                )
                                return true
                            }
                            .accessibilityLabel(key.displayName)
                        }
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .contentShape(Rectangle())
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                )
                .dropDestination(for: String.self) { items, location in
                    guard let raw = items.first, let dragged = ThemeConfigurableKey(rawValue: raw) else { return false }
                    let relativeY = (location.y - gridBounds.minY) / max(1, gridBounds.height)
                    let row = min(3, max(0, Int(relativeY * 4)))
                    let align: ThemeKeyAlign = location.x < geometry.size.width / 2 ? .leading : .trailing
                    model.moveLayoutKey(dragged, toRow: row, align: align, before: nil)
                    return true
                }
            }
            .frame(height: editorHeight)

            Text("非表示のキー (ここへドラッグすると隠れます。ここからキーボードへドラッグすると戻ります)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            HiddenKeyDropTray(model: model)
        }
        .padding(.vertical, 4)
    }
}

private struct HiddenKeyDropTray: View {
    @ObservedObject var model: SettingsViewModel

    private var hiddenKeys: [ThemeConfigurableKey] {
        ThemeConfigurableKey.allCases.filter { !model.theme.keyboardLayout[$0].isEnabled }
    }

    var body: some View {
        KeyChipFlowLayout(spacing: 4) {
            ForEach(hiddenKeys, id: \.self) { key in
                KeyChip(model: model, key: key, isEnabled: false)
            }
            if hiddenKeys.isEmpty {
                Text("すべてのキーを表示しています")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 7)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 42, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.secondary.opacity(0.06)))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4]))
        )
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first, let dragged = ThemeConfigurableKey(rawValue: raw) else { return false }
            model.hideLayoutKey(dragged)
            return true
        }
    }
}

private struct KeyChip: View {
    @ObservedObject var model: SettingsViewModel
    let key: ThemeConfigurableKey
    let isEnabled: Bool

    var body: some View {
        Text(key.displayName)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(isEnabled ? model.theme.foregroundColor.swiftUIColor : Color.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isEnabled ? model.theme.keyBackgroundColor.swiftUIColor : Color.secondary.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(isEnabled ? model.theme.keyBorderColor.swiftUIColor : Color.secondary.opacity(0.3), lineWidth: 0.5)
            )
            .draggable(key.rawValue)
            .contextMenu {
                if isEnabled {
                    Button("非表示にする") { model.hideLayoutKey(key) }
                } else {
                    Button("表示する") { model.showLayoutKey(key) }
                }
            }
    }
}

/// ドラッグアンドドロップのキーを折り返して並べる簡易レイアウト。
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
