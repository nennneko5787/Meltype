// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

#if canImport(SwiftUI)
import SwiftUI

extension RGBAColor {
    public var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}
#endif

#if canImport(SwiftUI) && canImport(UIKit)
import UIKit

extension RGBAColor {
    public var uiColor: UIColor {
        UIColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    public init(_ color: Color) {
        let uiColor = UIColor(color)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        if !uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha),
           !uiColor.getWhite(&red, alpha: &alpha) {
            red = 0
            green = 0
            blue = 0
            alpha = 1
        }
        self.init(red: Double(red), green: Double(green), blue: Double(blue), alpha: Double(alpha))
    }
}
#endif

#if canImport(SwiftUI) && canImport(UIKit)
extension ThemeImageCrop {
    /// 背景画像から表示領域を切り出した UIImage を作る。失敗したら nil。
    public func croppedImage(from image: UIImage) -> UIImage? {
        let crop = clamped()
        let imageWidth = image.size.width
        let imageHeight = image.size.height
        guard imageWidth > 0, imageHeight > 0 else { return nil }
        let rect = CGRect(
            x: CGFloat(crop.x) * imageWidth,
            y: CGFloat(crop.y) * imageHeight,
            width: CGFloat(crop.width) * imageWidth,
            height: CGFloat(crop.height) * imageHeight
        ).integral
        guard rect.width >= 1, rect.height >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: rect.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(x: -rect.minX, y: -rect.minY, width: imageWidth, height: imageHeight))
        }
    }
}
#endif
