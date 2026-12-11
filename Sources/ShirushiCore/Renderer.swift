import AppKit
import CoreGraphics

public enum Mosaic {
    /// 1マスの最小サイズ（画像ピクセル）。SPEC 5.9 の仮決め。スパイクの OCR 検証で見直す。
    public static let minimumBlock: CGFloat = 12

    /// 範囲の大きさから1マスを決める。Skitch の実測（11px / 16px）を参考に、短辺の約1/3、下限あり。
    public static func blockSize(for rect: CGRect, pixelsPerPoint: CGFloat) -> Int {
        let byRegion = min(rect.width, rect.height) / 3
        let floor = minimumBlock * max(pixelsPerPoint, 1)
        return Int(max(floor, min(byRegion, floor * 2)).rounded())
    }

    /// RGBA8 のバッファ（行0が画像の上端）に、ブロック平均でピクセル化をかける。
    static func pixelate(buffer: UnsafeMutablePointer<UInt8>, width: Int, height: Int, bytesPerRow: Int,
                         rect: CGRect, block: Int) {
        let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !r.isNull, r.width > 0, r.height > 0, block > 0 else { return }
        let x0 = Int(r.minX), y0 = Int(r.minY), x1 = Int(r.maxX), y1 = Int(r.maxY)
        var by = y0
        while by < y1 {
            let bh = min(block, y1 - by)
            var bx = x0
            while bx < x1 {
                let bw = min(block, x1 - bx)
                var sum = (0, 0, 0, 0)
                for y in by..<(by + bh) {
                    let row = buffer + y * bytesPerRow
                    for x in bx..<(bx + bw) {
                        let p = row + x * 4
                        sum.0 += Int(p[0]); sum.1 += Int(p[1]); sum.2 += Int(p[2]); sum.3 += Int(p[3])
                    }
                }
                let n = bw * bh
                let avg = (UInt8(sum.0 / n), UInt8(sum.1 / n), UInt8(sum.2 / n), UInt8(sum.3 / n))
                for y in by..<(by + bh) {
                    let row = buffer + y * bytesPerRow
                    for x in bx..<(bx + bw) {
                        let p = row + x * 4
                        p[0] = avg.0; p[1] = avg.1; p[2] = avg.2; p[3] = avg.3
                    }
                }
                bx += block
            }
            by += block
        }
    }
}

/// 書き出しに失敗した。途中の画像（モザイクや描き込みが入っていないもの）は決して返さない
public enum RenderError: LocalizedError, Equatable {
    /// 書き出す画像が大きすぎる（はみ出したオブジェクトを遠くへ動かした時など）
    case tooLarge(width: Int, height: Int)
    /// 作業用の画像を用意できなかった（メモリ不足など）
    case failed

    public var errorDescription: String? {
        switch self {
        case .tooLarge(let w, let h):
            "画像が大きすぎるため書き出せません（\(w) × \(h) px。一辺 \(Renderer.maxSide) px まで）。画像の外に離れて置いたオブジェクトがないか確かめてください。"
        case .failed:
            "画像を書き出せませんでした。メモリが足りない可能性があります。"
        }
    }
}

public enum Renderer {
    /// 書き出す画像の一辺の上限（px）。6K の Retina 画面のスクリーンショットでも余裕がある
    public static let maxSide = 32_768

