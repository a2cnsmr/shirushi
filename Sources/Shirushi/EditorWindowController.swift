import AppKit
import Combine
import ShirushiCore
import SwiftUI
import UniformTypeIdentifiers

final class EditorWindowController: NSWindowController, NSWindowDelegate {
    let model = EditorModel()
    var onClose: (() -> Void)?
    private var subscriptions = Set<AnyCancellable>()

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: 560, height: 400)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed // タブは持たない（SPEC 5.1）
        super.init(window: window)
        model.window = window
        window.delegate = self
        window.contentView = NSHostingView(rootView: EditorRootView(model: model, controller: self))
        updateTitle()
        model.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.updateTitle() }
            .store(in: &subscriptions)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateTitle() {
        guard let window else { return }
        window.title = model.saveURL?.lastPathComponent ?? "Shirushi"
        window.representedURL = model.saveURL
        window.isDocumentEdited = model.hasUnexportedChanges
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if model.document == nil { model.checkClipboardWithoutReading() }
        model.syncFontPanel() // フォントパネルは全ウィンドウで共通なので、前に出たウィンドウのフォントを見せる
    }

    func windowWillClose(_ notification: Notification) { onClose?() }

    /// コピーも保存もしていない変更があれば、閉じる前に確認する（SPEC 5.7）
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        model.finishPendingEdits?()
        guard model.hasUnexportedChanges else { return true }
        let alert = discardAlert()
        alert.beginSheetModal(for: sender) { resp in
            if resp == .alertFirstButtonReturn { sender.close() }
        }
        return false
    }

    private func discardAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "描き込みをコピーも保存もしていません"
        alert.informativeText = "閉じると、このウィンドウの描き込みは失われます。"
        alert.addButton(withTitle: "閉じる")
        alert.addButton(withTitle: "キャンセル")
        alert.buttons.first?.hasDestructiveAction = true
        return alert
    }

    // MARK: - 取り込み

    /// Cmd+V。オブジェクトなら複製を追加、画像なら確認して置き換え（SPEC 5.7）。
    /// ユーザー操作の貼り付けなので、クリップボードの確認は出ない想定。
    /// 確認ダイアログの後では「ユーザー操作の直後」でなくなるため、先に読んでから確認する。
    @objc func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if model.document != nil, let anns = AnnotationClipboard.read(from: pb) {
            model.pasteAnnotations(anns)
            return
        }
        guard let img = PasteboardIO.readImage(from: pb) else { NSSound.beep(); return }
        confirmReplaceThen { self.model.replaceImage(with: img) }
    }

    func pasteFromPasteButton(_ providers: [NSItemProvider]) {
        guard let p = providers.first else { return }
        let type = [UTType.png, .tiff, .image].first { p.hasItemConformingToTypeIdentifier($0.identifier) } ?? .image
        p.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
            DispatchQueue.main.async {
                guard let data, let img = try? ImageCodec.load(data: data) else { NSSound.beep(); return }
                self.confirmReplaceThen { self.model.replaceImage(with: img) }
            }
        }
    }

    @objc func openDocument(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.beginSheetModal(for: window) { resp in
            guard resp == .OK, let url = panel.url else { return }
            self.load(fileURL: url)
        }
    }

    func load(fileURL url: URL) {
        guard let data = try? Data(contentsOf: url), let img = try? ImageCodec.load(data: data) else {
            NSSound.beep(); return
        }
        // 開いた元ファイルは保存先にしない（初回の Cmd+S は必ずダイアログ。SPEC 5.7）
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
        model.finishPendingEdits?()
        guard let doc = model.document else { NSSound.beep(); return }
        do {
            try PasteboardIO.write(try Renderer.flatten(doc), dpi: doc.image.dpi, to: .general)
            model.markExported()
        } catch {
            presentError(error)
        }
    }

    /// Cmd+S: 初回はダイアログ、2回目以降は同じファイルに上書き（SPEC 5.7）
    @objc func saveDocument(_ sender: Any?) {
        model.finishPendingEdits?()
        if let url = model.saveURL { write(to: url) } else { saveDocumentAs(sender) }
    }

    @objc func saveDocumentAs(_ sender: Any?) {
        model.finishPendingEdits?()
        guard model.document != nil, let window else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = model.saveURL?.lastPathComponent ?? ExportName.defaultFileName()
        panel.beginSheetModal(for: window) { resp in
            guard resp == .OK, let url = panel.url else { return }
            self.write(to: url)
        }
    }

    private func write(to url: URL) {
        guard let doc = model.document else { return }
        do {
            try ImageCodec.encode(try Renderer.flatten(doc), dpi: doc.image.dpi, type: .png).write(to: url, options: .atomic)
            model.markExported(savedTo: url)
        } catch {
            presentError(error)
        }
    }

    // MARK: - オブジェクト（キャンバスが入力の受け手でない時の受け皿）

    @objc func copy(_ sender: Any?) {
        guard let a = model.selected else { return }
        try? AnnotationClipboard.write([a], to: .general)
    }

    @objc func cut(_ sender: Any?) {
        guard let a = model.selected else { return }
        try? AnnotationClipboard.write([a], to: .general)
        _ = model.deleteSelected()
    }

    @objc func delete(_ sender: Any?) { _ = model.deleteSelected() }

    // MARK: - フォント（フォーマットメニュー）

    @objc func showFontPanel(_ sender: Any?) {
        model.syncFontPanel()
        NSFontManager.shared.orderFrontFontPanel(sender)
    }

    @objc func useStandardFont(_ sender: Any?) { model.setFont(name: nil) }

    /// フォントパネルで書体を選んだ時に届く。大きさはハンドルで変えるので、書体だけを使う
    @objc func changeFont(_ sender: Any?) {
        let fm = sender as? NSFontManager ?? .shared
        let font = fm.convert(TextStyle.font(size: 22, name: model.fontName))
        // 「.」で始まる名前はシステムフォント（名前では作り直せない）なので、標準として扱う
        model.setFont(name: font.fontName.hasPrefix(".") ? nil : font.fontName)
    }

    /// フォントパネルには書体の選択だけを出す（文字の色・下線・影などは使わない）
    @objc func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask {
        [.face, .collection]
    }

    // MARK: - 表示

    @objc func zoomIn(_ sender: Any?) { stepZoom(by: 1.25) }
    @objc func zoomOut(_ sender: Any?) { stepZoom(by: 1 / 1.25) }

    /// 実際のサイズ（画像の 1pt = 画面の 1pt）
    @objc func zoomActualSize(_ sender: Any?) {
        guard let d = model.document else { return }
        model.zoom = 1 / d.image.pixelsPerPoint
    }

    @objc func zoomToFit(_ sender: Any?) { model.zoom = nil }

    private func stepZoom(by f: CGFloat) {
        guard model.document != nil else { return }
        model.zoom = min(max(model.displayScale * f, 0.05), 8)
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // paste: の判定ではクリップボードを調べない（調べると、ユーザー操作外の読み取りになり得る）
        switch item.action {
        case #selector(copyImage(_:)), #selector(saveDocument(_:)), #selector(saveDocumentAs(_:)),
             #selector(zoomIn(_:)), #selector(zoomOut(_:)), #selector(zoomActualSize(_:)), #selector(zoomToFit(_:)):
            return model.document != nil
        case #selector(copy(_:)), #selector(cut(_:)), #selector(delete(_:)):
            return model.selected != nil
        default:
            return true
        }
    }
}
