import AppKit
import CoreGraphics
import Foundation
import Testing
import Vision
@testable import ShirushiCore

// MARK: - 補助

/// Display P3・指定 DPI のグラデーション画像（Retina のスクリーンショットを模す）
func makeP3Image(width: Int, height: Int) -> CGImage {
    let cs = CGColorSpace(name: CGColorSpace.displayP3)!
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for y in 0..<height {
        for x in 0..<width {
            ctx.setFillColor(CGColor(colorSpace: cs, components: [
                CGFloat(x) / CGFloat(width), CGFloat(y) / CGFloat(height), 0.6, 1,
            ])!)
            ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
        }
    }
    return ctx.makeImage()!
}

/// 比較用に、指定の色空間の RGBA8 へ並べ直す
func rgba(_ img: CGImage, in cs: CGColorSpace) -> [UInt8] {
    let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8,
                        bytesPerRow: img.width * 4, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    let p = ctx.data!.bindMemory(to: UInt8.self, capacity: img.width * img.height * 4)
    return Array(UnsafeBufferPointer(start: p, count: img.width * img.height * 4))
}

func pixel(_ buf: [UInt8], width: Int, x: Int, y: Int) -> [UInt8] {
    let i = (y * width + x) * 4
    return Array(buf[i..<(i + 4)])
}

// MARK: - 書き出しの寸法・DPI・色

@Test func exportKeepsPixelsDpiAndColorProfile() throws {
    let src = makeP3Image(width: 300, height: 200)
    let srcPNG = try ImageCodec.encode(src, dpi: CGSize(width: 144, height: 144))
    let loaded = try ImageCodec.load(data: srcPNG)
    #expect(loaded.dpi.width == 144)
    #expect(loaded.pixelsPerPoint == 2)

    var doc = CanvasState(image: loaded)
    doc.annotations = [.arrow(ArrowObject(start: CGPoint(x: 20, y: 20), end: CGPoint(x: 120, y: 60),
                                          color: .pink, stroke: Stroke(width: .w3, unit: 2)))]
    let out = try ImageCodec.load(data: ImageCodec.encode(Renderer.flatten(doc), dpi: loaded.dpi))

    #expect(out.cgImage.width == 300 && out.cgImage.height == 200)
    #expect(out.dpi == CGSize(width: 144, height: 144))
    #expect(out.cgImage.colorSpace?.name == CGColorSpace.displayP3)

    // 矢印から離れた場所は、元画像と完全に一致する（色ずれ・ぼけがない）
    let cs = CGColorSpace(name: CGColorSpace.displayP3)!
    let a = rgba(loaded.cgImage, in: cs), b = rgba(out.cgImage, in: cs)
    var diff = 0
    for y in 100..<200 { for x in 0..<300 where pixel(a, width: 300, x: x, y: y) != pixel(b, width: 300, x: x, y: y) { diff += 1 } }
    #expect(diff == 0)
}

@Test func pasteboardRoundTripKeepsDpi() throws {
    // 専用の一時ペーストボードを使う（一般のクリップボードには触れない）
    let pb = NSPasteboard(name: NSPasteboard.Name("shirushi-test-\(UUID().uuidString)"))
    defer { pb.releaseGlobally() }
    let src = makeP3Image(width: 64, height: 48)
    try PasteboardIO.write(src, dpi: CGSize(width: 144, height: 144), to: pb)
    #expect(pb.types?.contains(.png) == true && pb.types?.contains(.tiff) == true)
    let back = try #require(PasteboardIO.readImage(from: pb))
    #expect(back.cgImage.width == 64 && back.cgImage.height == 48)
    #expect(back.dpi.width == 144)
    #expect(back.cgImage.colorSpace?.name == CGColorSpace.displayP3)
}

// MARK: - モザイク

