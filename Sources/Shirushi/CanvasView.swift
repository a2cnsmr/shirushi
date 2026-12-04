import AppKit
import ShirushiCore

/// キャンバス。座標変換は「画像ピクセル（左上原点）⇔ ビュー座標（flipped）」の拡大率 scale だけ。
final class CanvasView: NSView, NSTextViewDelegate {
    unowned let model: EditorModel

    /// テキストの初期サイズ（表示上の pt。SPEC 5.3: 置いた時の見た目のサイズ）
    static let defaultTextPoints: CGFloat = 22

    private enum Drag {
        case newArrow(before: CanvasState, id: UUID)
        case endpoint(before: CanvasState, id: UUID, isStart: Bool)
        case move(before: CanvasState, id: UUID, last: CGPoint, moved: Bool)
        case mosaic(origin: CGPoint, current: CGPoint)
    }
    private var drag: Drag?

    // テキスト編集
    private var textView: CanvasTextView?
    private var editing: (id: UUID, isNew: Bool, before: CanvasState)?
    private let textUndo = UndoManager()

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    // MARK: - 座標

    private var doc: CanvasState? { model.document }

    /// 画面に収める。等倍（1pt = 画像の1pt）より大きくはしない（仮決め）
    var scale: CGFloat {
        guard let d = doc else { return 1 }
        let s = d.pixelSize
        let fit = min((bounds.width - 40) / s.width, (bounds.height - 40) / s.height)
        return max(0.05, min(fit, 1 / d.image.pixelsPerPoint))
    }

    var imageRect: CGRect {
        guard let d = doc else { return .zero }
        let w = d.pixelSize.width * scale, h = d.pixelSize.height * scale
        return CGRect(x: ((bounds.width - w) / 2).rounded(), y: ((bounds.height - h) / 2).rounded(), width: w, height: h)
    }

    func toImage(_ p: CGPoint) -> CGPoint {
        let r = imageRect
        return CGPoint(x: (p.x - r.minX) / scale, y: (p.y - r.minY) / scale)
    }

    func toView(_ p: CGPoint) -> CGPoint {
        let r = imageRect
        return CGPoint(x: r.minX + p.x * scale, y: r.minY + p.y * scale)
    }

