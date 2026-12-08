#if DEBUG
import AppKit
import ShirushiCore

/// 開発用: 環境変数 SHIRUSHI_DEBUG_IMAGE の画像を開き、見本の描き込みを置いて、
/// ウィンドウの見た目を SHIRUSHI_DEBUG_SNAPSHOT（PNG のパス）に書き出して終了する。
enum DebugSnapshot {
    @MainActor
    static func runIfRequested(window wc: EditorWindowController) {
        let env = ProcessInfo.processInfo.environment
        guard let imagePath = env["SHIRUSHI_DEBUG_IMAGE"], let out = env["SHIRUSHI_DEBUG_SNAPSHOT"],
              let data = FileManager.default.contents(atPath: imagePath),
              let img = try? ImageCodec.load(data: data) else { return }
        let m = wc.model
        m.replaceImage(with: img)
        guard var d = m.document else { return }
        let W = d.pixelSize.width, H = d.pixelSize.height
        let s = Stroke(width: .w3, unit: d.image.pixelsPerPoint)
        d.annotations = [
            .arrow(ArrowObject(start: CGPoint(x: W * 0.15, y: H * 0.2), end: CGPoint(x: W * 0.4, y: H * 0.35), color: .pink, stroke: s)),
            .shape(ShapeObject(kind: .roundedRectangle, start: CGPoint(x: W * 0.5, y: H * 0.1), end: CGPoint(x: W * 0.8, y: H * 0.3), filled: false, color: .red, stroke: s)),
            .shape(ShapeObject(kind: .oval, start: CGPoint(x: W * 0.55, y: H * 0.45), end: CGPoint(x: W * 0.7, y: H * 0.6), filled: true, color: .yellow, stroke: s)),
            .line(LineObject(start: CGPoint(x: W * 0.1, y: H * 0.8), end: CGPoint(x: W * 0.45, y: H * 0.8), color: .blue, stroke: Stroke(width: .w7, unit: s.unit))),
            .text(TextObject(origin: CGPoint(x: W * 0.1, y: H * 0.5), text: "しるしを付ける\nShirushi", fontSize: 22 * s.unit, color: .pink)),
        ]
        d.mosaics = [CGRect(x: W * 0.75, y: H * 0.7, width: W * 0.2, height: H * 0.15)]
        // はみ出しの見本: 左上へはみ出す四角（SPEC 5.10）
        if env["SHIRUSHI_DEBUG_OVERFLOW"] != nil {
            d.annotations.append(.shape(ShapeObject(kind: .rectangle, start: CGPoint(x: -W * 0.1, y: -H * 0.2), end: CGPoint(x: W * 0.1, y: H * 0.15), filled: false, color: .red, stroke: s)))
        }
        if env["SHIRUSHI_DEBUG_CROP"] != nil { d.crop = CGRect(x: W * 0.05, y: H * 0.05, width: W * 0.8, height: H * 0.85) }
        m.setLive(d)
        m.selectedID = d.annotations[1].id
        if let tool = env["SHIRUSHI_DEBUG_TOOL"].flatMap(Tool.init(rawValue:)) { m.tool = tool }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard let view = wc.window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
            if let flat = m.document.flatMap({ try? Renderer.flatten($0) }) {
                try? ImageCodec.encode(flat, dpi: d.image.dpi).write(to: URL(fileURLWithPath: out.replacingOccurrences(of: ".png", with: "-export.png")))
            }
            exit(0)
        }
    }
}
#endif