@Test func mosaicIsBlockAverageAndStaysInsideRegion() throws {
    let src = makeP3Image(width: 120, height: 80)
    var doc = CanvasState(image: LoadedImage(cgImage: src))
    let region = CGRect(x: 24, y: 12, width: 48, height: 36)
    doc.mosaics = [region]
    let block = Mosaic.blockSize(for: region, pixelsPerPoint: 1)
    #expect(block >= 12)

    let cs = CGColorSpace(name: CGColorSpace.displayP3)!
    let a = rgba(src, in: cs), b = rgba(try Renderer.composeBase(doc), in: cs)
    // 範囲外は不変
    for (x, y) in [(0, 0), (23, 30), (72, 30), (50, 11), (50, 48), (119, 79)] {
        #expect(pixel(a, width: 120, x: x, y: y) == pixel(b, width: 120, x: x, y: y))
    }
    // 1マスの中は同じ色、隣のマスとは違う色
    #expect(pixel(b, width: 120, x: 24, y: 12) == pixel(b, width: 120, x: 24 + block - 1, y: 12 + block - 1))
    #expect(pixel(b, width: 120, x: 24, y: 12) != pixel(b, width: 120, x: 24 + block, y: 12))
}

@Test func annotationsStayAboveMosaic() throws {
    // 矢印を置いた後にモザイクをかけても、矢印はくっきり残る（SPEC 5.5）
    let white = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    white.setFillColor(CGColor(gray: 1, alpha: 1)); white.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
    var doc = CanvasState(image: LoadedImage(cgImage: white.makeImage()!))
    doc.annotations = [.arrow(ArrowObject(start: CGPoint(x: 10, y: 50), end: CGPoint(x: 190, y: 50),
                                          color: .pink, stroke: Stroke(width: .w3, unit: 1)))]
    doc.mosaics = [CGRect(x: 0, y: 0, width: 200, height: 100)]
    let out = rgba(try Renderer.flatten(doc), in: CGColorSpace(name: CGColorSpace.sRGB)!)
    // 矢印の軸の中心はピンクのまま
    #expect(pixel(out, width: 200, x: 100, y: 50) == [0xFF, 0x2D, 0x6C, 0xFF])
}

// MARK: - 矢印の形・当たり判定

@Test func arrowHeadMatchesSkitchMeasurements() {
    // 太さ3・長い矢印: 矢じり約35px、全長41px なら約17px
    let s3 = Stroke(width: .w3, unit: 1)
    #expect(ArrowGeometry.headLength(length: 684, stroke: s3) == 35)
    #expect(abs(ArrowGeometry.headLength(length: 41, stroke: s3) - 17) < 1)
    let box = ArrowGeometry.path(start: CGPoint(x: 0, y: 100), end: CGPoint(x: 684, y: 100), stroke: s3).boundingBox
    #expect(abs(box.height - 35) <= 2)
    // Retina（1pt = 2px）で置いた矢印は、ピクセルでちょうど2倍（見た目は同じ）
    #expect(ArrowGeometry.headLength(length: 1368, stroke: Stroke(width: .w3, unit: 2)) == 70)
}

@Test func hitTestPicksTopmostAndMoves() {
    let a = Annotation.arrow(ArrowObject(start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 0), color: .red, stroke: Stroke(width: .w3, unit: 1)))
    let b = Annotation.arrow(ArrowObject(start: CGPoint(x: 50, y: -50), end: CGPoint(x: 50, y: 50), color: .blue, stroke: Stroke(width: .w3, unit: 1)))
    #expect(HitTest.annotation(at: CGPoint(x: 50, y: 1), in: [a, b], tolerance: 4)?.id == b.id)
    #expect(HitTest.annotation(at: CGPoint(x: 10, y: 2), in: [a, b], tolerance: 4)?.id == a.id)
    #expect(HitTest.annotation(at: CGPoint(x: 10, y: 40), in: [a, b], tolerance: 4) == nil)
    guard case .arrow(let moved) = a.offsetBy(dx: 5, dy: 7) else { Issue.record(); return }
    #expect(moved.start == CGPoint(x: 5, y: 7) && moved.end == CGPoint(x: 105, y: 7))
}

// MARK: - モザイクの粗さと文字認識（スパイク用の測定）

/// 通常の画面の文字（黒・白地）を描いた画像
func textImage(_ s: String, pointSize: CGFloat, scale: CGFloat) -> CGImage {
    let font = NSFont.systemFont(ofSize: pointSize * scale)
    let str = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor.black])
    let size = str.size()
    let w = Int(ceil(size.width + 40 * scale)), h = Int(ceil(size.height + 40 * scale))
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    str.draw(at: CGPoint(x: 20 * scale, y: 20 * scale))
    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

