import AppKit
import CoreGraphics
import CoreText

/// Skitch の矢印（SPEC 5.9）。根元が細く、矢じりの手前で太くなり、矢じりの後ろがくぼむ。
/// 基準は太さ 3 で、根元 約3px・首 約16px・矢じり 約35px。他の太さは比例させる。
public enum ArrowGeometry {
    /// 太さに対する拡大率。太い線でも矢じりが巨大にならないよう、平方根で緩やかに大きくする（仮決め）
    public static func scale(for width: CGFloat) -> CGFloat { (max(width, 0.5) / 3).squareRoot() }

    public static func headLength(length: CGFloat, width: CGFloat) -> CGFloat {
        let k = scale(for: width)
        // 短い矢印では矢じりも縮む（実測: 全長41pxで約17px）
        return min(35 * k, length * 0.42)
    }

    public static func path(start: CGPoint, end: CGPoint, width: CGFloat) -> CGPath {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        let p = CGMutablePath()
        guard length >= 1 else { return p }
        let k = scale(for: width)
        let h = headLength(length: length, width: width)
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

    public static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

/// テキストの書体と外接矩形。描画と当たり判定で同じものを使う。
public enum TextStyle {
    public static func font(size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .heavy)
        var desc = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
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

    public static func attributes(size: CGFloat, color: CGColor) -> [NSAttributedString.Key: Any] {
        [.font: font(size: size), .foregroundColor: NSColor(cgColor: color) ?? .systemPink]
    }

    public static func padding(for fontSize: CGFloat) -> CGFloat { fontSize * 0.12 }

    /// 文字の輪郭（左上原点・下向き y。原点は文字領域の左上）と、その大きさ。
    /// 縁取りを丸い角で描くため、文字をパスにして扱う（文字の属性での縁取りは角が尖ってトゲが出る）。
    public static func glyphPath(text: String, fontSize: CGFloat) -> (path: CGPath, size: CGSize) {
        let str = NSAttributedString(string: text.isEmpty ? " " : text,
                                     attributes: [.font: font(size: fontSize)])
        let setter = CTFramesetterCreateWithAttributedString(str)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil,
                                                               CGSize(width: 1e6, height: 1e6), nil)
        let size = CGSize(width: ceil(fit.width), height: ceil(fit.height))
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: CGRect(origin: .zero, size: size), transform: nil), nil)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)
        let path = CGMutablePath()
        let flip = CGAffineTransform(translationX: 0, y: size.height).scaledBy(x: 1, y: -1)
        for (line, lo) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attrs = CTRunGetAttributes(run) as NSDictionary
                let runFont = attrs[kCTFontAttributeName] as! CTFont
                let n = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: n)
                var pos = [CGPoint](repeating: .zero, count: n)
                CTRunGetGlyphs(run, CFRange(), &glyphs)
                CTRunGetPositions(run, CFRange(), &pos)
                for k in 0..<n {
                    var t = CGAffineTransform(translationX: lo.x + pos[k].x, y: lo.y + pos[k].y).concatenating(flip)
                    if let g = CTFontCreatePathForGlyph(runFont, glyphs[k], &t) { path.addPath(g) }
                }
            }
        }
        return (path, size)
    }

    public static func bounds(of t: TextObject) -> CGRect {
        let size = glyphPath(text: t.text, fontSize: t.fontSize).size
        let pad = padding(for: t.fontSize)
        return CGRect(x: t.origin.x, y: t.origin.y, width: size.width + pad * 2, height: size.height + pad * 2)
    }
}

public enum HitTest {
    /// 上にあるもの（配列の後ろ）から探す。tolerance は画像ピクセル。
    public static func annotation(at p: CGPoint, in anns: [Annotation], tolerance: CGFloat) -> Annotation? {
        for a in anns.reversed() {
            switch a {
            case .arrow(let ar):
                let reach = max(tolerance, ar.width * 3)
                if ArrowGeometry.distance(from: p, toSegment: ar.start, ar.end) <= reach { return a }
            case .text(let t):
                if TextStyle.bounds(of: t).insetBy(dx: -tolerance, dy: -tolerance).contains(p) { return a }
            }
        }
        return nil
    }
}
