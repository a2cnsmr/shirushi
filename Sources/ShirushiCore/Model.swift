import CoreGraphics
import Foundation

/// Skitch の実測値（SPEC 5.9）に合わせた固定パレット。
public enum PaletteColor: String, CaseIterable, Codable, Sendable {
    case red, orange, yellow, green, blue, pink, white, black
    /// 矢印と塗りつぶしの図形だけで使える。始点から終点へ7色がなめらかに変わる（SPEC 5.3）
    case rainbow

    /// パレットの単色（レインボーを除く）
    public static let solidColors: [PaletteColor] = allCases.filter { $0 != .rainbow }

    /// レインボーの7色（赤・橙・黄・緑・青・藍・紫。仮決め）。始点から終点へ等間隔に並べる
    public static let rainbowColors: [CGColor] = [
        (0xFF, 0x25, 0x00), (0xFF, 0x94, 0x1B), (0xFF, 0xF6, 0x00), (0x00, 0xE6, 0x00),
        (0x19, 0x8F, 0xFF), (0x3A, 0x3A, 0xD6), (0xA0, 0x30, 0xE0),
    ].map { CGColor(srgbRed: CGFloat($0.0) / 255, green: CGFloat($0.1) / 255, blue: CGFloat($0.2) / 255, alpha: 1) }