func ocr(_ img: CGImage) throws -> String {
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.recognitionLanguages = ["ja-JP", "en-US"]
    req.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: img).perform([req])
    return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined()
}

/// 元の文字列のうち、順序を保って読み取れた文字の割合（LCS / 元の長さ）
func recovered(_ truth: String, _ got: String) -> Double {
    let a = Array(truth.filter { !$0.isWhitespace }), b = Array(got.filter { !$0.isWhitespace })
    guard !a.isEmpty, !b.isEmpty else { return 0 }
    var dp = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
    for i in 1...a.count { for j in 1...b.count {
        dp[i][j] = a[i - 1] == b[j - 1] ? dp[i - 1][j - 1] + 1 : max(dp[i - 1][j], dp[i][j - 1])
    } }
    return Double(dp[a.count][b.count]) / Double(a.count)
}

@Test func mosaicDefeatsOCR() throws {
    let samples = ["パスワード: hunter2-Kx9", "user@example.com 090-1234-5678", "請求書番号 INV-2026-0417"]
    let outDir = ProcessInfo.processInfo.environment["SHIRUSHI_SPIKE_OUT"].map { URL(fileURLWithPath: $0) }
    var report = ["sample\tpt\tscale\tblock\trecovered"]
    var worstAtMinimum = 0.0
    for (si, s) in samples.enumerated() {
        for pt in [11.0, 13.0, 16.0, 24.0] as [CGFloat] {
            for scale in [1.0, 2.0] as [CGFloat] {
                let img = textImage(s, pointSize: pt, scale: scale)
                let baseline = recovered(s, try ocr(img))
                report.append("\(si)\t\(Int(pt))\t\(Int(scale))x\tnone\t\(String(format: "%.2f", baseline))")
                for blockPt in [4, 6, 8, 10, 12, 16] {
                    let block = Int(CGFloat(blockPt) * scale)
                    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
                    let ctx = Renderer.makeContext(width: img.width, height: img.height, colorSpace: cs)!
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
                    Mosaic.pixelate(buffer: ctx.data!.bindMemory(to: UInt8.self, capacity: ctx.bytesPerRow * img.height),
                                    width: img.width, height: img.height, bytesPerRow: ctx.bytesPerRow,
                                    rect: CGRect(x: 0, y: 0, width: img.width, height: img.height), block: block)
                    let m = ctx.makeImage()!
                    let r = recovered(s, try ocr(m))
                    report.append("\(si)\t\(Int(pt))\t\(Int(scale))x\t\(blockPt)pt\t\(String(format: "%.2f", r))")
                    if CGFloat(blockPt) >= Mosaic.minimumBlock { worstAtMinimum = max(worstAtMinimum, r) }
                    if let outDir, pt == 13, scale == 2 {
                        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
                        try ImageCodec.encode(m, dpi: CGSize(width: 144, height: 144))
                            .write(to: outDir.appendingPathComponent("mosaic-s\(si)-13pt@2x-block\(blockPt)pt.png"))
                        try ImageCodec.encode(img, dpi: CGSize(width: 144, height: 144))
                            .write(to: outDir.appendingPathComponent("mosaic-s\(si)-13pt@2x-original.png"))
                    }
                }
            }
        }
    }
    let text = report.joined(separator: "\n")
    if let outDir { try text.write(to: outDir.appendingPathComponent("mosaic-ocr.tsv"), atomically: true, encoding: .utf8) }
    print(text)
    // 下限以上の粗さでは、文字列としてほとんど読み取れないこと
    #expect(worstAtMinimum < 0.2, "最小ブロックでも読み取れた割合: \(worstAtMinimum)")
}

// MARK: - 見た目の比較用（SHIRUSHI_SPIKE_OUT がある時だけ画像を書き出す）

