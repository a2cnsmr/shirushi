import AppKit
import CoreGraphics
import CoreText

/// Skitch の矢印（SPEC 5.9）。根元が細く、矢じりの手前で太くなり、矢じりの後ろがくぼむ。
/// 太さ3・等倍で、根元 約3px・首 約16px・矢じり 約35px。
public enum ArrowGeometry {
    /// 太さ3を1とした拡大率。太い線でも矢じりが巨大にならないよう平方根で緩やかにする（仮決め）。
    /// unit（1pt あたりの画像ピクセル）は比例でかける。
    public static func scale(for stroke: Stroke) -> CGFloat { (stroke.width.points / 3).squareRoot() * stroke.unit }

    public static func headLength(length: CGFloat, stroke: Stroke) -> CGFloat {
        // 短い矢印では矢じりも縮む（実測: 全長41pxで約17px）
        min(35 * scale(for: stroke), length * 0.42)
    }

    public static func path(start: CGPoint, end: CGPoint, stroke: Stroke) -> CGPath {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        let p = CGMutablePath()
        guard length >= 1 else { return p }
        let k = scale(for: stroke)
        let h = headLength(length: length, stroke: stroke)
        let tail = 1.5 * k
        // 首の半幅は矢じり長の約23%（実測: 矢じり35pxで首16px）
        let neckHalf = max(h * 0.23, tail)
        let pts: [CGPoint] = [
            CGPoint(x: 0, y: -tail),
            CGPoint(x: length - h * 0.85, y: -neckHalf),
            CGPoint(x: length - h, y: -h * 0.5),
            CGPoint(x: length, y: 0),
            CGPoint(x: length - h, y: h * 0.5),
            CGPoint(x: length - h * 0.85, y: neckHalf),
            CGPoint(x: 0, y: tail),
        ]
        let t = CGAffineTransform(translationX: start.x, y: start.y).rotated(by: atan2(dy, dx))
        p.addLines(between: pts, transform: t)
        p.closeSubpath()
        // 根元を丸める
        p.addEllipse(in: CGRect(x: -tail, y: -tail, width: tail * 2, height: tail * 2), transform: t)
        return p
    }
}

public enum ShapeGeometry {
    /// 角丸四角の半径（実測: 太さ3・等倍で約20px）
    public static func cornerRadius(for s: ShapeObject) -> CGFloat {
        let r = s.rect
        return min(20 * ArrowGeometry.scale(for: s.stroke), r.width / 2, r.height / 2)
    }

    public static func path(_ s: ShapeObject) -> CGPath {
        let r = s.rect
        switch s.kind {
        case .rectangle: return CGPath(rect: r, transform: nil)
        case .oval: return CGPath(ellipseIn: r, transform: nil)
        case .roundedRectangle:
            let c = cornerRadius(for: s)
            return CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)
        }
    }
}

public enum Geometry {
    public static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// Shift: 45度刻みに固定
    public static func snap45(_ p: CGPoint, from o: CGPoint) -> CGPoint {
        let dx = p.x - o.x, dy = p.y - o.y
        let len = hypot(dx, dy)
        let ang = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        return CGPoint(x: o.x + cos(ang) * len, y: o.y + sin(ang) * len)
    }

    /// Shift: 正方形・正円に固定
    public static func snapSquare(_ p: CGPoint, from o: CGPoint) -> CGPoint {
        let dx = p.x - o.x, dy = p.y - o.y
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: o.x + (dx < 0 ? -side : side), y: o.y + (dy < 0 ? -side : side))
    }
}

/// テキストの書体と輪郭。描画・当たり判定・入力中の表示で同じものを使う。
public enum TextStyle {
    /// name はフォントの PostScript 名。nil や見つからない名前なら標準（丸ゴシックの極太）
    public static func font(size: CGFloat, name: String? = nil) -> NSFont {
        let base: NSFont
        var desc: NSFontDescriptor
        if let name, let f = NSFont(name: name, size: size) {
            base = f
            desc = f.fontDescriptor
        } else {
            base = NSFont.systemFont(ofSize: size, weight: .heavy)
            desc = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        }
        // 日本語は丸ゴシックで代替表示する
        desc = desc.addingAttributes([
            .cascadeList: [NSFontDescriptor(name: "HiraMaruProN-W4", size: size)],
        ])
        return NSFont(descriptor: desc, size: size) ?? base
    }

    /// 本体を太らせる量（同じ色の輪郭線の太さ。文字サイズ比）。Skitch の文字は太い
    public static let emboldenRatio: CGFloat = 0.05
    /// 縁取りが文字の外側に出る量（文字サイズ比。実測: 数字の高さ約70pxに約7px）
    public static let outlineRatio: CGFloat = 0.075

    public static func padding(for fontSize: CGFloat) -> CGFloat { fontSize * 0.12 }

    /// 行の高さ（文字サイズ比）。どの行も同じ高さにする
    public static let lineHeightRatio: CGFloat = 1.3

