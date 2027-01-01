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
    @State private var newThemeName = ""
    @State private var themeSaveMessage: String?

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

    private var keyboardAspectRatio: Double {
        SettingsViewModel.keyboardAspectRatio(scale: model.theme.keyboardHeightScale)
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
                    Color.clear
                        .aspectRatio(CGFloat(keyboardAspectRatio), contentMode: .fit)
                        .overlay(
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
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                        )
                }
                .padding(.vertical, 4)
            }

            Section("保存したテーマ") {
                HStack(spacing: 8) {
                    TextField("名前を付けて今のテーマを保存", text: $newThemeName)
                    Button("保存") {
                        if model.saveCurrentTheme(named: newThemeName) {
                            newThemeName = ""
                            themeSaveMessage = "テーマを保存しました。"
                        } else {
                            themeSaveMessage = model.errorMessage
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                if let themeSaveMessage {
                    Text(themeSaveMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if model.savedThemes.isEmpty {
                    Text("保存したテーマはまだありません。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.savedThemes) { saved in
                        HStack(alignment: .center, spacing: 10) {
                            SavedThemeThumbnail(saved: saved)
                                .frame(width: 104)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(saved.name)
                                    .font(.subheadline.weight(.medium))
                                Text(saved.theme.backgroundMode.displayName)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("読み込む") {
                                model.loadSavedTheme(saved)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Button {
                                model.deleteSavedTheme(saved)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                            .accessibilityLabel("保存したテーマを削除")
                        }
                    }
                }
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
                            ThemeImageCropEditor(image: image, crop: cropBinding, aspectRatio: keyboardAspectRatio)
                            Button("表示領域を中央に戻す") {
                                var next = model.theme
                                next.backgroundImageCrop = ThemeImageCrop.aspectFit(
                                    imageWidth: Double(image.size.width),
                                    imageHeight: Double(image.size.height),
                                    aspectRatio: keyboardAspectRatio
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
                NavigationLink {
                    KeyLayoutEditorView(model: model)
                } label: {
                    Label("キーの配置を編集", systemImage: "hand.draw")
                }
                Text("実際のキーボード表示の上で、光っているキーをドラッグして配置を変えられます。")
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


/// 保存したテーマのサムネイル (実際のキーボードのプレビュー)。
private struct SavedThemeThumbnail: View {
    let saved: SavedKeyboardTheme
    @State private var backgroundImage: UIImage?

    var body: some View {
        let ratio = SettingsViewModel.keyboardAspectRatio(scale: saved.theme.keyboardHeightScale)
        Color.clear
            .aspectRatio(CGFloat(ratio), contentMode: .fit)
            .overlay(
                KeyboardPreviewSurface(
                    theme: saved.theme,
                    backgroundImage: backgroundImage,
                    layout: .romaji,
                    originLetterLayout: .romaji,
                    enterLabel: "改行",
                    needsGlobeKey: true,
                    shiftMode: .off
                )
                .allowsHitTesting(false)
            )
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
            )
            .onAppear { loadImage() }
            .onChange(of: saved.id) { _ in loadImage() }
    }

    private func loadImage() {
        guard let fileName = saved.theme.backgroundImageFileName, !fileName.isEmpty else {
            backgroundImage = nil
            return
        }
        let url = CoreConfig.themeBackgroundImageURL(fileName: fileName, hasFullAccess: true)
        guard let original = UIImage(contentsOfFile: url.path) else {
            backgroundImage = nil
            return
        }
        backgroundImage = saved.theme.backgroundImageCrop.croppedImage(from: original)
    }
}
