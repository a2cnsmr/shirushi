import CoreGraphics
import Foundation

/// Skitch の実測値（SPEC 5.9）に合わせた固定パレット。
public enum PaletteColor: String, CaseIterable, Codable, Sendable {
    case red, orange, yellow, green, blue, pink, white, black

    public var cgColor: CGColor {
        let (r, g, b): (CGFloat, CGFloat, CGFloat)
        switch self {
        case .red: (r, g, b) = (0xFF, 0x25, 0x00)
        case .orange: (r, g, b) = (0xFF, 0x94, 0x1B)
        case .yellow: (r, g, b) = (0xFF, 0xF6, 0x00)
        case .green: (r, g, b) = (0x00, 0xE6, 0x00)
        case .blue: (r, g, b) = (0x19, 0x8F, 0xFF)
        case .pink: (r, g, b) = (0xFF, 0x2D, 0x6C)
        case .white: (r, g, b) = (0xFF, 0xFF, 0xFF)
        case .black: (r, g, b) = (0x00, 0x00, 0x00)
        }
        return CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    /// テキストの縁取り色。Skitch では明るい色の文字だけ黒で縁取る。
    public var outlineColor: CGColor {
        switch self {
        case .orange, .yellow, .green, .white: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        default: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        }
    }
}

/// 線の太さ 5段階（SPEC 5.3 / 5.9）。値は表示上の pt。
public enum StrokeWidth: Int, CaseIterable, Codable, Sendable {
    case w1 = 1, w3 = 3, w7 = 7, w15 = 15, w31 = 31
    public static let `default`: StrokeWidth = .w3
    public var points: CGFloat { CGFloat(rawValue) }
}

/// 座標はすべて元画像のピクセル、左上原点・下向き y。
public struct ArrowObject: Equatable, Codable, Sendable {
    public var id = UUID()
    public var start: CGPoint
    public var end: CGPoint
    public var color: PaletteColor
    /// 画像ピクセル単位の太さ（置いた時の見た目の太さを換算した値）
    public var width: CGFloat

    public init(start: CGPoint, end: CGPoint, color: PaletteColor, width: CGFloat) {
        self.start = start; self.end = end; self.color = color; self.width = width
    }
}

public struct TextObject: Equatable, Codable, Sendable {
    public var id = UUID()
    /// 文字の外接矩形の左上
    public var origin: CGPoint
    public var text: String
    /// 画像ピクセル単位の文字サイズ
    public var fontSize: CGFloat
    public var color: PaletteColor

    public init(origin: CGPoint, text: String, fontSize: CGFloat, color: PaletteColor) {
        self.origin = origin; self.text = text; self.fontSize = fontSize; self.color = color
    }
}

public enum Annotation: Equatable, Codable, Sendable {
    case arrow(ArrowObject)
    case text(TextObject)

    public var id: UUID {
        switch self {
        case .arrow(let a): a.id
        case .text(let t): t.id
        }
    }

    public func offsetBy(dx: CGFloat, dy: CGFloat) -> Annotation {
        switch self {
        case .arrow(var a):
            a.start.x += dx; a.start.y += dy; a.end.x += dx; a.end.y += dy
            return .arrow(a)
        case .text(var t):
            t.origin.x += dx; t.origin.y += dy
            return .text(t)
        }
    }
}

/// 1枚分の編集内容。値型なので、Undo は丸ごとの差し替えで済む。
public struct CanvasState {
    public var image: LoadedImage
    /// モザイクをかけた範囲（元画像に直接かける。SPEC 5.5）
    public var mosaics: [CGRect] = []
    public var annotations: [Annotation] = []

    public init(image: LoadedImage) { self.image = image }

    public var pixelSize: CGSize { CGSize(width: image.cgImage.width, height: image.cgImage.height) }

    public func annotation(id: UUID) -> Annotation? { annotations.first { $0.id == id } }

    public mutating func replace(_ a: Annotation) {
        if let i = annotations.firstIndex(where: { $0.id == a.id }) { annotations[i] = a }
    }

    public mutating func remove(id: UUID) { annotations.removeAll { $0.id == id } }
}
