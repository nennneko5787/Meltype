// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

import Foundation

/// テーマの色。SwiftUI / UIKit の色には変換してから使う (Core は Foundation だけに依存させる)。
public struct RGBAColor: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = min(1, max(0, red))
        self.green = min(1, max(0, green))
        self.blue = min(1, max(0, blue))
        self.alpha = min(1, max(0, alpha))
    }

    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    public func withAlpha(_ alpha: Double) -> RGBAColor {
        RGBAColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    /// 見た目の明るさ (0 黒 〜 1 白)。文字色を決めるのに使う。
    public var luminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// 背景の上に重ねたときの色。
    public func blended(over background: RGBAColor) -> RGBAColor {
        RGBAColor(
            red: red * alpha + background.red * (1 - alpha),
            green: green * alpha + background.green * (1 - alpha),
            blue: blue * alpha + background.blue * (1 - alpha),
            alpha: 1
        )
    }

    public var contrastingTextColor: RGBAColor {
        luminance > 0.58 ? RGBAColor(hex: 0x111111) : RGBAColor(hex: 0xFFFFFF)
    }

    public static let clear = RGBAColor(red: 0, green: 0, blue: 0, alpha: 0)
}

/// キーボードの背景の種類。
public enum KeyboardThemeBackgroundMode: String, Codable, CaseIterable, Sendable, Hashable {
    case solid
    case gradient
    case image

    public var displayName: String {
        switch self {
        case .solid: "単色"
        case .gradient: "グラデーション"
        case .image: "画像"
        }
    }
}

/// テーマで位置と表示を変えられるキー。
public enum ThemeConfigurableKey: String, Codable, CaseIterable, Sendable, Identifiable, Hashable {
    case language
    case symbols
    case globe
    case comma
    case period
    case enter
    case delete
    case emoji
    case shift
    case symbolPage1
    case symbolPage2

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .language: "アルファベット切り替え"
        case .symbols: "記号切り替え"
        case .globe: "キーボード切り替え"
        case .comma: "「、」"
        case .period: "「。」"
        case .enter: "確定・改行"
        case .delete: "一字削除"
        case .emoji: "絵文字"
        case .shift: "シフト"
        case .symbolPage1: "「123」"
        case .symbolPage2: "「#+=」"
        }
    }

    /// その配列で表示できる設定可能なキーか。シフトは文字配列だけ、記号ページの切り替えはそれぞれの記号ページだけにある。
    public func isAvailable(in layout: LayoutId) -> Bool {
        switch self {
        case .shift: layout == .romaji || layout == .qwerty
        case .symbolPage1: layout == .symbols2
        case .symbolPage2: layout == .symbols
        case .language, .symbols, .globe, .comma, .period, .enter, .delete, .emoji:
            true
        }
    }

    /// 配置されたキー (KeySpec) がどの設定できるキーかを返す。英数字やスペースなどは nil。
    public init?(keySpec: KeySpec) {
        switch keySpec.id {
        case "lang": self = .language
        case "sym", "back": self = .symbols
        case "globe": self = .globe
        case "comma": self = .comma
        case "period": self = .period
        case "enter": self = .enter
        case "del": self = .delete
        case "emoji": self = .emoji
        case "shift": self = .shift
        case "sym1": self = .symbolPage1
        case "sym2": self = .symbolPage2
        default: return nil
        }
    }
}

/// キーをその行の左寄せ (英数字の前) に置くか、右寄せ (英数字の後) に置くか。
public enum ThemeKeyAlign: String, Codable, CaseIterable, Sendable, Hashable {
    case leading
    case trailing

    public var displayName: String {
        switch self {
        case .leading: "左"
        case .trailing: "右"
        }
    }
}

public struct ThemeKeyConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    /// 0 が 1 行目、3 が 4 行目。
    public var row: Int
    public var align: ThemeKeyAlign
    /// 同じ行・同じ寄せのなかでの並び順 (小さいほど先)。
    public var order: Int

    public init(isEnabled: Bool = true, row: Int = 3, align: ThemeKeyAlign = .leading, order: Int = 0) {
        self.isEnabled = isEnabled
        self.row = min(3, max(0, row))
        self.align = align
        self.order = max(0, order)
    }

    public var clampedRow: Int { min(3, max(0, row)) }
}