    // MARK: - 描画

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()
        guard let d = doc, let base = model.base, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = imageRect

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 6, color: NSColor.black.withAlphaComponent(0.3).cgColor)
        NSColor.white.setFill(); r.fill()
        ctx.restoreGState()

        // 画像（flipped ビューなので上下を戻して描く）
        ctx.saveGState()
        ctx.interpolationQuality = .high
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(base, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()

        // 描き込み（画像ピクセル座標で描く）
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: scale, y: scale)
        let visible = d.annotations.filter { $0.id != editing?.id }
        Renderer.drawAnnotations(visible, in: ctx)
        ctx.restoreGState()

        // モザイク範囲のプレビュー
        if case .mosaic(let o, let c) = drag {
            let a = toView(o), b = toView(c)
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            let path = NSBezierPath(rect: rect)
            path.setLineDash([5, 4], count: 2, phase: 0)
            NSColor.systemBlue.setStroke(); path.lineWidth = 1.5; path.stroke()
        }

        drawSelection(d)
    }

    private func drawSelection(_ d: CanvasState) {
        guard let id = model.selectedID, id != editing?.id, let a = d.annotation(id: id) else { return }
        let accent = NSColor(srgbRed: 0x1E / 255, green: 0xA6 / 255, blue: 0xE0 / 255, alpha: 1)
        accent.set()
        switch a {
        case .arrow(let ar):
            for p in [ar.start, ar.end] { handle(at: toView(p)) }
        case .text(let t):
            let b = TextStyle.bounds(of: t)
            let r = CGRect(origin: toView(b.origin), size: CGSize(width: b.width * scale, height: b.height * scale))
            let path = NSBezierPath(rect: r); path.lineWidth = 1.5; path.stroke()
            handle(at: CGPoint(x: r.maxX, y: r.maxY))
        }
    }

    private func handle(at p: CGPoint) {
        NSBezierPath(ovalIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)).fill()
    }

    // MARK: - マウス

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        // 編集中に枠外をクリック: 確定だけして、新規描画はしない（SPEC 5.4）
        if textView != nil { endTextEditing(); return }
        guard let d = doc else { return }
        let vp = convert(event.locationInWindow, from: nil)
        let p = toImage(vp)
        let tol = 6 / scale
        let forceNew = event.modifierFlags.contains(.command)

        if model.tool == .mosaic {
            drag = .mosaic(origin: p, current: p)
            return
        }
        // 選択中の矢印の端をつかむ
        if let id = model.selectedID, case .arrow(let ar)? = d.annotation(id: id), !forceNew {
            if hypot(p.x - ar.start.x, p.y - ar.start.y) <= 8 / scale { drag = .endpoint(before: d, id: id, isStart: true); return }
            if hypot(p.x - ar.end.x, p.y - ar.end.y) <= 8 / scale { drag = .endpoint(before: d, id: id, isStart: false); return }
        }
        if !forceNew, let hit = HitTest.annotation(at: p, in: d.annotations, tolerance: tol) {
            model.selectedID = hit.id
            if event.clickCount == 2, case .text(let t) = hit { beginTextEditing(existing: t); return }
            drag = .move(before: d, id: hit.id, last: p, moved: false)
            needsDisplay = true
            return
        }
        model.selectedID = nil
        switch model.tool {
        case .arrow:
            let ar = ArrowObject(start: p, end: p, color: model.color, width: model.width.points / scale)
            var nd = d; nd.annotations.append(.arrow(ar))
            model.setLive(nd)
            drag = .newArrow(before: d, id: ar.id)
        case .text:
            let t = TextObject(origin: p, text: "", fontSize: Self.defaultTextPoints / scale, color: model.color)
            beginTextEditing(new: t)
        case .mosaic:
            break
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard var d = doc, let dr = drag else { return }
        var p = toImage(convert(event.locationInWindow, from: nil))
        switch dr {
        case .newArrow(_, let id), .endpoint(_, let id, _):
            guard case .arrow(var ar)? = d.annotation(id: id) else { return }
            var isStart = false
            if case .endpoint(_, _, let s) = dr { isStart = s }
            if event.modifierFlags.contains(.shift) { p = snap45(p, from: isStart ? ar.end : ar.start) }
            if isStart { ar.start = p } else { ar.end = p }
            d.replace(.arrow(ar)); model.setLive(d)
        case .move(let before, let id, let last, _):
            guard let a = d.annotation(id: id) else { return }
            d.replace(a.offsetBy(dx: p.x - last.x, dy: p.y - last.y)); model.setLive(d)
            drag = .move(before: before, id: id, last: p, moved: true)
        case .mosaic(let o, _):
            drag = .mosaic(origin: o, current: p)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let d = doc, let dr = drag else { return }
        drag = nil
        switch dr {
        case .newArrow(let before, let id):
            if case .arrow(let ar)? = d.annotation(id: id), hypot(ar.end.x - ar.start.x, ar.end.y - ar.start.y) * scale >= 6 {
                model.selectedID = id
                model.commit(d, from: before, actionName: "矢印")
            } else {
                model.setLive(before)
            }
        case .endpoint(let before, _, _):
            model.commit(d, from: before, actionName: "矢印の変更")
        case .move(let before, _, _, let moved):
            if moved { model.commit(d, from: before, actionName: "移動") }
        case .mosaic(let o, let c):
            let rect = CGRect(x: min(o.x, c.x), y: min(o.y, c.y), width: abs(o.x - c.x), height: abs(o.y - c.y))
                .intersection(CGRect(origin: .zero, size: d.pixelSize))
            if !rect.isNull, rect.width * scale >= 4, rect.height * scale >= 4 {
                var nd = d; nd.mosaics.append(rect)
                model.commit(nd, from: d, actionName: "モザイク")
            }
        }
        needsDisplay = true
    }

    private func snap45(_ p: CGPoint, from o: CGPoint) -> CGPoint {
        let dx = p.x - o.x, dy = p.y - o.y
        let len = hypot(dx, dy)
        let ang = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        return CGPoint(x: o.x + cos(ang) * len, y: o.y + sin(ang) * len)
    }

    // MARK: - キー

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: deleteSelection()           // Delete / 前方削除
        case 53: model.selectedID = nil; needsDisplay = true // Esc
        default: super.keyDown(with: event)
        }
    }

    @objc func delete(_ sender: Any?) { deleteSelection() }

    private func deleteSelection() {
        guard let d = doc, let id = model.selectedID else { NSSound.beep(); return }
        var nd = d; nd.remove(id: id)
        model.selectedID = nil
        model.commit(nd, from: d, actionName: "削除")
        needsDisplay = true
    }

    // MARK: - テキスト入力（SPEC 5.4）

    private func beginTextEditing(new t: TextObject) {
        guard let d = doc else { return }
        editing = (t.id, true, d)
        var nd = d; nd.annotations.append(.text(t))
        model.setLive(nd)
        showTextView(for: t)
    }

    private func beginTextEditing(existing t: TextObject) {
        guard let d = doc else { return }
        editing = (t.id, false, d)
        showTextView(for: t)
    }

    private func showTextView(for t: TextObject) {
        let tv = CanvasTextView(frame: .zero)
        tv.delegate = self
        tv.onEnd = { [weak self] in self?.endTextEditing() }
        tv.onResizeNeeded = { [weak tv] in tv?.resizeToContent() }
        tv.isRichText = false
        tv.drawsBackground = false
        tv.allowsUndo = true
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = CGSize(width: 1e6, height: 1e6)
        tv.minSize = CGSize(width: 20, height: t.fontSize * scale * 1.3)
        tv.maxSize = CGSize(width: 1e6, height: 1e6)
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainerInset = .zero
        tv.font = TextStyle.font(size: t.fontSize * scale)
        tv.textColor = NSColor(cgColor: t.color.cgColor)
        tv.insertionPointColor = NSColor(cgColor: t.color.cgColor) ?? .systemPink
        tv.string = t.text
        let pad = TextStyle.padding(for: t.fontSize) * scale
        let o = toView(t.origin)
        tv.frame = CGRect(x: o.x + pad, y: o.y + pad, width: 20, height: t.fontSize * scale * 1.3)
        addSubview(tv)
        tv.resizeToContent()
        textView = tv
        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
        needsDisplay = true
    }

    func textDidChange(_ notification: Notification) { textView?.resizeToContent() }

    /// テキスト入力中の Undo は、入力欄だけのもの（文書の Undo と混ぜない）
    func undoManager(for view: NSTextView) -> UndoManager? { textUndo }

    func endTextEditing() {
        guard let tv = textView, let e = editing, let d = doc else { return }
        let text = tv.string
        tv.removeFromSuperview()
        textView = nil
        editing = nil
        textUndo.removeAllActions()
        window?.makeFirstResponder(self)

        var nd = d
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            nd.remove(id: e.id) // 空のまま終了したら削除
            if e.isNew { model.setLive(nd) } else { model.commit(nd, from: e.before, actionName: "削除") }
            model.selectedID = nil
        } else if case .text(var t)? = d.annotation(id: e.id) {
            t.text = text
            nd.replace(.text(t))
            if nd.annotations != e.before.annotations {
                model.commit(nd, from: e.before, actionName: "テキスト")
            }
            model.selectedID = e.id
        }
        needsDisplay = true
    }

    // MARK: - コピー（選択中のオブジェクト。スパイクでは未実装）

    @objc func copy(_ sender: Any?) {
        SpikeLog.log("Cmd+C（オブジェクトのコピー）はスパイクでは未実装")
        NSSound.beep()
    }
}