@Test func renderLookSample() throws {
    guard let out = ProcessInfo.processInfo.environment["SHIRUSHI_SPIKE_OUT"] else { return }
    let w = 760, h = 560
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(CGColor(srgbRed: 0x3B / 255, green: 0x79 / 255, blue: 0xD8 / 255, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: 200)) // 下部を青地に
    var doc = CanvasState(image: LoadedImage(cgImage: ctx.makeImage()!))
    // 001_arrow.png と同じ配置
    let arrows: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(17, 36, 58, 36), (20, 68, 98, 70), (22, 117, 148, 112), (23, 169, 707, 162), (30, 208, 358, 445)]
    for a in arrows {
        doc.annotations.append(.arrow(ArrowObject(start: CGPoint(x: a.0, y: a.1), end: CGPoint(x: a.2, y: a.3), color: .pink, stroke: Stroke(width: .w3, unit: 1))))
    }
    for (i, wd) in StrokeWidth.allCases.enumerated() {
        doc.annotations.append(.arrow(ArrowObject(start: CGPoint(x: 420, y: 230 + CGFloat(i) * 22), end: CGPoint(x: 740, y: 230 + CGFloat(i) * 22), color: .pink, stroke: Stroke(width: wd, unit: 1))))
    }
    for (i, c) in PaletteColor.allCases.enumerated() {
        doc.annotations.append(.text(TextObject(origin: CGPoint(x: 10 + CGFloat(i) * 92, y: 370), text: ["赤", "橙", "黄", "緑", "青", "ピンク", "白", "黒"][i], fontSize: 26, color: c)))
    }
    doc.annotations.append(.text(TextObject(origin: CGPoint(x: 60, y: 420), text: "aiuoe123\nあいうえお123", fontSize: 50, color: .pink)))
    doc.annotations.append(.text(TextObject(origin: CGPoint(x: 420, y: 200), text: "日本語を入力します", fontSize: 22, color: .pink)))
    doc.annotations.append(.text(TextObject(origin: CGPoint(x: 470, y: 470), text: "本入", fontSize: 60, color: .pink)))
    let img = try Renderer.flatten(doc)
    try ImageCodec.encode(img, dpi: CGSize(width: 72, height: 72))
        .write(to: URL(fileURLWithPath: out).appendingPathComponent("look-sample.png"))
}

// MARK: - 複数行のテキスト（test003.png: 3行のうち2行しか描かれなかった）

@Test func multiLineTextKeepsAllLines() {
    let three = TextStyle.glyphPath(text: "aiueokakikukeko\nsasisusesotatituteto\nnaninuneno", fontSize: 20)
    let one = TextStyle.glyphPath(text: "aiueokakikukeko", fontSize: 20)
    // 3行目の文字まで輪郭に入っていること
    #expect(three.path.boundingBox.height > one.path.boundingBox.height * 2.5)
    #expect(three.size.height >= three.path.boundingBox.maxY)
    let mixed = TextStyle.glyphPath(text: "あいうえお\naiueo\nかきくけこ", fontSize: 20)
    #expect(mixed.path.boundingBox.height > one.path.boundingBox.height * 2.5)
}

// 日本語の行だけ行間が広がると、入力欄の文字と縁取りがずれる（改行後の未確定の文字で発覚）
@Test func everyLineHasTheSameHeight() {
    let lh = TextStyle.lineHeight(for: 20)
    let jp = TextStyle.glyphPath(text: "あいう\nかきく\nさしす", fontSize: 20)
    let en = TextStyle.glyphPath(text: "abc\ndef\nghi", fontSize: 20)
    #expect(jp.size.height == ceil(lh * 3))
    #expect(en.size.height == jp.size.height)
    // 3行目の文字の下端が、3行目の中に収まっている
    #expect(jp.path.boundingBox.maxY <= lh * 3)
    #expect(jp.path.boundingBox.maxY > lh * 2.5)
}

// MARK: - フォントの選択

@Test func textUsesChosenFontWithSameLineHeight() {
    let std = TextStyle.glyphPath(text: "Agy\nあいう", fontSize: 20)
    let futura = TextStyle.glyphPath(text: "Agy\nあいう", fontSize: 20, fontName: "Futura-Bold")
    #expect(futura.path.boundingBox != std.path.boundingBox)
    #expect(futura.size.height == std.size.height)
    // 見つからない名前は標準のフォント
    let unknown = TextStyle.glyphPath(text: "Agy\nあいう", fontSize: 20, fontName: "NoSuchFont-XYZ")
    #expect(unknown.path.boundingBox == std.path.boundingBox)
}

