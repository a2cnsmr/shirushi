import AppKit
import ShirushiCore
import SwiftUI

enum Tool: String, CaseIterable, Identifiable {
    case arrow, text, mosaic
    var id: String { rawValue }
    var label: String {
        switch self {
        case .arrow: "矢印"
        case .text: "文字"
        case .mosaic: "モザイク"
        }
    }
    var symbol: String {
        switch self {
        case .arrow: "arrow.down.left"
        case .text: "textformat"
        case .mosaic: "checkerboard.rectangle"
        }
    }
}

/// 1ウィンドウ分の状態（SPEC 5.1: 画像・描き込み・Undo 履歴はウィンドウごとに独立）
@MainActor
final class EditorModel: ObservableObject {
    @Published private(set) var document: CanvasState? {
        didSet { refreshBaseIfNeeded() }
    }
    @Published var tool: Tool = .arrow
    @Published var color: PaletteColor = .pink
    @Published var width: StrokeWidth = .default
    @Published var selectedID: UUID?
    @Published var clipboardHasImage = false
    @Published var logLines: [String] = []

    /// モザイク適用済みの下地（描画のたびに作り直さない）
    private(set) var base: CGImage?
    private var baseKey: (CGImage, [CGRect])?

    weak var window: NSWindow?
    var undoManager: UndoManager? { window?.undoManager }

    private var logObserver: NSObjectProtocol?

    init() {
        logObserver = NotificationCenter.default.addObserver(forName: .spikeLog, object: nil, queue: .main) { [weak self] n in
            guard let line = n.object as? String else { return }
            MainActor.assumeIsolated {
                self?.logLines.append(line)
                if (self?.logLines.count ?? 0) > 6 { self?.logLines.removeFirst() }
            }
        }
    }

    private func refreshBaseIfNeeded() {
        guard let doc = document else { base = nil; baseKey = nil; return }
        if let k = baseKey, k.0 === doc.image.cgImage, k.1 == doc.mosaics { return }
        base = Renderer.composeBase(doc)
        baseKey = (doc.image.cgImage, doc.mosaics)
    }

    /// ドラッグ中など、Undo に積まない更新
    func setLive(_ doc: CanvasState?) { document = doc }

    /// 確定した変更。before を Undo 先として積む
    func commit(_ doc: CanvasState?, from before: CanvasState?, actionName: String) {
        document = doc
        registerUndo(restoring: before, actionName: actionName)
    }

    private func registerUndo(restoring old: CanvasState?, actionName: String) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { m in
            MainActor.assumeIsolated {
                let current = m.document
                m.document = old
                if let id = m.selectedID, old?.annotation(id: id) == nil { m.selectedID = nil }
                m.registerUndo(restoring: current, actionName: actionName)
            }
        }
        um.setActionName(actionName)
    }

    func replaceImage(with image: LoadedImage) {
        let before = document
        selectedID = nil
        commit(CanvasState(image: image), from: before, actionName: "画像の置き換え")
    }

    /// 中身を読まずに、型名の一覧だけで画像の有無を判定する（SPEC 5.8）。
    /// detectedMetadata(for: [\.contentType]) はファイル参照以外では Cocoa エラー 67587 になったため使わない（2026-12-04 確認）。
    /// 型名の一覧の参照で確認が出ないかは、確認が有効な環境でまだ検証していない。
    func checkClipboardWithoutReading() {
        let pb = NSPasteboard.general
        let found = pb.availableType(from: PasteboardIO.readableTypes)
        clipboardHasImage = found != nil
        SpikeLog.log("型名だけ確認: \(found?.rawValue ?? "画像なし")。accessBehavior = \(SpikeLog.accessBehavior)")
    }
}