    public static func lineHeight(for fontSize: CGFloat) -> CGFloat { fontSize * lineHeightRatio }

    /// 行の高さを固定する段落スタイル。入力欄（NSTextView）にも同じものを使う
    public static func paragraphStyle(fontSize: CGFloat) -> NSParagraphStyle {
        let ps = NSMutableParagraphStyle()
        ps.minimumLineHeight = lineHeight(for: fontSize)
        ps.maximumLineHeight = lineHeight(for: fontSize)
        return ps
    }

    /// 文字の輪郭（左上原点・下向き y。原点は文字領域の左上で、余白を含まない）と、その大きさ。
    /// 縁取りを丸い角で描くため、文字をパスにして扱う（文字の属性での縁取りは角が尖ってトゲが出る）。
    /// 行の位置は入力欄（TextKit 2）に合わせて自分で決める。CoreText に任せると、日本語の行だけ
    /// 代替フォント（ヒラギノ丸ゴ）の行間が足されて、入力中の文字と縁取りが行ごとにずれていく。
    /// TextKit 2 は高さを固定した行で、ベースラインを行の下端から descent だけ上に置く
    public static func glyphPath(text: String, fontSize: CGFloat, fontName: String? = nil,
                                 wrapWidth: CGFloat? = nil) -> (path: CGPath, size: CGSize) {
        let f = font(size: fontSize, name: fontName)
        let str = NSAttributedString(string: text.isEmpty ? " " : text,
                                     attributes: [.font: f, .paragraphStyle: paragraphStyle(fontSize: fontSize)])
        let setter = CTFramesetterCreateWithAttributedString(str)
        let limit = wrapWidth.map { max($0, fontSize) } ?? 1e6
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: limit, height: 1e6), nil)
        // 行の分け方（折り返し）だけを CoreText に任せる。高さは行数から決めるので枠は十分に大きく取る
        let frame = CTFramesetterCreateFrame(setter, CFRange(),
                                             CGPath(rect: CGRect(x: 0, y: 0, width: wrapWidth == nil ? ceil(fit.width) + 1 : limit, height: 1e6), transform: nil), nil)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)
        let lh = lineHeight(for: fontSize)
        let path = CGMutablePath()
        for (i, (line, lo)) in zip(lines, origins).enumerated() {
            let baseline = lh * CGFloat(i + 1) + f.descender // descender は負
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attrs = CTRunGetAttributes(run) as NSDictionary
                let runFont = attrs[kCTFontAttributeName] as! CTFont
                let n = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: n)
                var pos = [CGPoint](repeating: .zero, count: n)
                CTRunGetGlyphs(run, CFRange(), &glyphs)
                CTRunGetPositions(run, CFRange(), &pos)
                for k in 0..<n {
                    // 上向き y の輪郭を反転して、下向き y のベースラインに置く
                    var t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: lo.x + pos[k].x, ty: baseline - pos[k].y)
                    if let g = CTFontCreatePathForGlyph(runFont, glyphs[k], &t) { path.addPath(g) }
                }
            }
        }
        let size = CGSize(width: wrapWidth.map { max($0, fontSize) } ?? ceil(fit.width),
                          height: ceil(lh * CGFloat(max(lines.count, 1))))
        return (path, size)
    }

    /// 余白を含む文字領域
    public static func bounds(of t: TextObject) -> CGRect {
        let size = glyphPath(text: t.text, fontSize: t.fontSize, fontName: t.fontName, wrapWidth: t.wrapWidth).size
        let pad = padding(for: t.fontSize)
        return CGRect(x: t.origin.x, y: t.origin.y, width: size.width + pad * 2, height: size.height + pad * 2)
    }
}

extension Annotation {
    /// 描いたときに色が付く範囲（線の太さ・矢じり・影・縁取りを含む。画像ピクセル）。何も描かないなら .null
    public var renderBounds: CGRect {
        switch self {
        case .arrow(let a):
            let k = ArrowGeometry.scale(for: a.stroke)
            let r = ArrowGeometry.path(start: a.start, end: a.end, stroke: a.stroke).boundingBoxOfPath
            // 影（下へ 1.5、ぼかし 2.5）の分
            return r.isNull ? .null : r.insetBy(dx: -2.5 * k, dy: -2.5 * k).union(r.offsetBy(dx: 0, dy: 4 * k))
        case .line(let l):
            let r = CGRect(x: min(l.start.x, l.end.x), y: min(l.start.y, l.end.y),
                           width: abs(l.end.x - l.start.x), height: abs(l.end.y - l.start.y))
            return r.insetBy(dx: -l.stroke.pixels / 2, dy: -l.stroke.pixels / 2)
        case .shape(let s):
            return s.filled ? s.rect : s.rect.insetBy(dx: -s.stroke.pixels / 2, dy: -s.stroke.pixels / 2)
        case .text(let t):
            guard !t.text.isEmpty else { return .null } // 入力前の空の文字は広げない
            // 余白の外へ出る縁取りと影の分
            let extra = t.fontSize * 0.1
            return TextStyle.bounds(of: t).insetBy(dx: -extra, dy: -extra)
        }
    }
}