@Test func textWithoutFontNameStillDecodes() throws {
    // フォントを選べるようになる前にコピーしたテキスト
    let t = TextObject(origin: .zero, text: "a", fontSize: 20, color: .red)
    var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as! [String: Any]
    json.removeValue(forKey: "fontName")
    let old = try JSONDecoder().decode(TextObject.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(old.fontName == nil)
    var named = t
    named.fontName = "Futura-Bold"
    #expect(try JSONDecoder().decode(TextObject.self, from: JSONEncoder().encode(named)).fontName == "Futura-Bold")
}

// MARK: - MVP: 図形・トリミング・ハンドル・コピー

func whiteCanvas(_ w: Int, _ h: Int) -> CanvasState {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    return CanvasState(image: LoadedImage(cgImage: ctx.makeImage()!))
}

@Test func cropExportsOnlyTheRegionAndKeepsObjectPositions() throws {
    var doc = whiteCanvas(200, 100)
    // 元画像の (60, 30) に赤い点（太さ7の極短ライン）
    doc.annotations = [.line(LineObject(start: CGPoint(x: 60, y: 30), end: CGPoint(x: 60.1, y: 30), color: .red, stroke: Stroke(width: .w7, unit: 1)))]
    doc.crop = CGRect(x: 50, y: 20, width: 80, height: 40)
    let out = try Renderer.flatten(doc)
    #expect(out.width == 80 && out.height == 40)
    let px = rgba(out, in: CGColorSpace(name: CGColorSpace.sRGB)!)
    // トリミング後は (10, 10) に来る
    #expect(pixel(px, width: 80, x: 10, y: 10) == [0xFF, 0x25, 0x00, 0xFF])
    #expect(pixel(px, width: 80, x: 70, y: 30) == [0xFF, 0xFF, 0xFF, 0xFF])
}

@Test func outlinedShapeIsGrabbedOnlyOnItsEdge() {
    let stroke = Stroke(width: .w3, unit: 1)
    let outlined = Annotation.shape(ShapeObject(kind: .rectangle, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 110, y: 60), filled: false, color: .pink, stroke: stroke))
    let filled = Annotation.shape(ShapeObject(kind: .oval, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 110, y: 60), filled: true, color: .pink, stroke: stroke))
    #expect(HitTest.hits(outlined, CGPoint(x: 10, y: 35), 4))
    #expect(!HitTest.hits(outlined, CGPoint(x: 60, y: 35), 4))
    #expect(HitTest.hits(filled, CGPoint(x: 60, y: 35), 4))
    #expect(!HitTest.hits(filled, CGPoint(x: 12, y: 12), 1)) // 楕円の外（角）
    let line = Annotation.line(LineObject(start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 100), color: .blue, stroke: stroke))
    #expect(HitTest.hits(line, CGPoint(x: 52, y: 50), 4))
    #expect(!HitTest.hits(line, CGPoint(x: 80, y: 20), 4))
}

@Test func handlesResizeShapesAndText() {
    let stroke = Stroke(width: .w3, unit: 1)
    let rect = Annotation.shape(ShapeObject(kind: .rectangle, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 110, y: 60), filled: false, color: .pink, stroke: stroke))
    // 右下の角を動かすと、左上は固定
    guard case .shape(let r2) = Handle.corner(2).apply(to: rect, at: CGPoint(x: 210, y: 90), shift: false, minFont: 6) else { Issue.record(); return }
    #expect(r2.rect == CGRect(x: 10, y: 10, width: 200, height: 80))
    // Shift で正方形
    guard case .shape(let r3) = Handle.corner(2).apply(to: rect, at: CGPoint(x: 210, y: 90), shift: true, minFont: 6) else { Issue.record(); return }
    #expect(r3.rect.width == r3.rect.height)

    let text = Annotation.text(TextObject(origin: CGPoint(x: 0, y: 0), text: "しるし", fontSize: 20, color: .pink))
    let b = TextStyle.bounds(of: { if case .text(let t) = text { return t } else { fatalError() } }())
    guard case .text(let big) = Handle.textSize.apply(to: text, at: CGPoint(x: b.maxX * 2, y: b.maxY * 2), shift: false, minFont: 6) else { Issue.record(); return }
    #expect(abs(big.fontSize - 40) < 0.5)
    // 右のハンドルで折り返し幅を狭めると、行が増えて高さが伸びる
    guard case .text(let narrow) = Handle.textRight.apply(to: text, at: CGPoint(x: 30, y: 0), shift: false, minFont: 6) else { Issue.record(); return }
    #expect(narrow.wrapWidth != nil)
    #expect(TextStyle.bounds(of: narrow).height > b.height * 1.5)
}

