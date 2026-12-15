import AppKit
import ShirushiCore

/// キャンバスを包むスクロールビュー。大きさが変わるたびにキャンバスの大きさを合わせる。
final class CanvasScrollView: NSScrollView {
    let canvas: CanvasView

    init(model: EditorModel) {
        canvas = CanvasView(model: model)
        super.init(frame: .zero)
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        drawsBackground = true
        backgroundColor = .underPageBackgroundColor
        documentView = canvas
    }

    required init?(coder: NSCoder) { fatalError() }

    override func tile() {
        super.tile()
        canvas.updateFrameSize()
    }
}

/// キャンバス。表示は「画像ピクセル（左上原点）⇔ ビュー座標（flipped）」の拡大率 scale だけで変換する。
final class CanvasView: NSView, NSTextViewDelegate {
    unowned let model: EditorModel

    /// テキストの初期サイズ（表示上の pt。SPEC 5.3: 置いた時の見た目のサイズ）
    static let defaultTextPoints: CGFloat = 22
    static let margin: CGFloat = 24
    /// ハンドルをつかめる距離（pt）
    static let handleReach: CGFloat = 7

    private enum Drag {
        case create(before: CanvasState, id: UUID, anchor: CGPoint)
        case handle(before: CanvasState, id: UUID, handle: Handle)
        case move(before: CanvasState, id: UUID, last: CGPoint, moved: Bool)
        case mosaic(origin: CGPoint, current: CGPoint)
        case crop(origin: CGPoint, current: CGPoint)
    }
    private var drag: Drag?

    // テキスト編集
    private var textView: CanvasTextView?
    private var editing: (id: UUID, isNew: Bool, before: CanvasState)?
    private let textUndo = UndoManager()

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        model.finishPendingEdits = { [weak self] in self?.endTextEditing() }
        model.changeFontOfEditingText = { [weak self] name in self?.setEditingFont(name) ?? false }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - 座標と大きさ

    private var doc: CanvasState? { model.document }

    /// 表示する範囲（画像ピクセル）。トリミング中は元画像の全体を見せる。
    /// それ以外は書き出す範囲（はみ出したオブジェクトの分だけ広がる。SPEC 5.10）
    private func paper(of d: CanvasState) -> CGRect {
        model.tool == .crop ? d.fullRect : d.outputRect
    }

    var region: CGRect {
        if let f = frozen { return f.region }
        guard let d = doc else { return .zero }
        return paper(of: d)
    }

    /// 描いている間（ドラッグ中・文字の入力中）は倍率と位置を止める。
    /// はみ出して範囲が広がっても、描いている絵が動かないようにするため。終わったら合わせ直す
    private var frozen: (region: CGRect, scale: CGFloat, imageRect: CGRect)?

    private func freezeLayout() {
        if frozen == nil { frozen = (region, scale, imageRect) }
    }

    private func unfreezeLayout() {
        guard let f = frozen else { return }
        let anchor = toView(CGPoint.zero)
        frozen = nil
        updateFrameSize()
        // 倍率が同じなら、元画像が画面上で動かないようにスクロールをずらす（左や上に広がった時）
        guard scale == f.scale, let clip = enclosingScrollView?.contentView else { return }
        let a = toView(CGPoint.zero)
        let dx = a.x - anchor.x, dy = a.y - anchor.y
        if dx != 0 || dy != 0 {
            clip.scroll(to: CGPoint(x: clip.bounds.minX + dx, y: clip.bounds.minY + dy))
            enclosingScrollView?.reflectScrolledClipView(clip)
        }
    }

    private var viewportSize: CGSize { enclosingScrollView?.contentSize ?? bounds.size }

    /// ウィンドウに合わせた倍率。等倍（画像の1pt = 画面の1pt）より大きくはしない
    var fitScale: CGFloat {
        guard let d = doc else { return 1 }
        let r = region, v = viewportSize
        let fit = min((v.width - Self.margin * 2) / r.width, (v.height - Self.margin * 2) / r.height)
        return max(0.02, min(fit, 1 / d.image.pixelsPerPoint))
    }

    var scale: CGFloat { frozen?.scale ?? model.zoom ?? fitScale }

    var imageRect: CGRect {
        if let f = frozen { return f.imageRect }
        let r = region, s = scale
        let w = r.width * s, h = r.height * s
        return CGRect(x: max(Self.margin, ((bounds.width - w) / 2).rounded()),
                      y: max(Self.margin, ((bounds.height - h) / 2).rounded()), width: w, height: h)
    }

    private var lastScale: CGFloat?