/// テーマで変えられるキーの配置。既定は今の iPhone 配列に絵文字キーを足したもの。
public struct ThemeKeyboardLayout: Codable, Equatable, Sendable {
    public var language: ThemeKeyConfig
    public var symbols: ThemeKeyConfig
    public var globe: ThemeKeyConfig
    public var comma: ThemeKeyConfig
    public var period: ThemeKeyConfig
    public var enter: ThemeKeyConfig
    public var delete: ThemeKeyConfig
    public var emoji: ThemeKeyConfig
    public var shift: ThemeKeyConfig
    public var symbolPage1: ThemeKeyConfig
    public var symbolPage2: ThemeKeyConfig

    public init(
        language: ThemeKeyConfig = ThemeKeyConfig(isEnabled: true, row: 3, align: .leading, order: 2),
        symbols: ThemeKeyConfig = ThemeKeyConfig(isEnabled: true, row: 3, align: .leading, order: 0),
        globe: ThemeKeyConfig = ThemeKeyConfig(isEnabled: true, row: 3, align: .leading, order: 1),
        comma: ThemeKeyConfig = ThemeKeyConfig(isEnabled: true, row: 3, align: .leading, order: 3),
        period: ThemeKeyConfig = ThemeKeyConfig(isEnabled: true, row: 3, align: .trailing, order: 0),
        enter: ThemeKeyConfig = ThemeKeyConfig(isEnabled: true, row: 3, align: .trailing, order: 1),
        delete: ThemeKeyConfig = ThemeKeyConfig(isEnabled: true, row: 2, align: .trailing, order: 0),
        emoji: ThemeKeyConfig = ThemeKeyConfig(isEnabled: true, row: 3, align: .leading, order: 4),
        shift: ThemeKeyConfig = ThemeKeyConfig(isEnabled: true, row: 2, align: .leading, order: 0),
        symbolPage1: ThemeKeyConfig = ThemeKeyConfig(isEnabled: true, row: 2, align: .leading, order: 0),
        symbolPage2: ThemeKeyConfig = ThemeKeyConfig(isEnabled: true, row: 2, align: .leading, order: 0)
    ) {
        self.language = language
        self.symbols = symbols
        self.globe = globe
        self.comma = comma
        self.period = period
        self.enter = enter
        self.delete = delete
        self.emoji = emoji
        self.shift = shift
        self.symbolPage1 = symbolPage1
        self.symbolPage2 = symbolPage2
    }

    private enum CodingKeys: String, CodingKey {
        case language, symbols, globe, comma, period, enter, delete, emoji
        case shift, symbolPage1, symbolPage2
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = ThemeKeyboardLayout()
        language = try c.decodeIfPresent(ThemeKeyConfig.self, forKey: .language) ?? base.language
        symbols = try c.decodeIfPresent(ThemeKeyConfig.self, forKey: .symbols) ?? base.symbols
        globe = try c.decodeIfPresent(ThemeKeyConfig.self, forKey: .globe) ?? base.globe
        comma = try c.decodeIfPresent(ThemeKeyConfig.self, forKey: .comma) ?? base.comma
        period = try c.decodeIfPresent(ThemeKeyConfig.self, forKey: .period) ?? base.period
        enter = try c.decodeIfPresent(ThemeKeyConfig.self, forKey: .enter) ?? base.enter
        delete = try c.decodeIfPresent(ThemeKeyConfig.self, forKey: .delete) ?? base.delete
        emoji = try c.decodeIfPresent(ThemeKeyConfig.self, forKey: .emoji) ?? base.emoji
        shift = try c.decodeIfPresent(ThemeKeyConfig.self, forKey: .shift) ?? base.shift
        symbolPage1 = try c.decodeIfPresent(ThemeKeyConfig.self, forKey: .symbolPage1) ?? base.symbolPage1
        symbolPage2 = try c.decodeIfPresent(ThemeKeyConfig.self, forKey: .symbolPage2) ?? base.symbolPage2
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(language, forKey: .language)
        try c.encode(symbols, forKey: .symbols)
        try c.encode(globe, forKey: .globe)
        try c.encode(comma, forKey: .comma)
        try c.encode(period, forKey: .period)
        try c.encode(enter, forKey: .enter)
        try c.encode(delete, forKey: .delete)
        try c.encode(emoji, forKey: .emoji)
        try c.encode(shift, forKey: .shift)
        try c.encode(symbolPage1, forKey: .symbolPage1)
        try c.encode(symbolPage2, forKey: .symbolPage2)
    }