    /// 単色として描く時の色。レインボーは、対象外のオブジェクトに入っていた時の代わりとして赤を返す
    public var cgColor: CGColor {
        let (r, g, b): (CGFloat, CGFloat, CGFloat)
        switch self {
        case .rainbow: return PaletteColor.red.cgColor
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

    public var displayName: String {
        switch self {
        case .red: "赤"
        case .orange: "橙"
        case .yellow: "黄"
        case .green: "緑"
        case .blue: "青"
        case .pink: "ピンク"
        case .white: "白"
        case .black: "黒"
        case .rainbow: "レインボー"
        }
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

/// 線の太さ。置いた時の見た目（pt）と、その時の「1pt あたりの画像ピクセル数」を持つ。
/// こうしておくと、Retina 画像でも矢じりなどの形が太さ3を基準に正しく比例する。
public struct Stroke: Equatable, Codable, Sendable {
    public var width: StrokeWidth
    /// 置いた時の、表示上 1pt あたりの画像ピクセル数
    public var unit: CGFloat

    public init(width: StrokeWidth, unit: CGFloat) { self.width = width; self.unit = unit }

    /// 画像ピクセル単位の太さ
    public var pixels: CGFloat { width.points * unit }
}

public enum ShapeKind: String, CaseIterable, Codable, Sendable {
    case rectangle, roundedRectangle, oval
    public var displayName: String {
        switch self {
        case .rectangle: "四角"
        case .roundedRectangle: "角丸四角"
        case .oval: "丸"
        }
    }
}

// 座標はすべて元画像のピクセル、左上原点・下向き y（トリミングしても変わらない）。

public struct ArrowObject: Equatable, Codable, Sendable {
    public var id = UUID()
    public var start: CGPoint
    public var end: CGPoint
    public var color: PaletteColor
    public var stroke: Stroke

    public init(start: CGPoint, end: CGPoint, color: PaletteColor, stroke: Stroke) {
        self.start = start; self.end = end; self.color = color; self.stroke = stroke
    }
}

public struct LineObject: Equatable, Codable, Sendable {
    public var id = UUID()
    public var start: CGPoint
    public var end: CGPoint
    public var color: PaletteColor
    public var stroke: Stroke

    public init(start: CGPoint, end: CGPoint, color: PaletteColor, stroke: Stroke) {
        self.start = start; self.end = end; self.color = color; self.stroke = stroke
    }
}

public struct ShapeObject: Equatable, Codable, Sendable {
    public var id = UUID()
    public var kind: ShapeKind
    /// ドラッグの始点と終点（向きは問わない）
    public var start: CGPoint
    public var end: CGPoint
    public var filled: Bool
    public var color: PaletteColor
    public var stroke: Stroke

    public init(kind: ShapeKind, start: CGPoint, end: CGPoint, filled: Bool, color: PaletteColor, stroke: Stroke) {
        self.kind = kind; self.start = start; self.end = end; self.filled = filled
        self.color = color; self.stroke = stroke
    }

    public var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }
}

public struct TextObject: Equatable, Codable, Sendable {
    public var id = UUID()
    /// 文字領域（余白を含む）の左上
    public var origin: CGPoint
    public var text: String
    /// 画像ピクセル単位の文字サイズ
    public var fontSize: CGFloat
    /// 折り返し幅（画像ピクセル）。nil なら改行でのみ折り返す
    public var wrapWidth: CGFloat?
    public var color: PaletteColor
    /// フォントの PostScript 名。nil なら標準（丸ゴシックの極太）。日本語の文字がない書体では日本語を丸ゴシックで出す
    public var fontName: String?

    public init(origin: CGPoint, text: String, fontSize: CGFloat, wrapWidth: CGFloat? = nil, color: PaletteColor,
                fontName: String? = nil) {
        self.origin = origin; self.text = text; self.fontSize = fontSize; self.wrapWidth = wrapWidth; self.color = color
        self.fontName = fontName
    }
}

public enum Annotation: Equatable, Codable, Sendable {
    case arrow(ArrowObject)
    case line(LineObject)
    case shape(ShapeObject)
    case text(TextObject)

    public var id: UUID {
        switch self {
        case .arrow(let a): a.id
        case .line(let l): l.id
        case .shape(let s): s.id
        case .text(let t): t.id
        }
    }

    public var color: PaletteColor {
        switch self {
        case .arrow(let a): a.color
        case .line(let l): l.color
        case .shape(let s): s.color
        case .text(let t): t.color
        }
    }

    public func offsetBy(dx: CGFloat, dy: CGFloat) -> Annotation {
        func mv(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        switch self {
        case .arrow(var a): a.start = mv(a.start); a.end = mv(a.end); return .arrow(a)
        case .line(var l): l.start = mv(l.start); l.end = mv(l.end); return .line(l)
        case .shape(var s): s.start = mv(s.start); s.end = mv(s.end); return .shape(s)
        case .text(var t): t.origin = mv(t.origin); return .text(t)
        }
    }

    /// 貼り付けた複製など、新しい ID を振り直したもの
    public func withNewID() -> Annotation {
        switch self {
        case .arrow(var a): a.id = UUID(); return .arrow(a)
        case .line(var l): l.id = UUID(); return .line(l)
        case .shape(var s): s.id = UUID(); return .shape(s)
        case .text(var t): t.id = UUID(); return .text(t)
        }
    }

    /// レインボーで描けるのは矢印と塗りつぶしの図形だけ
    public var supportsRainbow: Bool {
        switch self {
        case .arrow: true
        case .shape(let s): s.filled
        case .line, .text: false
        }
    }

    /// 図形の形と塗りつぶしを変える。レインボーの図形を枠のみにしたら、色を solidFallback に戻す
    public func withShapeStyle(kind: ShapeKind, filled: Bool, solidFallback: PaletteColor) -> Annotation {
        guard case .shape(var s) = self else { return self }
        s.kind = kind
        s.filled = filled
        if !filled && s.color == .rainbow { s.color = solidFallback }
        return .shape(s)
    }

    public func withColor(_ c: PaletteColor) -> Annotation {
        switch self {
        case .arrow(var a): a.color = c; return .arrow(a)
        case .line(var l): l.color = c; return .line(l)
        case .shape(var s): s.color = c; return .shape(s)
        case .text(var t): t.color = c; return .text(t)
        }
    }

    /// テキスト以外の太さを変える（unit は置いた時のまま）
    public func withWidth(_ w: StrokeWidth) -> Annotation {
        switch self {
        case .arrow(var a): a.stroke.width = w; return .arrow(a)
        case .line(var l): l.stroke.width = w; return .line(l)
        case .shape(var s): s.stroke.width = w; return .shape(s)
        case .text: return self
        }
    }
}

/// 1枚分の編集内容。値型なので、Undo は丸ごとの差し替えで済む。
public struct CanvasState {
    public var image: LoadedImage
    /// モザイクをかけた範囲（元画像に直接かける。SPEC 5.5）
    public var mosaics: [CGRect] = []
    public var annotations: [Annotation] = []
    /// トリミング範囲（元画像のピクセル）。nil なら全体（SPEC 5.6）
    public var crop: CGRect?

    public init(image: LoadedImage) { self.image = image }

    public var pixelSize: CGSize { CGSize(width: image.cgImage.width, height: image.cgImage.height) }

    public var fullRect: CGRect { CGRect(origin: .zero, size: pixelSize) }

    /// 書き出し・表示する範囲
    public var visibleRect: CGRect {
        guard let c = crop?.integral.intersection(fullRect), !c.isNull, c.width >= 1, c.height >= 1 else { return fullRect }
        return c
    }

    /// 書き出す範囲（元画像のピクセル座標）。トリミングしていなければ、はみ出したオブジェクトの分だけ広げる。
    /// 広げた分は白で塗る。毎回オブジェクトから計算するので、はみ出しがなくなれば元の大きさに戻る（SPEC 5.10）
    public var outputRect: CGRect {
        if crop != nil { return visibleRect }
        let r = annotations.reduce(fullRect) { $0.union($1.renderBounds) }.integral
        return r.isNull || r.isInfinite ? fullRect : r
    }

    public func annotation(id: UUID) -> Annotation? { annotations.first { $0.id == id } }

    public mutating func replace(_ a: Annotation) {
        if let i = annotations.firstIndex(where: { $0.id == a.id }) { annotations[i] = a }
    }

    public mutating func remove(id: UUID) { annotations.removeAll { $0.id == id } }
}