    func updateFrameSize() {
        let v = viewportSize
        let r = region, s = scale
        // 倍率が変わったら、入力欄の位置と文字の大きさが合わなくなるので入力を確定する
        if textView != nil, let last = lastScale, last != s { endTextEditing() }
        lastScale = s
        let size = CGSize(width: max(v.width, r.width * s + Self.margin * 2),
                          height: max(v.height, r.height * s + Self.margin * 2))
        if frame.size != size { setFrameSize(size) }
        model.displayScale = s
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    func toImage(_ p: CGPoint) -> CGPoint {
        let ir = imageRect, r = region
        return CGPoint(x: r.minX + (p.x - ir.minX) / scale, y: r.minY + (p.y - ir.minY) / scale)
    }

    func toView(_ p: CGPoint) -> CGPoint {
        let ir = imageRect, r = region
        return CGPoint(x: ir.minX + (p.x - r.minX) * scale, y: ir.minY + (p.y - r.minY) * scale)
    }

    func toView(_ rect: CGRect) -> CGRect {
        let o = toView(rect.origin)
        return CGRect(x: o.x, y: o.y, width: rect.width * scale, height: rect.height * scale)
    }

    override func resetCursorRects() {
        // 画像の外でも描き始められる（はみ出した分は広がる）
        if doc != nil { addCursorRect(visibleRect, cursor: .crosshair) }
    }

    // MARK: - 描画

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()
        guard let d = doc, let base = model.base, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let ir = imageRect, r = region, s = scale
        // 描いている間は region が止まっているので、今の書き出し範囲を別に求める
        let pr = frozen == nil ? ir : toView(paper(of: d))

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 6, color: NSColor.black.withAlphaComponent(0.3).cgColor)
        NSColor.white.setFill(); pr.fill()
        ctx.restoreGState()

        // 以降は画像ピクセル座標（左上原点・下向き y）
        ctx.saveGState()
        ctx.clip(to: pr)
        ctx.translateBy(x: ir.minX - r.minX * s, y: ir.minY - r.minY * s)
        ctx.scaleBy(x: s, y: s)
        ctx.saveGState()
        ctx.interpolationQuality = s < 1 ? .high : .none
        ctx.translateBy(x: 0, y: d.pixelSize.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(base, in: d.fullRect)
        ctx.restoreGState()
        // 入力中のテキストは入力欄だけが描く。縁取りは入力の終了後に付く。
        // 入力欄と縁取りは別の仕組みで行を並べるため、書体や変換中の文字によっては位置が揃わない
        Renderer.drawAnnotations(d.annotations.filter { $0.id != editing?.id }, in: ctx)
        ctx.restoreGState()

        if case .mosaic(let o, let c) = drag { dashed(toView(rectBetween(o, c))) }
        if model.tool == .crop { drawCropOverlay(d) }
        drawSelection(d)
    }

    private func rectBetween(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    private func dashed(_ rect: CGRect) {
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 1.5
        NSColor.white.setStroke(); path.stroke()
        path.setLineDash([5, 4], count: 2, phase: 0)
        NSColor.systemBlue.setStroke(); path.stroke()
    }

    /// トリミング: 残す範囲の外側を暗くする
    private func drawCropOverlay(_ d: CanvasState) {
        var keep = d.crop ?? d.fullRect
        if let p = model.pendingCrop { keep = p }
        if case .crop(let o, let c) = drag { keep = rectBetween(o, c) }
        let k = toView(keep)
        let outside = NSBezierPath(rect: imageRect)
        outside.append(NSBezierPath(rect: k))
        outside.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.45).setFill()
        outside.fill()
        dashed(k)
    }

    private var accent: NSColor { NSColor(srgbRed: 0x1E / 255, green: 0xA6 / 255, blue: 0xE0 / 255, alpha: 1) }

    private func drawSelection(_ d: CanvasState) {
        guard model.tool != .crop, let a = model.selected, a.id != editing?.id else { return }
        accent.set()
        if case .text(let t) = a {
            let path = NSBezierPath(rect: toView(TextStyle.bounds(of: t)))
            path.lineWidth = 1.5
            path.stroke()
        }
        for (_, p) in Handle.handles(for: a) {
            let v = toView(p)
            let dot = NSBezierPath(ovalIn: CGRect(x: v.x - 5, y: v.y - 5, width: 10, height: 10))
            accent.setFill(); dot.fill()
            NSColor.white.setStroke(); dot.lineWidth = 1.5; dot.stroke()
        }
    }

    // MARK: - マウス

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        // 編集中に枠外をクリック: 確定だけして、新規描画はしない（SPEC 5.4）
        if textView != nil { endTextEditing(); return }
        guard let d = doc else { return }
        let vp = convert(event.locationInWindow, from: nil)
        let p = toImage(vp)
        let forceNew = event.modifierFlags.contains(.command)