    public static let `default` = ThemeKeyboardLayout()

    public subscript(key: ThemeConfigurableKey) -> ThemeKeyConfig {
        get {
            switch key {
            case .language: language
            case .symbols: symbols
            case .globe: globe
            case .comma: comma
            case .period: period
            case .enter: enter
            case .delete: delete
            case .emoji: emoji
            case .shift: shift
            case .symbolPage1: symbolPage1
            case .symbolPage2: symbolPage2
            }
        }
        set {
            switch key {
            case .language: language = newValue
            case .symbols: symbols = newValue
            case .globe: globe = newValue
            case .comma: comma = newValue
            case .period: period = newValue
            case .enter: enter = newValue
            case .delete: delete = newValue
            case .emoji: emoji = newValue
            case .shift: shift = newValue
            case .symbolPage1: symbolPage1 = newValue
            case .symbolPage2: symbolPage2 = newValue
            }
        }
    }
}

/// 配列 (日本語・英語・記号・記号2) ごとのキー配置。配列ごとに別々に編集できる。
public struct ThemeKeyboardLayouts: Codable, Equatable, Sendable {
    public var romaji: ThemeKeyboardLayout
    public var qwerty: ThemeKeyboardLayout
    public var symbols: ThemeKeyboardLayout
    public var symbols2: ThemeKeyboardLayout

    public init(
        romaji: ThemeKeyboardLayout = .default,
        qwerty: ThemeKeyboardLayout = .default,
        symbols: ThemeKeyboardLayout = .default,
        symbols2: ThemeKeyboardLayout = .default
    ) {
        self.romaji = romaji
        self.qwerty = qwerty
        self.symbols = symbols
        self.symbols2 = symbols2
    }

    public static let `default` = ThemeKeyboardLayouts()

    private enum CodingKeys: String, CodingKey {
        case romaji, qwerty, symbols, symbols2
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        romaji = try c.decodeIfPresent(ThemeKeyboardLayout.self, forKey: .romaji) ?? .default
        qwerty = try c.decodeIfPresent(ThemeKeyboardLayout.self, forKey: .qwerty) ?? .default
        symbols = try c.decodeIfPresent(ThemeKeyboardLayout.self, forKey: .symbols) ?? .default
        symbols2 = try c.decodeIfPresent(ThemeKeyboardLayout.self, forKey: .symbols2) ?? .default
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(romaji, forKey: .romaji)
        try c.encode(qwerty, forKey: .qwerty)
        try c.encode(symbols, forKey: .symbols)
        try c.encode(symbols2, forKey: .symbols2)
    }

    public subscript(layout: LayoutId) -> ThemeKeyboardLayout {
        get {
            switch layout {
            case .romaji: romaji
            case .qwerty: qwerty
            case .symbols: symbols
            case .symbols2: symbols2
            }
        }
        set {
            switch layout {
            case .romaji: romaji = newValue
            case .qwerty: qwerty = newValue
            case .symbols: symbols = newValue
            case .symbols2: symbols2 = newValue
            }
        }
    }
}

