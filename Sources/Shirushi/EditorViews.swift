import AppKit
import ShirushiCore
import SwiftUI
import UniformTypeIdentifiers

struct EditorRootView: View {
    @ObservedObject var model: EditorModel
    let controller: EditorWindowController

    var body: some View {
        VStack(spacing: 0) {
            TopBar(model: model, controller: controller)
            Divider()
            HStack(spacing: 0) {
                ToolbarView(model: model)
                Divider()
                Group {
                    if model.document != nil {
                        CanvasRepresentable(model: model)
                    } else {
                        EmptyStateView(model: model, controller: controller)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                    _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
                        if let url { DispatchQueue.main.async { controller.load(fileURL: url) } }
                    }
                    return true
                }
            }
        }
    }
}

/// 上部: 左に画像のサイズとトリミングの案内、右に倍率・コピー・保存（SPEC 7）
struct TopBar: View {
    @ObservedObject var model: EditorModel
    let controller: EditorWindowController

    var body: some View {
        HStack(spacing: 10) {
            if let size = imageSize {
                Text("\(Int(size.width)) × \(Int(size.height)) px")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help("書き出すときのサイズ（ピクセル）")
            }
            if model.tool == .crop {
                Text("残す範囲をドラッグ → Enter で確定、Esc で取り消し").foregroundStyle(.secondary)
                Button("確定") { model.applyPendingCrop() }.disabled(model.pendingCrop == nil)
                Button("取り消し") { model.cancelPendingCrop() }
            }
            Spacer()
            if model.document != nil {
                HStack(spacing: 2) {
                    Button { controller.zoomOut(nil) } label: { Image(systemName: "minus.magnifyingglass") }
                        .help("縮小（Cmd+-）")
                    Button { controller.zoomToFit(nil) } label: {
                        Text(model.zoom.map { "\(Int(($0 * (model.document?.image.pixelsPerPoint ?? 1) * 100).rounded()))%" } ?? "全体")
                            .monospacedDigit().frame(minWidth: 44)
                    }
                    .help("ウインドウに合わせる（Cmd+9）")
                    Button { controller.zoomIn(nil) } label: { Image(systemName: "plus.magnifyingglass") }
                        .help("拡大（Cmd++）")
                }
                .buttonStyle(.borderless)
            }
            Button { controller.copyImage(nil) } label: { Label("コピー", systemImage: "doc.on.doc") }
                .help("画像全体をコピー（Cmd+Shift+C）")
                .disabled(model.document == nil)
            Button { controller.saveDocument(nil) } label: { Label("保存", systemImage: "square.and.arrow.down") }
                .help("PNG で保存（Cmd+S）")
                .disabled(model.document == nil)
        }
        .controlSize(.regular)
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    /// 書き出す範囲のピクセル数（はみ出しで広がった分を含む）。トリミング中は選んでいる範囲のサイズを出す
    private var imageSize: CGSize? {
        guard let doc = model.document else { return nil }
        if model.tool == .crop, let rect = model.pendingCrop {
            let r = rect.integral.intersection(doc.fullRect)
            if !r.isNull { return r.size }
        }
        return doc.outputRect.size
    }
}

/// 左の縦ツールバー。Skitch と同じく、道具を上に、色と太さを下部に置く（SPEC 7）
struct ToolbarView: View {
    @ObservedObject var model: EditorModel
    @State private var showColors = false
    @State private var showWidths = false
    @State private var showShapes = false

    var body: some View {
        VStack(spacing: 6) {
            Spacer().frame(height: 6)
            ForEach(Tool.allCases) { t in
                if t == .shape {
                    shapeButton
                } else {
                    toolButton(t)
                }
            }
            Spacer()
            Divider().frame(width: 36)
            Button { showColors.toggle() } label: {
                Circle().fill(model.color.swatch)
                    .overlay(Circle().stroke(Color.secondary.opacity(0.6), lineWidth: 1))
                    .frame(width: 22, height: 22)
                    .frame(width: 36, height: 32)
            }
            .buttonStyle(.plain)
            .help("色")
            .popover(isPresented: $showColors, arrowEdge: .trailing) { colorGrid }

            Button { showWidths.toggle() } label: {
                Capsule().fill(Color.primary.opacity(0.75))
                    .frame(width: 24, height: max(2, min(model.width.points, 12)))
                    .frame(width: 36, height: 32)
            }
            .buttonStyle(.plain)
            .help("太さ")
            .popover(isPresented: $showWidths, arrowEdge: .trailing) { widthList }
            Spacer().frame(height: 10)
        }
        .frame(width: 56)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func toolButton(_ t: Tool) -> some View {
        Button { model.tool = t } label: { toolIcon(t) }
            .buttonStyle(.plain)
            .help(t.label)
    }

    private func toolIcon(_ t: Tool) -> some View {
        Image(systemName: t.symbol(shape: model.shapeKind) + (t == .shape && model.shapeFilled ? ".fill" : ""))
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 38, height: 36)
            .foregroundStyle(model.tool == t ? Color.white : Color.secondary)
            .background(RoundedRectangle(cornerRadius: 7).fill(model.tool == t ? Color.gray : Color.clear))
            .contentShape(Rectangle())
    }