    static func workingColorSpace(for image: CGImage) -> CGColorSpace {
        if let cs = image.colorSpace, cs.model == .rgb { return cs }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    static func makeContext(width: Int, height: Int, colorSpace: CGColorSpace) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// 元画像にモザイクをかけた「下地」。オブジェクトは含まない（SPEC 5.5: 重なり順は 元画像→モザイク→オブジェクト）。
    /// モザイクをかけられなかった時は、元画像を返さずに失敗する（隠したはずの部分が出ないように）
    public static func composeBase(_ doc: CanvasState) throws -> CGImage {
        let img = doc.image.cgImage
        guard !doc.mosaics.isEmpty else { return img }
        guard let ctx = makeContext(width: img.width, height: img.height, colorSpace: workingColorSpace(for: img)),
              let data = ctx.data
        else { throw RenderError.failed }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        let buf = data.bindMemory(to: UInt8.self, capacity: ctx.bytesPerRow * img.height)
        for m in doc.mosaics {
            let block = Mosaic.blockSize(for: m, pixelsPerPoint: doc.image.pixelsPerPoint)
            Mosaic.pixelate(buffer: buf, width: img.width, height: img.height, bytesPerRow: ctx.bytesPerRow,
                            rect: m, block: block)
        }
        guard let out = ctx.makeImage() else { throw RenderError.failed }
        return out
    }

    /// 書き出し用に全部を焼き込む。カラープロファイルは元画像のまま、大きさは outputRect
    /// （トリミング範囲、またははみ出したオブジェクトの分だけ広げた範囲。広げた分は白。SPEC 5.6 / 5.10）。
    /// どこかで失敗したら RenderError を投げる。途中の画像で代用しない
    public static func flatten(_ doc: CanvasState) throws -> CGImage {
        let out = doc.outputRect
        let w = Int(out.width), h = Int(out.height)
        guard w <= maxSide, h <= maxSide else { throw RenderError.tooLarge(width: w, height: h) }
        let base = try composeBase(doc)
        if doc.annotations.isEmpty {
            if out == doc.fullRect { return base }
            guard let cropped = base.cropping(to: out) else { throw RenderError.failed }
            return cropped
        }
        guard let ctx = makeContext(width: w, height: h, colorSpace: workingColorSpace(for: base))
        else { throw RenderError.failed }
        // 以降は左上原点・下向き y（画像ピクセル座標）
        ctx.translateBy(x: 0, y: out.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -out.minX, y: -out.minY)
        if !doc.fullRect.contains(out) {
            // 広げた部分だけを白にする（元画像の透明な部分はそのまま残す）
            let outside = CGMutablePath()
            outside.addRect(out)
            outside.addRect(doc.fullRect)
            ctx.addPath(outside)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fillPath(using: .evenOdd)
        }
        ctx.saveGState()
        ctx.translateBy(x: 0, y: doc.pixelSize.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(base, in: doc.fullRect)
        ctx.restoreGState()
        drawAnnotations(doc.annotations, in: ctx)
        guard let image = ctx.makeImage() else { throw RenderError.failed }
        return image
    }

    /// ctx は画像ピクセル座標・左上原点・下向き y に変換済みであること。
    public static func drawAnnotations(_ anns: [Annotation], in ctx: CGContext) {
        for a in anns { draw(a, in: ctx) }
    }

    public static func draw(_ a: Annotation, in ctx: CGContext) {
        switch a {
        case .arrow(let ar): drawArrow(ar, in: ctx)
        case .line(let l): drawLine(l, in: ctx)
        case .shape(let s): drawShape(s, in: ctx)
        case .text(let t): drawText(t, in: ctx)
        }
    }

    public static func drawArrow(_ a: ArrowObject, in ctx: CGContext) {
        ctx.saveGState()
        let k = ArrowGeometry.scale(for: a.stroke)
        // 下側に灰色の影。Skitch（0.35 相当）より濃い 0.7（SPEC 5.9）。
        // 影のずれは CTM ではなく基底空間（上向き y・デバイス単位）で指定される
        let scale = ctx.ctm.d.magnitude
        ctx.setShadow(offset: CGSize(width: 0, height: -1.5 * k * scale), blur: 2.5 * k * scale,
                      color: CGColor(gray: 0, alpha: 0.7))
        let path = ArrowGeometry.path(start: a.start, end: a.end, stroke: a.stroke)
        if a.color == .rainbow {
            // 切り抜いたグラデーションには影が付かないので、透明レイヤーにまとめて描いてから影を付ける
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            fillRainbow(path, from: a.start, to: a.end, in: ctx)
            ctx.endTransparencyLayer()
        } else {
            ctx.addPath(path)
            ctx.setFillColor(a.color.cgColor)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    static let rainbowGradient: CGGradient = {
        let colors = PaletteColor.rainbowColors
        let locations = colors.indices.map { CGFloat($0) / CGFloat(colors.count - 1) }
        return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                          colors: colors as CFArray, locations: locations)!
    }()

    /// path の内側を、from（赤）から to（紫）へのレインボーで塗る。両端の外側は端の色のまま伸ばす
    static func fillRainbow(_ path: CGPath, from: CGPoint, to: CGPoint, in ctx: CGContext) {
        guard !path.isEmpty else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(rainbowGradient, start: from, end: to,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    /// ライン: 端は丸く、影なし（SPEC 5.9）
    public static func drawLine(_ l: LineObject, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineWidth(l.stroke.pixels)
        ctx.setStrokeColor(l.color.cgColor)
        ctx.move(to: l.start)
        ctx.addLine(to: l.end)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// 図形: 枠は影なし。塗りつぶしは枠線なしの単色かレインボー（SPEC 5.9 仮決め）
    public static func drawShape(_ s: ShapeObject, in ctx: CGContext) {
        let path = ShapeGeometry.path(s)
        if s.filled && s.color == .rainbow {
            // 始点から終点へ。ドラッグで広げると色の幅も広がる
            fillRainbow(path, from: s.start, to: s.end, in: ctx)
            return
        }
        ctx.saveGState()
        ctx.addPath(path)
        if s.filled {
            ctx.setFillColor(s.color.cgColor)
            ctx.fillPath()
        } else {
            ctx.setLineJoin(.round)
            ctx.setLineWidth(s.stroke.pixels)
            ctx.setStrokeColor(s.color.cgColor)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// 入力中のテキストの縁取りだけを描く（本体は入力欄が描く）
    public static func drawTextOutline(text: String, fontSize: CGFloat, wrapWidth: CGFloat?, color: PaletteColor,
                                       origin: CGPoint, in ctx: CGContext) {
        guard !text.isEmpty else { return }
        let pad = TextStyle.padding(for: fontSize)
        let glyphs = TextStyle.glyphPath(text: text, fontSize: fontSize, wrapWidth: wrapWidth).path
        ctx.saveGState()
        ctx.translateBy(x: origin.x + pad, y: origin.y + pad)
        outlinePass(glyphs, fontSize: fontSize, color: color, in: ctx)
        ctx.restoreGState()
    }

    static func outlinePass(_ glyphs: CGPath, fontSize: CGFloat, color: PaletteColor, in ctx: CGContext) {
        let scale = ctx.ctm.d.magnitude
        ctx.saveGState()
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.setShadow(offset: CGSize(width: 0, height: -0.04 * fontSize * scale),
                      blur: 0.06 * fontSize * scale, color: CGColor(gray: 0, alpha: 0.35))
        ctx.addPath(glyphs)
        ctx.setLineWidth(fontSize * (TextStyle.emboldenRatio + TextStyle.outlineRatio * 2))
        ctx.setStrokeColor(color.outlineColor)
        ctx.setFillColor(color.outlineColor)
        ctx.drawPath(using: .fillStroke)
        ctx.restoreGState()
    }

    public static func drawText(_ t: TextObject, in ctx: CGContext) {
        guard !t.text.isEmpty else { return }
        let pad = TextStyle.padding(for: t.fontSize)
        let glyphs = TextStyle.glyphPath(text: t.text, fontSize: t.fontSize, wrapWidth: t.wrapWidth).path
        ctx.saveGState()
        ctx.translateBy(x: t.origin.x + pad, y: t.origin.y + pad)
        // 1回目: 縁取り＋影（丸い角で太く塗る）
        outlinePass(glyphs, fontSize: t.fontSize, color: t.color, in: ctx)
        // 2回目: 本体（同じ色の細い輪郭で少し太らせる）
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.addPath(glyphs)
        ctx.setLineWidth(t.fontSize * TextStyle.emboldenRatio)
        ctx.setStrokeColor(t.color.cgColor)
        ctx.setFillColor(t.color.cgColor)
        ctx.drawPath(using: .fillStroke)
        ctx.restoreGState()
    }
}