/// 背景画像の表示領域 (元の画像に対する 0〜1 の正規化した矩形)。トリムした箇所をキーボードの背景に敷く。
public struct ThemeImageCrop: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    /// プレビューとキーボードの背景の縦横比 (幅 / 高さ)。
    public static let keyboardAspectRatio: Double = 1.4

    public init(x: Double = 0, y: Double = 0, width: Double = 1, height: Double = 1) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let full = ThemeImageCrop()

    public var isFull: Bool {
        abs(x) < 0.0001 && abs(y) < 0.0001 && abs(width - 1) < 0.0001 && abs(height - 1) < 0.0001
    }

    /// 画像全体を、指定した縦横比の領域に切り抜くときの中央の矩形。
    public static func aspectFit(imageWidth: Double, imageHeight: Double, aspectRatio: Double = ThemeImageCrop.keyboardAspectRatio) -> ThemeImageCrop {
        guard imageWidth > 0, imageHeight > 0, aspectRatio > 0 else { return .full }
        let imageAspect = imageWidth / imageHeight
        let w: Double
        let h: Double
        if imageAspect > aspectRatio {
            h = 1
            w = aspectRatio / imageAspect
        } else {
            w = 1
            h = imageAspect / aspectRatio
        }
        return ThemeImageCrop(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h).clamped()
    }

    public func clamped() -> ThemeImageCrop {
        let w = min(1, max(0.03, width))
        let h = min(1, max(0.03, height))
        let nx = min(1 - w, max(0, x))
        let ny = min(1 - h, max(0, y))
        return ThemeImageCrop(x: nx, y: ny, width: w, height: h)
    }

    /// 表示領域を動かす (dx, dy は画像に対する正規化した量。右へドラッグすると画像が右へ動く)。
    public func moved(dx: Double, dy: Double) -> ThemeImageCrop {
        var next = self
        next.x -= dx
        next.y -= dy
        return next.clamped()
    }

    /// 表示領域を、指定したピンチの中心 (ビューポートに対する 0〜1 の位置) を保ったまま拡大・縮小する。
    /// scale > 1 で拡大。縦横比は画像とビューポートから保つ。
    public func zoomed(
        by scale: Double,
        anchorU: Double = 0.5,
        anchorV: Double = 0.5,
        imageWidth: Double,
        imageHeight: Double,
        aspectRatio: Double = ThemeImageCrop.keyboardAspectRatio
    ) -> ThemeImageCrop {
        guard scale > 0, imageWidth > 0, imageHeight > 0, aspectRatio > 0 else { return self }
        let imageAspect = imageWidth / imageHeight
        let maxWidth = min(1, aspectRatio / imageAspect)
        let minWidth = max(0.03, maxWidth / 10)
        let newWidth = min(maxWidth, max(minWidth, width / scale))
        let newHeight = min(1, newWidth * imageAspect / aspectRatio)
        let u = min(1, max(0, anchorU))
        let v = min(1, max(0, anchorV))
        let anchorX = x + width * u
        let anchorY = y + height * v
        return ThemeImageCrop(
            x: anchorX - newWidth * u,
            y: anchorY - newHeight * v,
            width: newWidth,
            height: newHeight
        ).clamped()
    }

    /// ビューポートの縦横比が変わったときに、中心を保って表示領域の縦横比を合わせる。
    public func conformed(to aspectRatio: Double, imageWidth: Double, imageHeight: Double) -> ThemeImageCrop {
        guard width > 0, height > 0, imageWidth > 0, imageHeight > 0, aspectRatio > 0 else { return self }
        let imageAspect = imageWidth / imageHeight
        let maxWidth = min(1, aspectRatio / imageAspect)
        let newWidth = min(max(0.03, width), maxWidth)
        let newHeight = min(1, newWidth * imageAspect / aspectRatio)
        let centerX = x + width / 2
        let centerY = y + height / 2
        return ThemeImageCrop(
            x: centerX - newWidth / 2,
            y: centerY - newHeight / 2,
            width: newWidth,
            height: newHeight
        ).clamped()
    }
}

/// 名前を付けて保存したテーマ。
public struct SavedKeyboardTheme: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var theme: KeyboardTheme

    public init(id: String = UUID().uuidString, name: String, theme: KeyboardTheme) {
        self.id = id
        self.name = name
        self.theme = theme
    }
}

/// キーボードの着せ替え。背景・キーの色と枠線・ポップアップ・高さ・キーの配置をまとめて持つ。
public struct KeyboardTheme: Codable, Equatable, Sendable {
    public var backgroundMode: KeyboardThemeBackgroundMode
    public var backgroundColor: RGBAColor
    public var gradientStartColor: RGBAColor
    public var gradientEndColor: RGBAColor
    /// グラデーションの向き (度。0 が左から右、90 が上から下)。
    public var gradientAngle: Double
    public var backgroundImageFileName: String?
    /// 背景画像の表示領域 (トリムする箇所)。
    public var backgroundImageCrop: ThemeImageCrop
    /// 背景の明るさ (0 真っ暗 〜 1 元の明るさ、0〜100%)。
    public var backgroundBrightness: Double
    public var keyboardHeightScale: Double
    /// キーの間隔の倍率 (0 で隣り合う 〜 2 で 2 倍。1 が標準)。
    public var keySpacingScale: Double

