// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import MeltypeCoreKit
import PhotosUI
import SwiftUI
import UIKit

struct ThemeSettingsView: View {
    @ObservedObject var model: SettingsViewModel
    @State private var photoItem: PhotosPickerItem?
    @State private var photoError: String?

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

    private func layoutBinding(_ key: ThemeConfigurableKey) -> Binding<ThemeKeyConfig> {
        Binding(
            get: { model.theme.keyboardLayout[key] },
            set: { config in
                var next = model.theme
                next.keyboardLayout[key] = config
                model.updateTheme(next)
            }
        )
    }

    private func applyPreset(_ preset: KeyboardThemePreset) {
        var next = preset.theme
        next.keyboardLayout = model.theme.keyboardLayout
        next.keyboardHeightScale = model.theme.keyboardHeightScale
        next.backgroundImageFileName = nil
        model.updateTheme(next)
        model.themeBackgroundImage = nil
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

            Section("プレビュー") {
                ThemePreviewCard(theme: model.theme, image: model.themeBackgroundImage)
                    .frame(height: 120)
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
                    if model.theme.backgroundImageFileName != nil {
                        Button("背景画像を外す", role: .destructive) {
                            var next = model.theme
                            next.backgroundImageFileName = nil
                            next.backgroundMode = .solid
                            model.updateTheme(next)
                            model.themeBackgroundImage = nil
                            photoItem = nil
                        }
                    }
                    if let photoError {
                        Text(photoError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                HStack {
                    Text("背景の明るさ")
                    Slider(value: themeBinding(\.backgroundBrightness), in: -0.6...0.6, step: 0.05)
                    Text("\(Int((model.theme.backgroundBrightness * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            Section("キーの色と枠線") {
                Toggle("キーの背景", isOn: themeBinding(\.keyBackgroundEnabled))
                ColorPicker("キーの背景色", selection: colorBinding(\.keyBackgroundColor), supportsOpacity: true)
                Toggle("キーの枠線", isOn: themeBinding(\.keyBorderEnabled))
                ColorPicker("キーの枠線の色", selection: colorBinding(\.keyBorderColor), supportsOpacity: true)
                Toggle("英数字以外のキーの背景", isOn: themeBinding(\.specialKeyBackgroundEnabled))
                ColorPicker("英数字以外のキーの背景色", selection: colorBinding(\.specialKeyBackgroundColor), supportsOpacity: true)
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

            Section("キーの配置") {
                ForEach(ThemeConfigurableKey.allCases) { key in
                    let config = layoutBinding(key)
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(key.displayName, isOn: config.isEnabled)
                        if config.wrappedValue.isEnabled {
                            HStack {
                                Picker("行", selection: config.row) {
                                    ForEach(0..<4, id: \.self) { row in
                                        Text("\(row + 1)行目").tag(row)
                                    }
                                }
                                .pickerStyle(.menu)
                                Picker("寄せ", selection: config.align) {
                                    ForEach(ThemeKeyAlign.allCases, id: \.self) { align in
                                        Text(align.displayName).tag(align)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }
                            HStack {
                                Text("並び順")
                                Spacer()
                                Stepper("\(config.wrappedValue.order + 1)", value: config.order, in: 0...7)
                                    .labelsHidden()
                                Text("\(config.wrappedValue.order + 1)")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 18, alignment: .trailing)
                            }
                        }
                    }
                }
                Text("「行」「寄せ (左/右)」「並び順」で、英数字キーの前後の位置を決めます。使わないキーはオフにできます。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("テーマを初期設定に戻す", role: .destructive) {
                    model.resetTheme()
                    model.themeBackgroundImage = nil
                    photoItem = nil
                }
            }
        }
        .navigationTitle("テーマとキー配置")
    }
}

private struct ThemePreviewCard: View {
    let theme: KeyboardTheme
    let image: UIImage?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                background(size: geometry.size)
                if theme.backgroundBrightness < 0 {
                    Color.black.opacity(min(0.85, -theme.backgroundBrightness))
                } else if theme.backgroundBrightness > 0 {
                    Color.white.opacity(min(0.85, theme.backgroundBrightness))
                }
                HStack(spacing: 6) {
                    ForEach(["q", "w", "e", "r"], id: \.self) { label in
                        Text(label)
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(theme.foregroundColor.swiftUIColor)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(theme.keyBackgroundEnabled ? theme.keyBackgroundColor.swiftUIColor : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(theme.keyBorderEnabled ? theme.keyBorderColor.swiftUIColor : Color.clear, lineWidth: 0.5)
                            )
                    }
                    Text("123")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.foregroundColor.swiftUIColor)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(theme.specialKeyBackgroundEnabled ? theme.specialKeyBackgroundColor.swiftUIColor : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(theme.specialKeyBorderEnabled ? theme.specialKeyBorderColor.swiftUIColor : Color.clear, lineWidth: 0.5)
                        )
                }
                .padding(10)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func background(size: CGSize) -> some View {
        switch theme.backgroundMode {
        case .solid:
            theme.backgroundColor.swiftUIColor
        case .gradient:
            let radians = theme.gradientAngle * .pi / 180
            let dx = cos(radians) / 2
            let dy = sin(radians) / 2
            LinearGradient(
                colors: [theme.gradientStartColor.swiftUIColor, theme.gradientEndColor.swiftUIColor],
                startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)
            )
        case .image:
            if let image {
                Image(uiImage: image).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped()
            } else {
                theme.gradientStartColor.swiftUIColor
            }
        }
    }
}