/// 日本語変換中の Enter / Esc は入力メソッドが先に処理するので、ここに届くのは変換中でない時だけ。
final class CanvasTextView: NSTextView {
    var onEnd: (() -> Void)?
    var onResizeNeeded: (() -> Void)?

    /// 入力欄を文字の量に合わせる。TextKit 2 の NSTextView では sizeToFit が大きさを変えないため、
    /// レイアウト済みの範囲を測って自分で設定する（途中で改行した後の行が見えなくなっていた）
    func resizeToContent() {
        var used = CGSize.zero
        if let tlm = textLayoutManager {
            tlm.ensureLayout(for: tlm.documentRange)
            used = tlm.usageBoundsForTextContainer.size
        } else if let lm = layoutManager, let tc = textContainer {
            lm.ensureLayout(for: tc)
            used = lm.usedRect(for: tc).union(lm.extraLineFragmentRect).size
        }
        // カーソルの分だけ幅に余裕を持たせる
        setFrameSize(NSSize(width: ceil(max(used.width + 4, minSize.width)),
                            height: ceil(max(used.height, minSize.height))))
    }

    // 変換中（未確定）の文字の変化では textDidChange が呼ばれないため、ここでも幅を広げる
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onResizeNeeded?()
    }

    override func unmarkText() {
        super.unmarkText()
        onResizeNeeded?()
    }

    /// Esc（変換中でない時）で入力を終了
    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() { super.cancelOperation(sender); return }
        onEnd?()
    }

    /// Cmd+Enter で入力を終了
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), event.keyCode == 36 || event.keyCode == 76 {
            onEnd?(); return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