@Test func objectClipboardRoundTripAndFileName() throws {
    let pb = NSPasteboard(name: NSPasteboard.Name("shirushi-test-\(UUID().uuidString)"))
    defer { pb.releaseGlobally() }
    let anns: [Annotation] = [
        .shape(ShapeObject(kind: .roundedRectangle, start: .zero, end: CGPoint(x: 40, y: 20), filled: true, color: .green, stroke: Stroke(width: .w7, unit: 2))),
        .text(TextObject(origin: CGPoint(x: 5, y: 6), text: "テスト", fontSize: 30, wrapWidth: 120, color: .yellow)),
    ]
    try AnnotationClipboard.write(anns, to: pb)
    #expect(AnnotationClipboard.read(from: pb) == anns)
    #expect(PasteboardIO.readImage(from: pb) == nil)

    var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 5; c.hour = 9; c.minute = 3; c.second = 7
    let d = Calendar.current.date(from: c)!
    #expect(ExportName.defaultFileName(for: d) == "Annotated_20261205-090307.png")
}

// MARK: - はみ出したオブジェクトで画像を広げる（SPEC 5.10）

@Test func overflowingObjectsExpandTheExportWithWhite() throws {
    // 黒い画像にして、広げた白い部分と見分ける
    let ctx = CGContext(data: nil, width: 100, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 60))
    var doc = CanvasState(image: LoadedImage(cgImage: ctx.makeImage()!))
    let stroke = Stroke(width: .w3, unit: 1)
    // 左上へ 20px はみ出す四角（枠の太さ3なので、外側へさらに 1.5px）
    doc.annotations = [.shape(ShapeObject(kind: .rectangle, start: CGPoint(x: -20, y: -20), end: CGPoint(x: 30, y: 30),
                                          filled: false, color: .red, stroke: stroke))]
    #expect(doc.outputRect == CGRect(x: -22, y: -22, width: 122, height: 82))
    let out = try Renderer.flatten(doc)
    #expect(out.width == 122 && out.height == 82)
    let px = rgba(out, in: CGColorSpace(name: CGColorSpace.sRGB)!)
    // 広げた部分は白、元画像は黒のまま、枠は赤
    #expect(pixel(px, width: 122, x: 1, y: 60) == [0xFF, 0xFF, 0xFF, 0xFF])
    #expect(pixel(px, width: 122, x: 100, y: 60) == [0x00, 0x00, 0x00, 0xFF])
    #expect(pixel(px, width: 122, x: 2, y: 20) == [0xFF, 0x25, 0x00, 0xFF])

    // 中へ戻せば元の大きさ
    doc.annotations = doc.annotations.map { $0.offsetBy(dx: 40, dy: 25) }
    #expect(doc.outputRect == doc.fullRect)
    let back = try Renderer.flatten(doc)
    #expect(back.width == 100 && back.height == 60)
}

@Test func croppedDocumentDoesNotExpand() throws {
    var doc = whiteCanvas(200, 100)
    doc.crop = CGRect(x: 50, y: 20, width: 80, height: 40)
    doc.annotations = [.line(LineObject(start: CGPoint(x: -50, y: 10), end: CGPoint(x: 300, y: 10), color: .red, stroke: Stroke(width: .w7, unit: 1)))]
    #expect(doc.outputRect == CGRect(x: 50, y: 20, width: 80, height: 40))
    let out = try Renderer.flatten(doc)
    #expect(out.width == 80 && out.height == 40)
}

@Test func emptyTextDoesNotExpand() {
    var doc = whiteCanvas(100, 60)
    doc.annotations = [.text(TextObject(origin: CGPoint(x: 300, y: 300), text: "", fontSize: 22, color: .pink))]
    #expect(doc.outputRect == doc.fullRect)
}

// MARK: - アップデートの確認（SPEC 5.11）