    /// 図形は1つのツールの中で形を選ぶ（SPEC 5.4）。色・太さと同じく吹き出しで選ぶ
    private var shapeButton: some View {
        Button {
            model.tool = .shape
            showShapes.toggle()
        } label: { toolIcon(.shape) }
            .buttonStyle(.plain)
            .help("図形")
            .popover(isPresented: $showShapes, arrowEdge: .trailing) { shapeGrid }
    }

    /// 上の段が枠のみ、下の段が塗りつぶし
    private var shapeGrid: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach([false, true], id: \.self) { filled in
                GridRow {
                    ForEach(ShapeKind.allCases, id: \.self) { k in
                        let isCurrent = model.shapeKind == k && model.shapeFilled == filled
                        Button {
                            model.setShapeStyle(kind: k, filled: filled)
                            showShapes = false
                        } label: {
                            ShapeSample(kind: k, filled: filled, style: model.color(supportingRainbow: filled).swatch)
                                .frame(width: 34, height: 26)
                                .padding(6)
                                .background(RoundedRectangle(cornerRadius: 6)
                                    .fill(isCurrent ? Color.accentColor.opacity(0.2) : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(k.displayName + (filled ? "（塗りつぶし）" : ""))
                    }
                }
            }
        }
        .padding(10)
    }

    private var colorGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 8), count: 4), spacing: 8) {
            // レインボーは矢印と塗りつぶしの図形の時だけ出す（SPEC 5.3）
            ForEach(PaletteColor.solidColors + (model.rainbowAvailable ? [.rainbow] : []), id: \.self) { c in
                Button {
                    model.setColor(c)
                    showColors = false
                } label: {
                    Circle().fill(c.swatch)
                        .overlay(Circle().stroke(model.color == c ? Color.accentColor : Color.secondary.opacity(0.5),
                                                 lineWidth: model.color == c ? 3 : 1))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help(c.displayName)
            }
        }
        .padding(12)
    }

    private var widthList: some View {
        VStack(spacing: 4) {
            ForEach(StrokeWidth.allCases, id: \.self) { w in
                Button {
                    model.setWidth(w)
                    showWidths = false
                } label: {
                    HStack {
                        Capsule().fill(model.color.swatch)
                            .frame(width: 90, height: min(w.points, 24))
                        Text("\(w.rawValue)").monospacedDigit().frame(width: 24, alignment: .trailing)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(model.width == w ? Color.accentColor.opacity(0.2) : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
    }
}

struct EmptyStateView: View {
    @ObservedObject var model: EditorModel
    let controller: EditorWindowController

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 44)).foregroundStyle(.tertiary)
            Text("Cmd+V で貼り付け").font(.title2.bold())
            Text("ファイルを開く（Cmd+O）か、ここへドラッグ＆ドロップ").foregroundStyle(.secondary)
            if model.clipboardHasImage {
                Text("クリップボードに画像があります").foregroundStyle(.pink)
            }
            PasteButton(supportedContentTypes: [.png, .tiff, .image]) { providers in
                DispatchQueue.main.async { controller.pasteFromPasteButton(providers) }
            }
        }
        .padding()
    }
}

struct CanvasRepresentable: NSViewRepresentable {
    @ObservedObject var model: EditorModel

    func makeNSView(context: Context) -> CanvasScrollView {
        let v = CanvasScrollView(model: model)
        DispatchQueue.main.async { v.window?.makeFirstResponder(v.canvas) }
        return v
    }

    func updateNSView(_ v: CanvasScrollView, context: Context) {
        v.canvas.updateFrameSize()
    }
}

/// 図形の吹き出しの見本
struct ShapeSample: View {
    let kind: ShapeKind
    let filled: Bool
    let style: AnyShapeStyle

    var body: some View {
        switch kind {
        case .rectangle: styled(Rectangle())
        case .roundedRectangle: styled(RoundedRectangle(cornerRadius: 7))
        case .oval: styled(Ellipse())
        }
    }

    @ViewBuilder
    private func styled<S: InsettableShape>(_ shape: S) -> some View {
        if filled {
            shape.fill(style)
        } else {
            shape.inset(by: 1).stroke(style, lineWidth: 2.5)
        }
    }
}

extension PaletteColor {
    /// パレットなどに出す見本。レインボーは左から右へのグラデーション
    var swatch: AnyShapeStyle {
        guard self == .rainbow else { return AnyShapeStyle(Color(cgColor: cgColor)) }
        return AnyShapeStyle(LinearGradient(colors: PaletteColor.rainbowColors.map { Color(cgColor: $0) },
                                            startPoint: .leading, endPoint: .trailing))
    }
}
