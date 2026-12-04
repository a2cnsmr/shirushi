import AppKit
import ShirushiCore
import SwiftUI
import UniformTypeIdentifiers

final class EditorWindowController: NSWindowController, NSWindowDelegate {
    let model = EditorModel()
    var onClose: (() -> Void)?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Shirushi（スパイク）"
        window.minSize = NSSize(width: 520, height: 380)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        model.window = window
        window.delegate = self
        window.contentView = NSHostingView(rootView: EditorRootView(model: model, controller: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    func windowDidBecomeKey(_ notification: Notification) {
        if model.document == nil { model.checkClipboardWithoutReading() }
    }

    func windowWillClose(_ notification: Notification) { onClose?() }

    // MARK: - 取り込み

    /// Cmd+V（編集メニューの「ペースト」）。ユーザー操作の貼り付けなので確認は出ない想定。
    /// 確認ダイアログの後では「ユーザー操作の直後」でなくなるため、先に読んでから確認する。
    @objc func paste(_ sender: Any?) {
        SpikeLog.log("Cmd+V / ペーストメニューで読み取り開始")
        guard let img = PasteboardIO.readImage(from: .general) else {
            SpikeLog.log("クリップボードに画像なし。accessBehavior = \(SpikeLog.accessBehavior)")
            NSSound.beep()
            return
        }
        SpikeLog.log("読み取り成功 \(img.cgImage.width)×\(img.cgImage.height)px, \(Int(img.dpi.width))dpi。accessBehavior = \(SpikeLog.accessBehavior)")
        confirmReplaceThen { self.model.replaceImage(with: img) }
    }

    /// 検証用: ボタンから直接クリップボードを読む（PasteButton を使わない場合に確認が出るか）
    func pasteFromCustomButton() {
        SpikeLog.log("自作ボタンで読み取り開始")
        guard let img = PasteboardIO.readImage(from: .general) else {
            SpikeLog.log("自作ボタン: 画像なし。accessBehavior = \(SpikeLog.accessBehavior)")
            return
        }
        SpikeLog.log("自作ボタン: 読み取り成功。accessBehavior = \(SpikeLog.accessBehavior)")
        model.replaceImage(with: img)
    }

    func pasteFromPasteButton(_ providers: [NSItemProvider]) {
        SpikeLog.log("PasteButton で受け取り（\(providers.count)件）")
        guard let p = providers.first else { return }
        let type = [UTType.png, .tiff, .image].first { p.hasItemConformingToTypeIdentifier($0.identifier) } ?? .image
        p.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
            DispatchQueue.main.async {
                guard let data, let img = try? ImageCodec.load(data: data) else {
                    SpikeLog.log("PasteButton: 画像を読めず"); return
                }
                SpikeLog.log("PasteButton: 読み取り成功 \(img.cgImage.width)×\(img.cgImage.height)px, \(Int(img.dpi.width))dpi。accessBehavior = \(SpikeLog.accessBehavior)")
                self.confirmReplaceThen { self.model.replaceImage(with: img) }
            }
        }
    }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard let window else { return }
        panel.beginSheetModal(for: window) { resp in
            guard resp == .OK, let url = panel.url,
                  let data = try? Data(contentsOf: url), let img = try? ImageCodec.load(data: data) else { return }
            self.confirmReplaceThen { self.model.replaceImage(with: img) }
        }
    }

    func load(fileURL url: URL) {
        guard let data = try? Data(contentsOf: url), let img = try? ImageCodec.load(data: data) else { return }
        confirmReplaceThen { self.model.replaceImage(with: img) }
    }

    /// 編集中の画像を置き換える前の確認（SPEC 5.2）
    private func confirmReplaceThen(_ action: @escaping () -> Void) {
        guard model.document != nil, let window else { action(); return }
        let alert = NSAlert()
        alert.messageText = "画像を置き換えますか？"
        alert.informativeText = "今の画像と描き込みは、取り消す（Cmd+Z）で戻せます。"
        alert.addButton(withTitle: "置き換える")
        alert.addButton(withTitle: "キャンセル")
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { action() } }
    }

    // MARK: - 書き出し

    /// Cmd+Shift+C: モザイクと描き込みを含む画像全体をコピー（SPEC 5.7）
    @objc func copyImage(_ sender: Any?) {
        guard let doc = model.document else { NSSound.beep(); return }
        do {
            try PasteboardIO.write(Renderer.flatten(doc), dpi: doc.image.dpi, to: .general)
            SpikeLog.log("画像全体をコピー \(doc.image.cgImage.width)×\(doc.image.cgImage.height)px, \(Int(doc.image.dpi.width))dpi")
        } catch {
            SpikeLog.log("コピー失敗: \(error)")
        }
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // paste: の判定ではクリップボードを調べない（調べると、ユーザー操作外の読み取りになり得る）
        if item.action == #selector(copyImage(_:)) { return model.document != nil }
        return true
    }
}