@Test func versionsCompareNumerically() {
    #expect(AppVersion("v0.2.0")! > AppVersion("0.1.0")!)
    #expect(AppVersion("0.10.0")! > AppVersion("0.9.9")!)
    #expect(AppVersion("1.2")! == AppVersion("v1.2.0")!)
    #expect(AppVersion("1.2.3")!.description == "1.2.3")
    #expect(AppVersion("0.2.0-beta") == nil)
    #expect(AppVersion("") == nil)
}

@Test func latestReleaseSkipsPrereleases() {
    let ok = #"{"tag_name":"v0.2.0","html_url":"https://github.com/a2cnsmr/shirushi/releases/tag/v0.2.0","prerelease":false,"draft":false}"#
    let r = LatestRelease.parse(Data(ok.utf8))
    #expect(r?.version == AppVersion("0.2.0")!)
    #expect(r?.pageURL.absoluteString == "https://github.com/a2cnsmr/shirushi/releases/tag/v0.2.0")
    let pre = #"{"tag_name":"v0.3.0","html_url":"https://example.com","prerelease":true,"draft":false}"#
    #expect(LatestRelease.parse(Data(pre.utf8)) == nil)
    #expect(LatestRelease.parse(Data("not json".utf8)) == nil)
}

// MARK: - 書き出しの失敗（途中の画像で代用しない）

@Test func tooLargeExportFailsInsteadOfDroppingObjects() {
    var doc = whiteCanvas(100, 60)
    // はみ出したオブジェクトを遠くへ動かして、上限を超える大きさにする
    doc.annotations = [.shape(ShapeObject(kind: .rectangle, start: CGPoint(x: 40_000, y: 10), end: CGPoint(x: 40_050, y: 40),
                                          filled: true, color: .black, stroke: Stroke(width: .w3, unit: 1)))]
    #expect(throws: RenderError.tooLarge(width: 40_050, height: 60)) { try Renderer.flatten(doc) }
}

// MARK: - 保存した時点の判定（閉じる時の確認）

@Test func exportedPointsSurviveImageReplacement() {
    let a = whiteCanvas(10, 10).image.cgImage, b = whiteCanvas(20, 20).image.cgImage
    var p = ExportedPoints()
    // A を取り込み(1)、描いて(2)保存。B に置き換え(3)
    p.mark(image: a, state: 1)
    p.mark(image: a, state: 2)
    p.mark(image: b, state: 3)
    #expect(p.isExported(image: b, state: 3))
    // Undo で A の保存した時点(2)に戻る → 未保存ではない
    #expect(p.isExported(image: a, state: 2))
    // 同じ画像では最後に保存した時点だけ。取り込んだ時点(1)へ戻ると未保存
    #expect(!p.isExported(image: a, state: 1))
    // A に描いた未保存の状態
    #expect(!p.isExported(image: a, state: 4))
}

@Test func saveTargetsFollowTheImage() {
    let a = whiteCanvas(10, 10).image.cgImage, b = whiteCanvas(20, 20).image.cgImage
    let x = URL(fileURLWithPath: "/tmp/a.png"), y = URL(fileURLWithPath: "/tmp/b.png")
    var t = SaveTargets()
    // A を保存していない → B に置き換えて Y に保存 → Undo で A に戻ると、保存先はない（ダイアログ）
    t.set(y, for: b)
    #expect(t.url(for: b) == y)
    #expect(t.url(for: a) == nil)
    // A を X に保存していれば、A に戻った時は X
    t.set(x, for: a)
    #expect(t.url(for: a) == x)
    #expect(t.url(for: b) == y)
    // 同じ画像で保存し直せば、新しい保存先に変わる
    let z = URL(fileURLWithPath: "/tmp/c.png")
    t.set(z, for: a)
    #expect(t.url(for: a) == z)
}

// MARK: - レインボー（SPEC 5.3）

func whiteDoc(width: Int, height: Int) -> CanvasState {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return CanvasState(image: LoadedImage(cgImage: ctx.makeImage()!))
}

/// 赤（0）から紫（1）までのどのあたりか。色相で見る（赤 0°→ 紫 約280°）
func rainbowHue(_ p: [UInt8]) -> CGFloat {
    let c = NSColor(srgbRed: CGFloat(p[0]) / 255, green: CGFloat(p[1]) / 255, blue: CGFloat(p[2]) / 255, alpha: 1)
    return c.hueComponent * 360
}

