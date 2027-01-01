// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import MeltypeCoreKit
import MeltypeKeyboardUI
import SwiftUI
import UIKit

/// 保存したテーマのサムネイル (実際のキーボードのプレビュー)。
struct SavedThemeThumbnail: View {
    let saved: SavedKeyboardTheme
    let reloadToken: Int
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
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
            )
            .onAppear { loadImage() }
            .onChange(of: saved.id) { _ in loadImage() }
            .onChange(of: saved.theme.backgroundImageFileName) { _ in loadImage() }
            .onChange(of: reloadToken) { _ in loadImage() }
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

/// ホームに横並びで表示する、保存したテーマのカード。タップで反映、三本点から編集・削除。
struct SavedThemeCard: View {
    let saved: SavedKeyboardTheme
    let isActive: Bool
    let reloadToken: Int
    let onApply: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onApply) {
                VStack(alignment: .leading, spacing: 8) {
                    SavedThemeThumbnail(saved: saved, reloadToken: reloadToken)
                        .frame(width: 240)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(saved.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(saved.theme.backgroundMode.displayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 240, alignment: .leading)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isActive ? Color.accentColor.opacity(0.10) : Color(uiColor: .secondarySystemGroupedBackground))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(
                            isActive ? Color.accentColor : Color.secondary.opacity(0.25),
                            lineWidth: isActive ? 2.5 : 1
                        )
                )
                .shadow(
                    color: isActive ? Color.accentColor.opacity(0.55) : .black.opacity(0.08),
                    radius: isActive ? 8 : 5,
                    x: 0,
                    y: isActive ? 0 : 2
                )
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .overlay(alignment: .topLeading) {
                if isActive {
                    Label("適用中", systemImage: "checkmark.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.accentColor))
                        .padding(16)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel(isActive ? "\(saved.name) のテーマ (適用中)" : "\(saved.name) のテーマを適用")

            Menu {
                Button {
                    onEdit()
                } label: {
                    Label("編集", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Label("削除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(.regularMaterial))
                    .overlay(Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 0.5))
                    .contentShape(Circle())
            }
            .fixedSize()
            .padding(16)
            .accessibilityLabel("\(saved.name) のメニュー")
        }
    }
}

/// テーマ一覧の一番右にある、新しいテーマを追加するカード。
struct AddThemeCard: View {
    let onAdd: () -> Void

    var body: some View {
        Button(action: onAdd) {
            VStack(spacing: 10) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 38))
                Text("テーマを追加")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(Color.accentColor)
            .frame(width: 140, height: 224)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.accentColor.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("テーマを追加")
    }
}
