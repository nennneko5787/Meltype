// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import MeltypeCoreKit
import MeltypeKeyboardUI
import PhotosUI
import SwiftUI
import UIKit

struct ThemeSettingsView: View {
    @ObservedObject var model: SettingsViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var themeName: String
    @State private var photoItem: PhotosPickerItem?
    @State private var photoError: String?
    @State private var previewLayout: LayoutId = .romaji
    @State private var previewOriginLayout: LayoutId = .romaji
    @State private var previewShift: ShiftMode = .off
    @State private var themeSaveMessage: String?
    @State private var showingCropEditor = false
    @State private var showingLayoutEditor = false

    init(model: SettingsViewModel, initialThemeName: String) {
        self.model = model
        _themeName = State(initialValue: initialThemeName)
    }

    private var isEditingSavedTheme: Bool {
        model.editingSavedThemeID != nil
    }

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

    private var keyboardAspectRatio: Double {
        SettingsViewModel.keyboardAspectRatio(scale: model.theme.keyboardHeightScale)
    }

    private func applyPreset(_ preset: KeyboardThemePreset) {
        var next = preset.theme
        next.keyboardLayouts = model.theme.keyboardLayouts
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
            Section("テーマ名") {
                TextField("テーマ名", text: $themeName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if isEditingSavedTheme {
                    if themeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("テーマ名は空にできません。")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    } else {
                        Text("名前を変えるとホームの一覧の表示も変わります。色・背景・キー配置などの変更は自動で保存されます。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("テーマ名を入力して、右上の「保存」でホームの一覧に追加します。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let themeSaveMessage {
                        Text(themeSaveMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }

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
                                keyCounts: model.keyCountMode == "Count" ? model.keyCounts : [:],
                                onAction: handlePreviewAction,
                                onSecondaryText: { text in
                                    model.sampleText += text
                                    previewShift.consumeAfterCharacter()
                                },
                                onSpaceSlide: { _ in },
                                onSpaceVerticalSwipe: togglePreviewLanguage
                            )
                            .overlay(alignment: .top) {
                                CandidateBarPreview(
                                    theme: model.theme,
                                    isJapanese: previewLayout != .qwerty,
                                    onSelectCandidate: { text in
                                        model.sampleText += text
                                        previewShift.consumeAfterCharacter()
                                    }
                                )
                            }
                        )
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
                    if model.themeBackgroundImage != nil {
                        Button {
                            showingCropEditor = true
                        } label: {
                            Label("表示領域を調整…", systemImage: "crop")
                        }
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
                if model.theme.keyBackgroundEnabled {
                    ColorPicker("キーの背景色", selection: colorBinding(\.keyBackgroundColor), supportsOpacity: true)
                }
                ColorPicker("キーの文字色", selection: colorBinding(\.keyTextColor), supportsOpacity: true)
                Toggle("キーの枠線", isOn: themeBinding(\.keyBorderEnabled))
                if model.theme.keyBorderEnabled {
                    ColorPicker("キーの枠線の色", selection: colorBinding(\.keyBorderColor), supportsOpacity: true)
                }
                Toggle("英数字以外のキーの背景", isOn: themeBinding(\.specialKeyBackgroundEnabled))
                if model.theme.specialKeyBackgroundEnabled {
                    ColorPicker("英数字以外のキーの背景色", selection: colorBinding(\.specialKeyBackgroundColor), supportsOpacity: true)
                }
                ColorPicker("英数字以外のキーの文字色", selection: colorBinding(\.specialKeyTextColor), supportsOpacity: true)
                Toggle("英数字以外のキーの枠線", isOn: themeBinding(\.specialKeyBorderEnabled))
                if model.theme.specialKeyBorderEnabled {
                    ColorPicker("英数字以外のキーの枠線色", selection: colorBinding(\.specialKeyBorderColor), supportsOpacity: true)
                }
            }

            Section("変換候補") {
                ColorPicker("変換候補の文字色", selection: colorBinding(\.candidateTextColor), supportsOpacity: true)
                Text("変換候補の候補バーと候補一覧の文字色です。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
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

            Section("キーボードの高さ・キーの間隔") {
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
                HStack {
                    Text("キーの間隔")
                    Slider(value: themeBinding(\.keySpacingScale), in: 0...2, step: 0.05)
                    Text("\(Int((model.theme.keySpacingScale * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Text("キーの間隔は 0% でキー同士がくっつき、100% が標準です。変更は次にキーボードを表示したときから反映されます。設定をキーボードと共有するには「フルアクセスを許可」をオンにしてください。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("キーの配置 (ドラッグアンドドロップ)") {
                Button {
                    showingLayoutEditor = true
                } label: {
                    Label("キーの配置を編集", systemImage: "hand.draw")
                }
                Text("日本語・英語・記号・記号2 の配列ごとに別々に設定できます。実際のキーボード表示の上で、光っているキーをドラッグして配置を変えられます。キーの上に落としたときだけ移動します。")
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
        .navigationTitle(isEditingSavedTheme ? "テーマを編集" : "テーマを追加")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("閉じる") { dismiss() }
            }
            if !isEditingSavedTheme {
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if model.saveCurrentTheme(named: themeName) {
                            dismiss()
                        } else {
                            themeSaveMessage = model.errorMessage
                        }
                    }
                    .disabled(themeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onAppear {
            model.reloadKeyCount()
        }
        .onChange(of: themeName) { newName in
            guard model.editingSavedThemeID != nil else { return }
            _ = model.updateEditingSavedThemeName(newName)
        }
        .fullScreenCover(isPresented: $showingCropEditor) {
            NavigationStack {
                BackgroundCropEditorView(model: model)
            }
        }
        .fullScreenCover(isPresented: $showingLayoutEditor) {
            NavigationStack {
                KeyLayoutEditorView(model: model)
            }
        }
    }
}


/// プレビューの上に出す、変換候補バーの見本。変換候補の文字色をその場で確かめるためのもの。
/// 実際の候補と同じく、タップするとプレビューの入力欄に候補の文字を入れる。
private struct CandidateBarPreview: View {
    let theme: KeyboardTheme
    let isJapanese: Bool
    let onSelectCandidate: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(isJapanese ? "あ  Meltype" : "A  Meltype")
                .font(.system(size: 12))
                .foregroundStyle(theme.secondaryCandidateTextColor.swiftUIColor)
            Spacer(minLength: 4)
            Button {
                onSelectCandidate(isJapanese ? "変換" : "Hello")
            } label: {
                Text(isJapanese ? "変換" : "Hello")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.candidateTextColor.swiftUIColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.keyBackgroundEnabled ? theme.keyBackgroundColor.swiftUIColor : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            Button {
                onSelectCandidate(isJapanese ? "へんかん" : "hello")
            } label: {
                Text(isJapanese ? "へんかん" : "hello")
                    .font(.system(size: 16))
                    .foregroundStyle(theme.candidateTextColor.swiftUIColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .padding(.top, 2)
    }
}