@Test func rainbowArrowRunsRedToVioletAndStretchesWithLength() throws {
    let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    func render(length: CGFloat) throws -> [UInt8] {
        var doc = whiteDoc(width: 440, height: 100)
        doc.annotations = [.arrow(ArrowObject(start: CGPoint(x: 10, y: 50), end: CGPoint(x: 10 + length, y: 50),
                                              color: .rainbow, stroke: Stroke(width: .w15, unit: 1)))]
        return rgba(try Renderer.flatten(doc), in: sRGB)
    }
    let short = try render(length: 200), long = try render(length: 400)
    // 根元は赤、先端の近くは紫
    let root = pixel(long, width: 440, x: 12, y: 50)
    #expect(root[0] > 230 && root[1] < 80 && root[2] < 40)
    #expect(rainbowHue(pixel(long, width: 440, x: 400, y: 50)) > 240)
    // 長さを2倍にすると、同じ色の位置も根元から2倍の距離に移る（色相は一周しない）
    for f in [0.25, 0.5] as [CGFloat] {
        let hs = rainbowHue(pixel(short, width: 440, x: Int(10 + 200 * f), y: 50))
        let hl = rainbowHue(pixel(long, width: 440, x: Int(10 + 400 * f), y: 50))
        #expect(abs(hs - hl) < 8)
    }
    #expect(rainbowHue(pixel(long, width: 440, x: 110, y: 50)) < rainbowHue(pixel(long, width: 440, x: 210, y: 50)))
    // 下側に影が付く（矢印の外の白が少し暗くなる）
    let below = pixel(long, width: 440, x: 200, y: 50 + 12)
    #expect(below[0] < 250 && below[0] == below[1])
}

@Test func rainbowFilledShapeRunsFromDragStartToEnd() throws {
    let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    var doc = whiteDoc(width: 300, height: 200)
    // 右下から左上へドラッグした丸
    doc.annotations = [.shape(ShapeObject(kind: .oval, start: CGPoint(x: 290, y: 190), end: CGPoint(x: 10, y: 10),
                                          filled: true, color: .rainbow, stroke: Stroke(width: .w3, unit: 1)))]
    let out = rgba(try Renderer.flatten(doc), in: sRGB)
    // 始点側（右下）が赤寄り、終点側（左上）が紫寄り
    #expect(rainbowHue(pixel(out, width: 300, x: 220, y: 150)) < 60)
    #expect(rainbowHue(pixel(out, width: 300, x: 80, y: 50)) > 200)
    // 丸の外（四隅）は元画像の白のまま
    #expect(pixel(out, width: 300, x: 15, y: 15) == [255, 255, 255, 255])
    #expect(pixel(out, width: 300, x: 285, y: 185) == [255, 255, 255, 255])
}

@Test func rainbowOnlyForArrowsAndFilledShapes() {
    let st = Stroke(width: .w3, unit: 1)
    let filled = Annotation.shape(ShapeObject(kind: .rectangle, start: .zero, end: CGPoint(x: 50, y: 50),
                                              filled: true, color: .rainbow, stroke: st))
    #expect(filled.supportsRainbow)
    #expect(Annotation.arrow(ArrowObject(start: .zero, end: CGPoint(x: 50, y: 0), color: .red, stroke: st)).supportsRainbow)
    #expect(!Annotation.line(LineObject(start: .zero, end: CGPoint(x: 50, y: 0), color: .red, stroke: st)).supportsRainbow)
    #expect(!Annotation.text(TextObject(origin: .zero, text: "a", fontSize: 20, color: .red)).supportsRainbow)
    // 枠のみにしたら、レインボーは単色に戻る。塗りつぶしのまま形だけ変えるならそのまま
    let outlined = filled.withShapeStyle(kind: .oval, filled: false, solidFallback: .blue)
    guard case .shape(let o) = outlined else { Issue.record(); return }
    #expect(o.kind == .oval && !o.filled && o.color == .blue)
    #expect(filled.withShapeStyle(kind: .oval, filled: true, solidFallback: .blue).color == .rainbow)
    #expect(!PaletteColor.solidColors.contains(.rainbow) && PaletteColor.solidColors.count == 8)
}