    public var keyBackgroundEnabled: Bool
    public var keyBackgroundColor: RGBAColor
    public var keyTextColor: RGBAColor
    public var keyBorderEnabled: Bool
    public var keyBorderColor: RGBAColor

    public var specialKeyBackgroundEnabled: Bool
    public var specialKeyBackgroundColor: RGBAColor
    public var specialKeyTextColor: RGBAColor
    public var specialKeyBorderEnabled: Bool
    public var specialKeyBorderColor: RGBAColor

    public var popupBackgroundColor: RGBAColor
    public var popupTextColor: RGBAColor
    public var popupSize: Double

    /// 変換候補 (候補バー・候補一覧) の文字色。
    public var candidateTextColor: RGBAColor

    public var keyboardLayouts: ThemeKeyboardLayouts

    public init() {
        backgroundMode = .solid
        backgroundColor = RGBAColor(hex: 0x1B1D24, alpha: 0.96)
        gradientStartColor = RGBAColor(hex: 0x0F2027)
        gradientEndColor = RGBAColor(hex: 0x203A43)
        gradientAngle = 135
        backgroundImageFileName = nil
        backgroundImageCrop = .full
        backgroundBrightness = 1
        keyboardHeightScale = 1
        keySpacingScale = 1
        keyBackgroundEnabled = true
        keyBackgroundColor = RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.20)
        keyTextColor = RGBAColor(hex: 0xFFFFFF)
        keyBorderEnabled = true
        keyBorderColor = RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.16)
        specialKeyBackgroundEnabled = true
        specialKeyBackgroundColor = RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.14)
        specialKeyTextColor = RGBAColor(hex: 0xFFFFFF)
        specialKeyBorderEnabled = true
        specialKeyBorderColor = RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.16)
        popupBackgroundColor = RGBAColor(hex: 0x2C2C2E)
        popupTextColor = RGBAColor(hex: 0xFFFFFF)
        popupSize = 1
        candidateTextColor = RGBAColor(hex: 0xFFFFFF)
        keyboardLayouts = .default
    }

    private enum CodingKeys: String, CodingKey {
        case backgroundMode, backgroundColor, gradientStartColor, gradientEndColor, gradientAngle
        case backgroundImageFileName, backgroundImageCrop, backgroundBrightness, brightnessPercent, keyboardHeightScale, keySpacingScale
        case keyBackgroundEnabled, keyBackgroundColor, keyTextColor, keyBorderEnabled, keyBorderColor
        case specialKeyBackgroundEnabled, specialKeyBackgroundColor, specialKeyTextColor, specialKeyBorderEnabled, specialKeyBorderColor
        case popupBackgroundColor, popupTextColor, popupSize, candidateTextColor, keyboardLayouts
        // 前の版は配列ごとに分かれていない 1 つの配置を keyboardLayout に保存していた。
        case keyboardLayout
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = KeyboardTheme()
        backgroundMode = try c.decodeIfPresent(KeyboardThemeBackgroundMode.self, forKey: .backgroundMode) ?? base.backgroundMode
        backgroundColor = try c.decodeIfPresent(RGBAColor.self, forKey: .backgroundColor) ?? base.backgroundColor
        gradientStartColor = try c.decodeIfPresent(RGBAColor.self, forKey: .gradientStartColor) ?? base.gradientStartColor
        gradientEndColor = try c.decodeIfPresent(RGBAColor.self, forKey: .gradientEndColor) ?? base.gradientEndColor
        gradientAngle = try c.decodeIfPresent(Double.self, forKey: .gradientAngle) ?? base.gradientAngle
        backgroundImageFileName = try c.decodeIfPresent(String.self, forKey: .backgroundImageFileName)
        backgroundImageCrop = try c.decodeIfPresent(ThemeImageCrop.self, forKey: .backgroundImageCrop) ?? base.backgroundImageCrop
        let rawBrightness = try c.decodeIfPresent(Double.self, forKey: .backgroundBrightness)
        let isPercentBrightness = try c.decodeIfPresent(Bool.self, forKey: .brightnessPercent) ?? false
        if isPercentBrightness {
            backgroundBrightness = min(1, max(0, rawBrightness ?? 1))
        } else {
            // 前の版は -0.6〜0.6 の加算値だった (0 が元の明るさ)。0〜1 に直す。
            backgroundBrightness = min(1, max(0, 1 + (rawBrightness ?? 0)))
        }
        keyboardHeightScale = try c.decodeIfPresent(Double.self, forKey: .keyboardHeightScale) ?? base.keyboardHeightScale
        keySpacingScale = try c.decodeIfPresent(Double.self, forKey: .keySpacingScale) ?? base.keySpacingScale
        keyBackgroundEnabled = try c.decodeIfPresent(Bool.self, forKey: .keyBackgroundEnabled) ?? base.keyBackgroundEnabled
        keyBackgroundColor = try c.decodeIfPresent(RGBAColor.self, forKey: .keyBackgroundColor) ?? base.keyBackgroundColor
        let storedKeyTextColor = try c.decodeIfPresent(RGBAColor.self, forKey: .keyTextColor)
        keyTextColor = storedKeyTextColor ?? base.keyTextColor
        keyBorderEnabled = try c.decodeIfPresent(Bool.self, forKey: .keyBorderEnabled) ?? base.keyBorderEnabled
        keyBorderColor = try c.decodeIfPresent(RGBAColor.self, forKey: .keyBorderColor) ?? base.keyBorderColor
        specialKeyBackgroundEnabled = try c.decodeIfPresent(Bool.self, forKey: .specialKeyBackgroundEnabled) ?? base.specialKeyBackgroundEnabled
        specialKeyBackgroundColor = try c.decodeIfPresent(RGBAColor.self, forKey: .specialKeyBackgroundColor) ?? base.specialKeyBackgroundColor
        let storedSpecialKeyTextColor = try c.decodeIfPresent(RGBAColor.self, forKey: .specialKeyTextColor)
        specialKeyTextColor = storedSpecialKeyTextColor ?? base.specialKeyTextColor
        specialKeyBorderEnabled = try c.decodeIfPresent(Bool.self, forKey: .specialKeyBorderEnabled) ?? base.specialKeyBorderEnabled
        specialKeyBorderColor = try c.decodeIfPresent(RGBAColor.self, forKey: .specialKeyBorderColor) ?? base.specialKeyBorderColor
        popupBackgroundColor = try c.decodeIfPresent(RGBAColor.self, forKey: .popupBackgroundColor) ?? base.popupBackgroundColor
        popupTextColor = try c.decodeIfPresent(RGBAColor.self, forKey: .popupTextColor) ?? base.popupTextColor
        popupSize = try c.decodeIfPresent(Double.self, forKey: .popupSize) ?? base.popupSize
        let storedCandidateTextColor = try c.decodeIfPresent(RGBAColor.self, forKey: .candidateTextColor)
        candidateTextColor = storedCandidateTextColor ?? base.candidateTextColor
        if let layouts = try c.decodeIfPresent(ThemeKeyboardLayouts.self, forKey: .keyboardLayouts) {
            keyboardLayouts = layouts
        } else if let legacy = try c.decodeIfPresent(ThemeKeyboardLayout.self, forKey: .keyboardLayout) {
            keyboardLayouts = ThemeKeyboardLayouts(
                romaji: legacy,
                qwerty: legacy,
                symbols: legacy,
                symbols2: legacy
            )
        } else {
            keyboardLayouts = base.keyboardLayouts
        }

        // 文字色の設定が無かった版は、今までの自動の文字色 (背景とのコントラスト) を引き継ぐ。
        if storedKeyTextColor == nil {
            let background = keyBackgroundEnabled
                ? keyBackgroundColor.blended(over: representativeBackgroundColor)
                : representativeBackgroundColor
            keyTextColor = background.contrastingTextColor
        }
        if storedSpecialKeyTextColor == nil {
            let background = specialKeyBackgroundEnabled
                ? specialKeyBackgroundColor.blended(over: representativeBackgroundColor)
                : representativeBackgroundColor
            specialKeyTextColor = background.contrastingTextColor
        }
        // 変換候補の文字色が無かった版は、今までの自動の文字色 (背景とのコントラスト) を引き継ぐ。
        if storedCandidateTextColor == nil {
            candidateTextColor = representativeBackgroundColor.contrastingTextColor
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(backgroundMode, forKey: .backgroundMode)
        try c.encode(backgroundColor, forKey: .backgroundColor)
        try c.encode(gradientStartColor, forKey: .gradientStartColor)
        try c.encode(gradientEndColor, forKey: .gradientEndColor)
        try c.encode(gradientAngle, forKey: .gradientAngle)
        try c.encodeIfPresent(backgroundImageFileName, forKey: .backgroundImageFileName)
        try c.encode(backgroundImageCrop, forKey: .backgroundImageCrop)
        try c.encode(backgroundBrightness, forKey: .backgroundBrightness)
        try c.encode(true, forKey: .brightnessPercent)
        try c.encode(keyboardHeightScale, forKey: .keyboardHeightScale)
        try c.encode(keySpacingScale, forKey: .keySpacingScale)
        try c.encode(keyBackgroundEnabled, forKey: .keyBackgroundEnabled)
        try c.encode(keyBackgroundColor, forKey: .keyBackgroundColor)
        try c.encode(keyTextColor, forKey: .keyTextColor)
        try c.encode(keyBorderEnabled, forKey: .keyBorderEnabled)
        try c.encode(keyBorderColor, forKey: .keyBorderColor)
        try c.encode(specialKeyBackgroundEnabled, forKey: .specialKeyBackgroundEnabled)
        try c.encode(specialKeyBackgroundColor, forKey: .specialKeyBackgroundColor)
        try c.encode(specialKeyTextColor, forKey: .specialKeyTextColor)
        try c.encode(specialKeyBorderEnabled, forKey: .specialKeyBorderEnabled)
        try c.encode(specialKeyBorderColor, forKey: .specialKeyBorderColor)
        try c.encode(popupBackgroundColor, forKey: .popupBackgroundColor)
        try c.encode(popupTextColor, forKey: .popupTextColor)
        try c.encode(popupSize, forKey: .popupSize)
        try c.encode(candidateTextColor, forKey: .candidateTextColor)
        try c.encode(keyboardLayouts, forKey: .keyboardLayouts)
    }

    /// 背景の代表色 (候補バーや文字の色を決めるのに使う)。
    public var representativeBackgroundColor: RGBAColor {
        switch backgroundMode {
        case .solid:
            return backgroundColor
        case .gradient:
            return RGBAColor(
                red: (gradientStartColor.red + gradientEndColor.red) / 2,
                green: (gradientStartColor.green + gradientEndColor.green) / 2,
                blue: (gradientStartColor.blue + gradientEndColor.blue) / 2,
                alpha: (gradientStartColor.alpha + gradientEndColor.alpha) / 2
            )
        case .image:
            let value = min(1, max(0, 0.25 + 0.35 * backgroundBrightness))
            return RGBAColor(red: value, green: value, blue: value)
        }
    }

    public var foregroundColor: RGBAColor {
        representativeBackgroundColor.contrastingTextColor
    }

    public var secondaryForegroundColor: RGBAColor {
        foregroundColor.withAlpha(0.72)
    }

    public var secondaryCandidateTextColor: RGBAColor {
        candidateTextColor.withAlpha(0.72)
    }
}