public enum HitTest {
    /// 上にあるもの（配列の後ろ）から探す。tolerance は画像ピクセル。
    /// 枠だけの図形は線の上だけ、塗りつぶしは内側もつかめる（SPEC 5.3）。
    public static func annotation(at p: CGPoint, in anns: [Annotation], tolerance: CGFloat) -> Annotation? {
        anns.reversed().first { hits($0, p, tolerance) }
    }

    public static func hits(_ a: Annotation, _ p: CGPoint, _ tol: CGFloat) -> Bool {
        switch a {
        case .arrow(let ar):
            let path = ArrowGeometry.path(start: ar.start, end: ar.end, stroke: ar.stroke)
            return path.contains(p) || Geometry.distance(from: p, toSegment: ar.start, ar.end) <= tol + ar.stroke.pixels / 2
        case .line(let l):
            return Geometry.distance(from: p, toSegment: l.start, l.end) <= tol + l.stroke.pixels / 2
        case .shape(let s):
            let path = ShapeGeometry.path(s)
            if s.filled, path.contains(p) { return true }
            return path.copy(strokingWithWidth: s.stroke.pixels + tol * 2, lineCap: .round, lineJoin: .round, miterLimit: 10).contains(p)
        case .text(let t):
            return TextStyle.bounds(of: t).insetBy(dx: -tol, dy: -tol).contains(p)
        }
    }
}

/// 選択中のオブジェクトのハンドル（SPEC 5.3 / 5.4）
public enum Handle: Equatable, Sendable {
    case start, end
    /// 図形の角。0: 左上, 1: 右上, 2: 右下, 3: 左下
    case corner(Int)
    /// テキスト: 右下で文字サイズ、左右で折り返し幅
    case textSize, textLeft, textRight

    public static func handles(for a: Annotation) -> [(Handle, CGPoint)] {
        switch a {
        case .arrow(let ar): return [(.start, ar.start), (.end, ar.end)]
        case .line(let l): return [(.start, l.start), (.end, l.end)]
        case .shape(let s):
            let r = s.rect
            return [(.corner(0), CGPoint(x: r.minX, y: r.minY)), (.corner(1), CGPoint(x: r.maxX, y: r.minY)),
                    (.corner(2), CGPoint(x: r.maxX, y: r.maxY)), (.corner(3), CGPoint(x: r.minX, y: r.maxY))]
        case .text(let t):
            let b = TextStyle.bounds(of: t)
            return [(.textSize, CGPoint(x: b.maxX, y: b.maxY)),
                    (.textLeft, CGPoint(x: b.minX, y: b.midY)), (.textRight, CGPoint(x: b.maxX, y: b.midY))]
        }
    }

    /// ハンドルを p へ動かした結果。shift で 45度・正方形に固定。minFont は文字サイズの下限（画像ピクセル）
    public func apply(to a: Annotation, at p: CGPoint, shift: Bool, minFont: CGFloat) -> Annotation {
        switch (a, self) {
        case (.arrow(var ar), .start): ar.start = shift ? Geometry.snap45(p, from: ar.end) : p; return .arrow(ar)
        case (.arrow(var ar), .end): ar.end = shift ? Geometry.snap45(p, from: ar.start) : p; return .arrow(ar)
        case (.line(var l), .start): l.start = shift ? Geometry.snap45(p, from: l.end) : p; return .line(l)
        case (.line(var l), .end): l.end = shift ? Geometry.snap45(p, from: l.start) : p; return .line(l)
        case (.shape(var s), .corner(let i)):
            let r = s.rect
            // 対角の角を固定する
            let opposite = [CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY),
                            CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY)][i]
            s.start = opposite
            s.end = shift ? Geometry.snapSquare(p, from: opposite) : p
            return .shape(s)
        case (.text(var t), .textSize):
            let b = TextStyle.bounds(of: t)
            let ratio = max(p.y - b.minY, 1) / max(b.height, 1)
            let newSize = max(minFont, t.fontSize * ratio)
            if let w = t.wrapWidth { t.wrapWidth = w * newSize / t.fontSize }
            t.fontSize = newSize
            return .text(t)
        case (.text(var t), .textRight):
            let pad = TextStyle.padding(for: t.fontSize)
            t.wrapWidth = max(t.fontSize, p.x - t.origin.x - pad * 2)
            return .text(t)
        case (.text(var t), .textLeft):
            let b = TextStyle.bounds(of: t)
            let pad = TextStyle.padding(for: t.fontSize)
            let newX = min(p.x, b.maxX - t.fontSize - pad * 2)
            t.wrapWidth = b.maxX - newX - pad * 2
            t.origin.x = newX
            return .text(t)
        default:
            return a
        }
    }
}