        switch model.tool {
        case .crop:
            let c = clamp(p, to: d.fullRect)
            drag = .crop(origin: c, current: c)
            return
        case .mosaic:
            let c = clamp(p, to: d.visibleRect)
            drag = .mosaic(origin: c, current: c)
            return
        default:
            break
        }

        if !forceNew {
            // 選択中のオブジェクトのハンドル
            if let a = model.selected {
                for (h, hp) in Handle.handles(for: a) where hypot(toView(hp).x - vp.x, toView(hp).y - vp.y) <= Self.handleReach {
                    drag = .handle(before: d, id: a.id, handle: h)
                    freezeLayout()
                    return
                }
            }
            // オブジェクトの上でドラッグすると移動（SPEC 5.3）
            if let hit = HitTest.annotation(at: p, in: d.annotations, tolerance: 5 / scale) {
                model.selectedID = hit.id
                model.syncToolSettings(with: hit)
                if event.clickCount == 2, case .text(let t) = hit { beginTextEditing(existing: t); return }
                drag = .move(before: d, id: hit.id, last: p, moved: false)
                freezeLayout()
                needsDisplay = true
                return
            }
        }

        model.selectedID = nil
        let stroke = Stroke(width: model.width, unit: 1 / scale)
        let new: Annotation
        switch model.tool {
        case .arrow: new = .arrow(ArrowObject(start: p, end: p, color: model.color(supportingRainbow: true), stroke: stroke))
        case .line: new = .line(LineObject(start: p, end: p, color: model.color(supportingRainbow: false), stroke: stroke))
        case .shape: new = .shape(ShapeObject(kind: model.shapeKind, start: p, end: p, filled: model.shapeFilled,
                                              color: model.color(supportingRainbow: model.shapeFilled), stroke: stroke))
        case .text:
            beginTextEditing(new: TextObject(origin: p, text: "", fontSize: Self.defaultTextPoints / scale,
                                             color: model.color(supportingRainbow: false), fontName: model.fontName))
            return
        case .mosaic, .crop: return
        }
        freezeLayout()
        var nd = d
        nd.annotations.append(new)
        model.setLive(nd)
        drag = .create(before: d, id: new.id, anchor: p)
        needsDisplay = true
    }

    private func clamp(_ p: CGPoint, to r: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
    }

    override func mouseDragged(with event: NSEvent) {
        guard var d = doc, let dr = drag else { return }
        autoscroll(with: event)
        let p = toImage(convert(event.locationInWindow, from: nil))
        let shift = event.modifierFlags.contains(.shift)
        switch dr {
        case .create(_, let id, let anchor):
            guard let a = d.annotation(id: id) else { return }
            switch a {
            case .arrow(var ar): ar.end = shift ? Geometry.snap45(p, from: anchor) : p; d.replace(.arrow(ar))
            case .line(var l): l.end = shift ? Geometry.snap45(p, from: anchor) : p; d.replace(.line(l))
            case .shape(var s): s.end = shift ? Geometry.snapSquare(p, from: anchor) : p; d.replace(.shape(s))
            case .text: return
            }
            model.setLive(d)
        case .handle(_, let id, let h):
            guard let a = d.annotation(id: id) else { return }
            d.replace(h.apply(to: a, at: p, shift: shift, minFont: 8 / scale))
            model.setLive(d)
        case .move(let before, let id, let last, _):
            guard let a = d.annotation(id: id) else { return }
            d.replace(a.offsetBy(dx: p.x - last.x, dy: p.y - last.y))
            model.setLive(d)
            drag = .move(before: before, id: id, last: p, moved: true)
        case .mosaic(let o, _):
            drag = .mosaic(origin: o, current: clamp(p, to: d.visibleRect))
        case .crop(let o, _):
            drag = .crop(origin: o, current: clamp(p, to: d.fullRect))
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let d = doc, let dr = drag else { return }
        drag = nil
        switch dr {
        case .create(let before, let id, _):
            if let a = d.annotation(id: id), isBigEnough(a) {
                model.selectedID = id
                model.commit(d, from: before, actionName: actionName(for: a))
            } else {
                model.setLive(before) // クリックだけ・小さすぎるものは置かない
            }
        case .handle(let before, _, _):
            if d.annotations != before.annotations { model.commit(d, from: before, actionName: "変更") }
        case .move(let before, _, _, let moved):
            if moved { model.commit(d, from: before, actionName: "移動") }
        case .mosaic(let o, let c):
            let rect = rectBetween(o, c)
            if rect.width * scale >= 4, rect.height * scale >= 4 {
                var nd = d
                nd.mosaics.append(rect)
                model.commit(nd, from: d, actionName: "モザイク")
            }
        case .crop(let o, let c):
            let rect = rectBetween(o, c)
            if rect.width * scale >= 8, rect.height * scale >= 8 { model.pendingCrop = rect }
        }
        if textView == nil { unfreezeLayout() }
        needsDisplay = true
    }

    private func isBigEnough(_ a: Annotation) -> Bool {
        let minLen = 6 / scale
        switch a {
        case .arrow(let ar): return hypot(ar.end.x - ar.start.x, ar.end.y - ar.start.y) >= minLen
        case .line(let l): return hypot(l.end.x - l.start.x, l.end.y - l.start.y) >= minLen
        case .shape(let s): return max(s.rect.width, s.rect.height) >= minLen
        case .text: return true
        }
    }

    private func actionName(for a: Annotation) -> String {
        switch a {
        case .arrow: "矢印"
        case .line: "ライン"
        case .shape(let s): s.kind.displayName
        case .text: "テキスト"
        }
    }

    override func magnify(with event: NSEvent) {
        guard doc != nil else { return }
        model.zoom = min(max(scale * (1 + event.magnification), 0.05), 8)
    }

    // MARK: - キー

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: // Delete / 前方削除
            if !model.deleteSelected() { NSSound.beep() }
        case 53: // Esc
            if model.tool == .crop { model.cancelPendingCrop() } else { model.selectedID = nil }
        case 36, 76: // Enter
            if model.tool == .crop { model.applyPendingCrop() } else { super.keyDown(with: event) }
        default:
            super.keyDown(with: event)
        }
        needsDisplay = true
    }

    @objc func delete(_ sender: Any?) { _ = model.deleteSelected() }

    /// Cmd+C: 選択中のオブジェクトをコピー。未選択なら何もしない（SPEC 5.7）
    @objc func copy(_ sender: Any?) {
        guard let a = model.selected else { return }
        try? AnnotationClipboard.write([a], to: .general)
    }

    @objc func cut(_ sender: Any?) {
        guard let a = model.selected else { return }
        try? AnnotationClipboard.write([a], to: .general)
        _ = model.deleteSelected()
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)), #selector(cut(_:)), #selector(delete(_:)): model.selected != nil
        default: true
        }
    }

    // MARK: - テキスト入力（SPEC 5.4）

    private func beginTextEditing(new t: TextObject) {
        guard let d = doc else { return }
        freezeLayout()
        editing = (t.id, true, d)
        var nd = d
        nd.annotations.append(.text(t))
        model.setLive(nd)
        showTextView(for: t)
    }

    private func beginTextEditing(existing t: TextObject) {
        guard let d = doc else { return }
        editing = (t.id, false, d)
        showTextView(for: t)
    }

    private func showTextView(for t: TextObject) {
        freezeLayout()
        let tv = CanvasTextView(frame: .zero)
        tv.delegate = self
        tv.onEnd = { [weak self] in self?.endTextEditing() }
        tv.onResizeNeeded = { [weak self, weak tv] in
            tv?.resizeToContent()
            self?.needsDisplay = true
        }
        tv.isRichText = false
        tv.drawsBackground = false
        tv.allowsUndo = true
        tv.isVerticallyResizable = true
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainerInset = .zero
        // フォント自身の行間（ヒラギノなど）を足さない。行の高さは段落スタイルで固定する
        tv.textLayoutManager?.usesFontLeading = false
        let fontPt = t.fontSize * scale
        if let w = t.wrapWidth {
            tv.isHorizontallyResizable = false
            tv.textContainer?.widthTracksTextView = true
            tv.fixedWidth = max(w, t.fontSize) * scale
        } else {
            tv.isHorizontallyResizable = true
            tv.textContainer?.widthTracksTextView = false
            tv.textContainer?.containerSize = CGSize(width: 1e6, height: 1e6)
        }
        tv.minSize = CGSize(width: max(20, fontPt), height: TextStyle.lineHeight(for: fontPt))
        tv.maxSize = CGSize(width: 1e6, height: 1e6)
        tv.font = TextStyle.font(size: fontPt, name: t.fontName)
        tv.textColor = NSColor(cgColor: t.color.cgColor)
        // 行の高さを縁取り（TextStyle.glyphPath）と揃える。揃えないと日本語の行で縁取りがずれる
        let ps = TextStyle.paragraphStyle(fontSize: fontPt)
        tv.defaultParagraphStyle = ps
        tv.typingAttributes[.paragraphStyle] = ps
        tv.insertionPointColor = NSColor(cgColor: t.color.cgColor) ?? .systemPink
        tv.string = t.text
        let pad = TextStyle.padding(for: t.fontSize) * scale
        let o = toView(t.origin)
        tv.frame = CGRect(x: o.x + pad, y: o.y + pad, width: tv.minSize.width, height: tv.minSize.height)
        addSubview(tv)
        tv.resizeToContent()
        textView = tv
        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
        needsDisplay = true
    }

    /// 入力中のテキストのフォントを変える。文書には入力の終了時に、文字と一緒に確定する
    private func setEditingFont(_ name: String?) -> Bool {
        guard let tv = textView, let e = editing, let d = doc, case .text(var t)? = d.annotation(id: e.id) else { return false }
        t.fontName = name
        var nd = d
        nd.replace(.text(t))
        model.setLive(nd)
        let fontPt = t.fontSize * scale
        tv.font = TextStyle.font(size: fontPt, name: name)
        let ps = TextStyle.paragraphStyle(fontSize: fontPt)
        tv.textStorage?.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: tv.textStorage?.length ?? 0))
        tv.typingAttributes[.paragraphStyle] = ps
        tv.resizeToContent()
        needsDisplay = true
        return true
    }

    func textDidChange(_ notification: Notification) {
        textView?.resizeToContent()
        needsDisplay = true
    }

    /// テキスト入力中の Undo は、入力欄だけのもの（文書の Undo と混ぜない）
    func undoManager(for view: NSTextView) -> UndoManager? { textUndo }

    func endTextEditing() {
        guard let tv = textView, let e = editing, let d = doc else { return }
        // 変換中（未確定）の文字があれば、そのまま確定させてから読む
        if tv.hasMarkedText() {
            tv.unmarkText()
            tv.inputContext?.discardMarkedText()
        }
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
            if nd.annotations != e.before.annotations { model.commit(nd, from: e.before, actionName: "テキスト") }
            model.selectedID = e.id
        }
        unfreezeLayout()
        needsDisplay = true
    }
}