public struct KeyboardThemePreset: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let theme: KeyboardTheme

    public init(id: String, name: String, theme: KeyboardTheme) {
        self.id = id
        self.name = name
        self.theme = theme
    }
}

extension KeyboardTheme {
    public static let presets: [KeyboardThemePreset] = {
        func make(
            id: String, name: String,
            start: RGBAColor, end: RGBAColor, angle: Double = 135,
            keyBg: RGBAColor, keyBorder: RGBAColor,
            specialBg: RGBAColor, specialBorder: RGBAColor,
            popupBg: RGBAColor, popupText: RGBAColor
        ) -> KeyboardThemePreset {
            var theme = KeyboardTheme()
            theme.backgroundMode = .gradient
            theme.gradientStartColor = start
            theme.gradientEndColor = end
            theme.gradientAngle = angle
            theme.keyBackgroundColor = keyBg
            theme.keyBorderColor = keyBorder
            theme.specialKeyBackgroundColor = specialBg
            theme.specialKeyBorderColor = specialBorder
            theme.popupBackgroundColor = popupBg
            theme.popupTextColor = popupText
            theme.keyTextColor = (theme.keyBackgroundEnabled
                ? theme.keyBackgroundColor.blended(over: theme.representativeBackgroundColor)
                : theme.representativeBackgroundColor).contrastingTextColor
            theme.specialKeyTextColor = (theme.specialKeyBackgroundEnabled
                ? theme.specialKeyBackgroundColor.blended(over: theme.representativeBackgroundColor)
                : theme.representativeBackgroundColor).contrastingTextColor
            theme.candidateTextColor = theme.representativeBackgroundColor.contrastingTextColor
            return KeyboardThemePreset(id: id, name: name, theme: theme)
        }
        return [
            make(
                id: "midnight", name: "ミッドナイト",
                start: RGBAColor(hex: 0x0F2027), end: RGBAColor(hex: 0x203A43),
                keyBg: RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.20),
                keyBorder: RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.16),
                specialBg: RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.14),
                specialBorder: RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.16),
                popupBg: RGBAColor(hex: 0x2C2C2E), popupText: RGBAColor(hex: 0xFFFFFF)
            ),
            make(
                id: "sunset", name: "サンセット",
                start: RGBAColor(hex: 0xFF9A9E), end: RGBAColor(hex: 0xFAD0C4), angle: 120,
                keyBg: RGBAColor(hex: 0xFFFFFF, alpha: 0.55),
                keyBorder: RGBAColor(hex: 0xFFFFFF, alpha: 0.75),
                specialBg: RGBAColor(hex: 0xFFFFFF, alpha: 0.38),
                specialBorder: RGBAColor(hex: 0xFFFFFF, alpha: 0.65),
                popupBg: RGBAColor(hex: 0x6D3B52), popupText: RGBAColor(hex: 0xFFFFFF)
            ),
            make(
                id: "ocean", name: "オーシャン",
                start: RGBAColor(hex: 0x2193B0), end: RGBAColor(hex: 0x6DD5ED), angle: 135,
                keyBg: RGBAColor(hex: 0xFFFFFF, alpha: 0.42),
                keyBorder: RGBAColor(hex: 0xFFFFFF, alpha: 0.65),
                specialBg: RGBAColor(hex: 0xFFFFFF, alpha: 0.28),
                specialBorder: RGBAColor(hex: 0xFFFFFF, alpha: 0.55),
                popupBg: RGBAColor(hex: 0x0E4B5E), popupText: RGBAColor(hex: 0xFFFFFF)
            ),
            make(
                id: "forest", name: "フォレスト",
                start: RGBAColor(hex: 0x134E5E), end: RGBAColor(hex: 0x71B280), angle: 150,
                keyBg: RGBAColor(hex: 0xFFFFFF, alpha: 0.22),
                keyBorder: RGBAColor(hex: 0xFFFFFF, alpha: 0.25),
                specialBg: RGBAColor(hex: 0xFFFFFF, alpha: 0.15),
                specialBorder: RGBAColor(hex: 0xFFFFFF, alpha: 0.20),
                popupBg: RGBAColor(hex: 0x123B30), popupText: RGBAColor(hex: 0xFFFFFF)
            ),
            make(
                id: "light", name: "ライト",
                start: RGBAColor(hex: 0xF2F4F8), end: RGBAColor(hex: 0xD8DEE9),
                keyBg: RGBAColor(hex: 0xFFFFFF, alpha: 0.86),
                keyBorder: RGBAColor(hex: 0xB8C0CC, alpha: 0.8),
                specialBg: RGBAColor(hex: 0xE9EDF3, alpha: 0.95),
                specialBorder: RGBAColor(hex: 0xB8C0CC, alpha: 0.7),
                popupBg: RGBAColor(hex: 0xFFFFFF), popupText: RGBAColor(hex: 0x111111)
            ),
        ]
    }()
}
