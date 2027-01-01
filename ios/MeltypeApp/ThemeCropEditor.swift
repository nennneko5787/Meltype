// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import MeltypeCoreKit
import SwiftUI
import UIKit

/// 背景画像の表示領域を選ぶエディタ。ピンチの中心を保って拡大・縮小し、ドラッグで移動する。
/// UIKit のジェスチャーを使うことで、SwiftUI の再描画でズームが戻らないようにする。
struct ThemeImageCropEditor: View {
    let image: UIImage
    @Binding var crop: ThemeImageCrop
    let aspectRatio: Double

    var body: some View {
        Color.clear
            .aspectRatio(CGFloat(aspectRatio), contentMode: .fit)
            .overlay(
                ThemeCropRepresentable(image: image, crop: $crop)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.secondary.opacity(0.35), lineWidth: 1)
            )
    }
}

private struct ThemeCropRepresentable: UIViewRepresentable {
    let image: UIImage
    @Binding var crop: ThemeImageCrop

    func makeCoordinator() -> Coordinator {
        Coordinator(crop: $crop)
    }

    func makeUIView(context: Context) -> ThemeCropUIView {
        let view = ThemeCropUIView(image: image)
        view.onCropChange = { newCrop in
            context.coordinator.setCrop(newCrop)
        }
        return view
    }

    func updateUIView(_ uiView: ThemeCropUIView, context: Context) {
        context.coordinator.crop = $crop
        uiView.configure(image: image, crop: crop)
    }

    final class Coordinator {
        var crop: Binding<ThemeImageCrop>

        init(crop: Binding<ThemeImageCrop>) {
            self.crop = crop
        }

        func setCrop(_ newCrop: ThemeImageCrop) {
            if crop.wrappedValue != newCrop {
                crop.wrappedValue = newCrop
            }
        }
    }
}

private final class ThemeCropUIView: UIView, UIGestureRecognizerDelegate {
    private let imageView = UIImageView()
    private var image: UIImage
    private var crop: ThemeImageCrop
    private var lastPanTranslation: CGPoint = .zero
    private var lastPinchScale: CGFloat = 1
    var onCropChange: ((ThemeImageCrop) -> Void)?

    init(image: UIImage) {
        self.image = image
        self.crop = .full
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        imageView.contentMode = .scaleToFill
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)
        imageView.image = image

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        pan.maximumNumberOfTouches = 2
        addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(image: UIImage, crop: ThemeImageCrop) {
        let imageChanged = self.image !== image
        self.image = image
        if imageChanged {
            imageView.image = image
        }
        let clamped = crop.clamped()
        if self.crop != clamped {
            self.crop = clamped
            layoutImage()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutImage()
    }

    private func layoutImage() {
        guard bounds.width > 0, bounds.height > 0, image.size.width > 0, image.size.height > 0 else { return }
        let crop = crop.clamped()
        // ビューポートの縦横比と表示領域がずれていたら、中心を保って合わせる
        let viewportAspect = Double(bounds.width / bounds.height)
        let imageAspect = Double(image.size.width / image.size.height)
        let expectedHeight = crop.width * imageAspect / viewportAspect
        if abs(expectedHeight - crop.height) > 0.0005 {
            let conformed = crop.conformed(
                to: viewportAspect,
                imageWidth: Double(image.size.width),
                imageHeight: Double(image.size.height)
            )
            if conformed != crop {
                self.crop = conformed
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.onCropChange?(self.crop)
                }
            }
        }
        let shown = self.crop.clamped()
        let scale = bounds.width / (CGFloat(shown.width) * image.size.width)
        let displayWidth = image.size.width * scale
        let displayHeight = image.size.height * scale
        imageView.frame = CGRect(
            x: -CGFloat(shown.x) * displayWidth,
            y: -CGFloat(shown.y) * displayHeight,
            width: displayWidth,
            height: displayHeight
        )
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            lastPanTranslation = .zero
        case .changed:
            let translation = gesture.translation(in: self)
            let dx = Double(translation.x - lastPanTranslation.x) / Double(max(1, bounds.width)) * crop.width
            let dy = Double(translation.y - lastPanTranslation.y) / Double(max(1, bounds.height)) * crop.height
            lastPanTranslation = translation
            guard dx != 0 || dy != 0 else { return }
            apply(crop.moved(dx: dx, dy: dy))
        case .ended, .cancelled, .failed:
            lastPanTranslation = .zero
        default:
            break
        }
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            lastPinchScale = 1
        case .changed:
            let scale = gesture.scale
            guard scale > 0, lastPinchScale > 0 else { return }
            let delta = Double(scale / lastPinchScale)
            lastPinchScale = scale
            let location = gesture.location(in: self)
            let anchorU = Double(location.x / max(1, bounds.width))
            let anchorV = Double(location.y / max(1, bounds.height))
            let viewportAspect = Double(bounds.width / max(1, bounds.height))
            let next = crop.zoomed(
                by: delta,
                anchorU: anchorU,
                anchorV: anchorV,
                imageWidth: Double(image.size.width),
                imageHeight: Double(image.size.height),
                aspectRatio: viewportAspect
            )
            apply(next)
        case .ended, .cancelled, .failed:
            lastPinchScale = 1
        default:
            break
        }
    }

    private func apply(_ nextCrop: ThemeImageCrop) {
        let clamped = nextCrop.clamped()
        guard clamped != crop else { return }
        crop = clamped
        layoutImage()
        onCropChange?(clamped)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}


/// 背景画像の表示領域を調整する専用画面。フォーム (スクロール) の外に出すことで、
/// ドラッグしても画面全体がスクロールしないようにする。
struct BackgroundCropEditorView: View {
    @ObservedObject var model: SettingsViewModel
    @Environment(\.dismiss) private var dismiss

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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ドラッグで表示位置を移動、ピンチで拡大・縮小できます。背景は実際のキーボードと同じ縦横比で表示しています。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let image = model.themeBackgroundImage {
                ThemeImageCropEditor(image: image, crop: cropBinding, aspectRatio: keyboardAspectRatio)
                HStack {
                    Button("表示領域を中央に戻す") {
                        var next = model.theme
                        next.backgroundImageCrop = ThemeImageCrop.aspectFit(
                            imageWidth: Double(image.size.width),
                            imageHeight: Double(image.size.height),
                            aspectRatio: keyboardAspectRatio
                        )
                        model.updateTheme(next)
                    }
                    Spacer()
                }
            } else {
                Text("背景画像が選ばれていません。テーマ設定の「背景画像を選ぶ」から選んでください。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .navigationTitle("背景画像の表示領域")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("閉じる") { dismiss() }
            }
        }
    }
}