/// 日本語変換中の Enter / Esc は入力メソッドが先に処理するので、ここに届くのは変換中でない時だけ。
final class CanvasTextView: NSTextView {
    var onEnd: (() -> Void)?
    var onResizeNeeded: (() -> Void)?
    /// 折り返し幅（pt）。nil なら文字に合わせて横に伸びる
    var fixedWidth: CGFloat?

    /// 入力欄を文字の量に合わせる。TextKit 2 の NSTextView では sizeToFit が大きさを変えないため、
    /// レイアウト済みの範囲を測って自分で設定する（途中で改行した後の行が見えなくなっていた）
    func resizeToContent() {
        if let w = fixedWidth, frame.width != w { setFrameSize(NSSize(width: w, height: frame.height)) }
        var used = CGSize.zero
        if let tlm = textLayoutManager {
            tlm.ensureLayout(for: tlm.documentRange)
            used = tlm.usageBoundsForTextContainer.size
        } else if let lm = layoutManager, let tc = textContainer {
            lm.ensureLayout(for: tc)
            used = lm.usedRect(for: tc).union(lm.extraLineFragmentRect).size
        }
        // カーソルの分だけ幅に余裕を持たせる
        let width = fixedWidth ?? ceil(max(used.width + 4, minSize.width))
        setFrameSize(NSSize(width: width, height: ceil(max(used.height, minSize.height))))
    }

    // 変換中（未確定）の文字の変化では textDidChange が呼ばれないため、ここでも大きさを合わせる
    // 入力メソッドが渡す変換中の文字（NSAttributedString）には段落スタイルが付いていない。
    // そのままだと行の高さがフォント本来の値（行間込み）に戻り、縁取りとずれるので、固定の段落スタイルを付ける
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        var marked = string
        if let a = string as? NSAttributedString, let ps = defaultParagraphStyle {
            let m = NSMutableAttributedString(attributedString: a)
            m.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: m.length))
            marked = m
        }
        super.setMarkedText(marked, selectedRange: selectedRange, replacementRange: replacementRange)
        onResizeNeeded?()
    }

    override func unmarkText() {
        super.unmarkText()
        onResizeNeeded?()
    }

    /// フォントパネルの書体の変更は、入力欄で処理せずウィンドウに任せる（テキスト全体のフォントとして扱う）
    override func changeFont(_ sender: Any?) {
        nextResponder?.tryToPerform(#selector(EditorWindowController.changeFont(_:)), with: sender)
    }

    @objc func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask {
        [.face, .collection]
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
