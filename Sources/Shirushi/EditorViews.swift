import AppKit
import ShirushiCore
import SwiftUI
import UniformTypeIdentifiers

struct EditorRootView: View {
    @ObservedObject var model: EditorModel
    let controller: EditorWindowController

    var body: some View {
        HStack(spacing: 0) {
            ToolbarView(model: model)
            Divider()
            VStack(spacing: 0) {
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
                Divider()
                SpikeStatusView(model: model)
            }
        }
    }
}

/// Skitch と同じく、道具を上に、色と太さを下部に置く（SPEC 7）
struct ToolbarView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(spacing: 6) {
            Spacer().frame(height: 8)
            ForEach(Tool.allCases) { t in
                Button { model.tool = t } label: {
                    Image(systemName: t.symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .foregroundStyle(model.tool == t ? Color.white : Color.secondary)
                        .background(RoundedRectangle(cornerRadius: 7).fill(model.tool == t ? Color.gray : Color.clear))
                }
                .buttonStyle(.plain)
                .help(t.label)
            }
            Spacer()
            Divider().frame(width: 36)
            Menu {
                ForEach(PaletteColor.allCases, id: \.self) { c in
                    Button(c.rawValue) { model.color = c }
                }
            } label: {
                Circle().fill(Color(cgColor: model.color.cgColor))
                    .overlay(Circle().stroke(Color.secondary, lineWidth: 1))
                    .frame(width: 20, height: 20)
            }
            .menuStyle(.button).buttonStyle(.plain).frame(width: 36, height: 30)
            .help("色")
            Menu {
                ForEach(StrokeWidth.allCases, id: \.self) { w in
                    Button("\(w.rawValue) pt") { model.width = w }
                }
            } label: {
                Text("\(model.width.rawValue)").font(.system(size: 12, weight: .bold, design: .rounded))
                    .frame(width: 26, height: 22)
                    .background(Circle().stroke(Color.secondary, lineWidth: 1))
            }
            .menuStyle(.button).buttonStyle(.plain).frame(width: 36, height: 30)
            .help("太さ")
            Spacer().frame(height: 10)
        }
        .frame(width: 56)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct EmptyStateView: View {
    @ObservedObject var model: EditorModel
    let controller: EditorWindowController

    var body: some View {
        VStack(spacing: 16) {
            Text("Cmd+V で貼り付け").font(.title2.bold())
            Text("またはファイルを開く（Cmd+O）・ドラッグ＆ドロップ").foregroundStyle(.secondary)
            if model.clipboardHasImage {
                Text("クリップボードに画像があります").foregroundStyle(.pink)
            }
            PasteButton(supportedContentTypes: [.png, .tiff, .image]) { providers in
                DispatchQueue.main.async { controller.pasteFromPasteButton(providers) }
            }
            GroupBox("検証用") {
                Button("自作ボタンで読み込む（確認が出るか試す）") { controller.pasteFromCustomButton() }
                    .padding(4)
            }
            .frame(maxWidth: 360)
        }
        .padding()
    }
}

struct SpikeStatusView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(model.logLines.suffix(3).enumerated()), id: \.offset) { _, line in
                Text(line).lineLimit(1).truncationMode(.middle)
            }
            if model.logLines.isEmpty { Text(" ") }
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .textSelection(.enabled)
    }
}

struct CanvasRepresentable: NSViewRepresentable {
    @ObservedObject var model: EditorModel

    func makeNSView(context: Context) -> CanvasView {
        let v = CanvasView(model: model)
        DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
        return v
    }

    func updateNSView(_ v: CanvasView, context: Context) { v.needsDisplay = true }
}
