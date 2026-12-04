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
                                          color: .pink, width: 6))]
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

@Test func mosaicIsBlockAverageAndStaysInsideRegion() {
    let src = makeP3Image(width: 120, height: 80)
    var doc = CanvasState(image: LoadedImage(cgImage: src))
    let region = CGRect(x: 24, y: 12, width: 48, height: 36)
    doc.mosaics = [region]
    let block = Mosaic.blockSize(for: region, pixelsPerPoint: 1)
    #expect(block >= 12)

    let cs = CGColorSpace(name: CGColorSpace.displayP3)!
    let a = rgba(src, in: cs), b = rgba(Renderer.composeBase(doc), in: cs)
    // 範囲外は不変
    for (x, y) in [(0, 0), (23, 30), (72, 30), (50, 11), (50, 48), (119, 79)] {
        #expect(pixel(a, width: 120, x: x, y: y) == pixel(b, width: 120, x: x, y: y))
    }
    // 1マスの中は同じ色、隣のマスとは違う色
    #expect(pixel(b, width: 120, x: 24, y: 12) == pixel(b, width: 120, x: 24 + block - 1, y: 12 + block - 1))
    #expect(pixel(b, width: 120, x: 24, y: 12) != pixel(b, width: 120, x: 24 + block, y: 12))
}

@Test func annotationsStayAboveMosaic() {
    // 矢印を置いた後にモザイクをかけても、矢印はくっきり残る（SPEC 5.5）
    let white = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    white.setFillColor(CGColor(gray: 1, alpha: 1)); white.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
    var doc = CanvasState(image: LoadedImage(cgImage: white.makeImage()!))
    doc.annotations = [.arrow(ArrowObject(start: CGPoint(x: 10, y: 50), end: CGPoint(x: 190, y: 50),
                                          color: .pink, width: 3))]
    doc.mosaics = [CGRect(x: 0, y: 0, width: 200, height: 100)]
    let out = rgba(Renderer.flatten(doc), in: CGColorSpace(name: CGColorSpace.sRGB)!)
    // 矢印の軸の中心はピンクのまま
    #expect(pixel(out, width: 200, x: 100, y: 50) == [0xFF, 0x2D, 0x6C, 0xFF])
}

// MARK: - 矢印の形・当たり判定

@Test func arrowHeadMatchesSkitchMeasurements() {
    // 太さ3・長い矢印: 矢じり約35px、全長41px なら約17px
    #expect(ArrowGeometry.headLength(length: 684, width: 3) == 35)
    #expect(abs(ArrowGeometry.headLength(length: 41, width: 3) - 17) < 1)
    let box = ArrowGeometry.path(start: CGPoint(x: 0, y: 100), end: CGPoint(x: 684, y: 100), width: 3).boundingBox
    #expect(abs(box.height - 35) <= 2)
}

@Test func hitTestPicksTopmostAndMoves() {
    let a = Annotation.arrow(ArrowObject(start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 0), color: .red, width: 3))
    let b = Annotation.arrow(ArrowObject(start: CGPoint(x: 50, y: -50), end: CGPoint(x: 50, y: 50), color: .blue, width: 3))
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
        doc.annotations.append(.arrow(ArrowObject(start: CGPoint(x: a.0, y: a.1), end: CGPoint(x: a.2, y: a.3), color: .pink, width: 3)))
    }
    for (i, wd) in StrokeWidth.allCases.enumerated() {
        doc.annotations.append(.arrow(ArrowObject(start: CGPoint(x: 420, y: 230 + CGFloat(i) * 22), end: CGPoint(x: 740, y: 230 + CGFloat(i) * 22), color: .pink, width: wd.points)))
    }
    for (i, c) in PaletteColor.allCases.enumerated() {
        doc.annotations.append(.text(TextObject(origin: CGPoint(x: 10 + CGFloat(i) * 92, y: 370), text: ["赤", "橙", "黄", "緑", "青", "ピンク", "白", "黒"][i], fontSize: 26, color: c)))
    }
    doc.annotations.append(.text(TextObject(origin: CGPoint(x: 60, y: 420), text: "aiuoe123\nあいうえお123", fontSize: 50, color: .pink)))
    doc.annotations.append(.text(TextObject(origin: CGPoint(x: 420, y: 200), text: "日本語を入力します", fontSize: 22, color: .pink)))
    doc.annotations.append(.text(TextObject(origin: CGPoint(x: 470, y: 470), text: "本入", fontSize: 60, color: .pink)))
    let img = Renderer.flatten(doc)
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
