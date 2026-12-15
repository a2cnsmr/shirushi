import AppKit
import ShirushiCore
import SwiftUI

enum Tool: String, CaseIterable, Identifiable {
    case arrow, text, shape, line, mosaic, crop
    var id: String { rawValue }
    var label: String {
        switch self {
        case .arrow: "矢印"
        case .text: "文字"
        case .shape: "図形"
        case .line: "ライン"
        case .mosaic: "モザイク"
        case .crop: "トリミング"
        }
    }
    func symbol(shape: ShapeKind) -> String {
        switch self {
        case .arrow: "arrow.down.left"
        case .text: "textformat"
        case .shape:
            switch shape {
            case .rectangle: "rectangle"
            case .roundedRectangle: "app"
            case .oval: "circle"
            }
        case .line: "line.diagonal"
        case .mosaic: "checkerboard.rectangle"
        case .crop: "crop"
        }
    }
}

/// 1ウィンドウ分の状態（SPEC 5.1: 画像・描き込み・Undo 履歴・保存先はウィンドウごとに独立）
@MainActor
final class EditorModel: ObservableObject {
    @Published private(set) var document: CanvasState? {
        didSet { refreshBaseIfNeeded() }
    }
    @Published var tool: Tool = .arrow {
        didSet {
            if tool != .crop { pendingCrop = nil }
            fallBackFromRainbowIfNeeded()
        }
    }
    @Published var shapeKind: ShapeKind = .rectangle
    @Published var shapeFilled = false {
        didSet { fallBackFromRainbowIfNeeded() }
    }
    @Published var color: PaletteColor = .pink {
        didSet { if color != .rainbow { lastSolidColor = color } }
    }
    /// 直前に使った単色。レインボーが使えないツールや形に切り替えた時は、この色に戻す
    private(set) var lastSolidColor: PaletteColor = .pink
    @Published var width: StrokeWidth = .default
    /// テキストのフォント（PostScript 名）。nil は標準の丸ゴシック
    @Published var fontName: String? {
        didSet { syncFontPanel() }
    }
    @Published var selectedID: UUID? {
        didSet { fallBackFromRainbowIfNeeded() }
    }
    @Published var clipboardHasImage = false
    /// 表示倍率（画像1ピクセル → 何 pt）。nil はウィンドウに合わせる
    @Published var zoom: CGFloat?
    /// トリミングツールで選んでいる途中の範囲
    @Published var pendingCrop: CGRect?

    /// 保存先（2回目以降の Cmd+S は上書き）。画像ごとに覚えるので、置き換えた直後は空（保存ダイアログ）。
    /// Undo で前の画像に戻れば、その画像の保存先になる（別の画像のファイルを上書きしない）
    var saveURL: URL? { document.flatMap { saveTargets.url(for: $0.image.cgImage) } }
    @Published private var saveTargets = SaveTargets()
    /// 今の状態の番号と、画像ごとの最後にコピー・保存した時点の番号（閉じる時の確認に使う）。
    /// 変更のたびに新しい番号を振り、Undo / Redo では戻した先の状態の番号に戻す。
    /// そのため、保存した時点まで取り消せば「未保存の変更なし」になる（画像の置き換えを挟んでも）
    @Published private(set) var stateID = 0
    @Published private var exported = ExportedPoints()
    private var lastStateID = 0

    /// モザイク適用済みの下地（描画のたびに作り直さない）
    private(set) var base: CGImage?
    private var baseKey: (CGImage, [CGRect])?

    /// 今の表示倍率（キャンバスが更新する。貼り付け位置のずらし量などに使う）
    var displayScale: CGFloat = 1

    weak var window: NSWindow?
    var undoManager: UndoManager? { window?.undoManager }

    /// 入力中の文字などを文書に確定させる（キャンバスが設定する）。
    /// 書き出し・閉じる・終了の前に呼び、画面に見えている内容と文書を一致させる
    var finishPendingEdits: (() -> Void)?

    /// 入力中のテキストのフォントを変える（キャンバスが設定する）。入力中でなければ false
    var changeFontOfEditingText: ((String?) -> Bool)?

    var hasUnexportedChanges: Bool { document.map { !exported.isExported(image: $0.image.cgImage, state: stateID) } ?? false }

    private func refreshBaseIfNeeded() {
        guard let doc = document else { base = nil; baseKey = nil; return }
        if let k = baseKey, k.0 === doc.image.cgImage, k.1 == doc.mosaics { return }
        // 失敗したら下地を出さない（モザイクのない元画像を見せない）
        base = try? Renderer.composeBase(doc)
        baseKey = (doc.image.cgImage, doc.mosaics)
    }

    /// ドラッグ中など、Undo に積まない更新
    func setLive(_ doc: CanvasState?) { document = doc }

    /// 確定した変更。before を Undo 先として積む
    func commit(_ doc: CanvasState?, from before: CanvasState?, actionName: String) {
        let beforeID = stateID
        document = doc
        lastStateID += 1
        stateID = lastStateID
        registerUndo(restoring: before, id: beforeID, actionName: actionName)
    }

    private func registerUndo(restoring old: CanvasState?, id oldID: Int, actionName: String) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { m in
            MainActor.assumeIsolated {
                let current = m.document, currentID = m.stateID
                m.document = old
                m.stateID = oldID
                if let id = m.selectedID, old?.annotation(id: id) == nil { m.selectedID = nil }
                m.pendingCrop = nil
                m.registerUndo(restoring: current, id: currentID, actionName: actionName)
            }
        }
        um.setActionName(actionName)
    }

    func replaceImage(with image: LoadedImage) {
        let before = document
        selectedID = nil
        pendingCrop = nil
        zoom = nil
        commit(CanvasState(image: image), from: before, actionName: "画像の置き換え")
        // 取り込んだだけの状態は「未保存の変更」とみなさない（前の画像を戻すには Undo）
        markExported()
    }

    func markExported(savedTo url: URL? = nil) {
        if let doc = document { exported.mark(image: doc.image.cgImage, state: stateID) }
        if let url, let doc = document { saveTargets.set(url, for: doc.image.cgImage) }
    }

    // MARK: - 選択中のオブジェクト

    var selected: Annotation? { selectedID.flatMap { document?.annotation(id: $0) } }

    /// レインボーを選べるか。選択中のオブジェクトがあればそれで、なければツールで決める（矢印と塗りつぶしの図形だけ）
    var rainbowAvailable: Bool {
        if let a = selected { return a.supportsRainbow }
        return tool == .arrow || (tool == .shape && shapeFilled)
    }

    /// 新しく置くオブジェクトの色。レインボーが使えないものには直前の単色を使う
    func color(supportingRainbow: Bool) -> PaletteColor {
        color == .rainbow && !supportingRainbow ? lastSolidColor : color
    }

    private func fallBackFromRainbowIfNeeded() {
        if color == .rainbow && !rainbowAvailable { color = lastSolidColor }
    }

    /// 色・太さの変更は、選択中のオブジェクトにも反映する（Skitch と同じ）
    func setColor(_ c: PaletteColor) {
        if c == .rainbow && !rainbowAvailable { return }
        color = c
        updateSelected(actionName: "色の変更") { $0.withColor(c) }
    }

    func setWidth(_ w: StrokeWidth) {
        width = w
        updateSelected(actionName: "太さの変更") { $0.withWidth(w) }
    }

    /// フォントを選ぶ。入力中のテキストか選択中のテキストにも反映する（色と同じ）。
    /// 何も選んでいなければ、次に置くテキストのフォントになる
    func setFont(name: String?) {
        fontName = name
        if changeFontOfEditingText?(name) == true { return }
        updateSelected(actionName: "フォントの変更") {
            guard case .text(var t) = $0 else { return $0 }
            t.fontName = name
            return .text(t)
        }
    }

    /// フォントパネルの表示を今のフォントに合わせる
    func syncFontPanel() {
        NSFontManager.shared.setSelectedFont(TextStyle.font(size: 22, name: fontName), isMultiple: false)
    }

    /// 図形の形と塗りつぶしを選ぶ。選択中の図形にも反映する
    func setShapeStyle(kind: ShapeKind, filled: Bool) {
        shapeKind = kind
        shapeFilled = filled
        tool = .shape
        // 枠のみにしたらレインボーは単色に戻す（形と色の変更は1回の Undo で戻る）
        let fallback = lastSolidColor
        updateSelected(actionName: "図形の変更") {
            $0.withShapeStyle(kind: kind, filled: filled, solidFallback: fallback)
        }
        fallBackFromRainbowIfNeeded()
    }

    private func updateSelected(actionName: String, _ change: (Annotation) -> Annotation) {
        guard let doc = document, let a = selected else { return }
        let b = change(a)
        guard b != a else { return }
        var nd = doc
        nd.replace(b)
        commit(nd, from: doc, actionName: actionName)
    }

    /// 選択したオブジェクトの色・太さをツールの表示に合わせる
    func syncToolSettings(with a: Annotation) {
        color = a.color
        switch a {
        case .arrow(let ar): width = ar.stroke.width
        case .line(let l): width = l.stroke.width
        case .shape(let s): width = s.stroke.width; shapeKind = s.kind; shapeFilled = s.filled
        case .text(let t): fontName = t.fontName
        }
    }

    /// Cmd+V でオブジェクトを貼る。少しずらした複製を追加して選択する（SPEC 5.7）
    func pasteAnnotations(_ anns: [Annotation]) {
        guard let doc = document, !anns.isEmpty else { return }
        let d = 12 / displayScale
        let added = anns.map { $0.withNewID().offsetBy(dx: d, dy: d) }
        var nd = doc
        nd.annotations.append(contentsOf: added)
        selectedID = added.last?.id
        commit(nd, from: doc, actionName: "ペースト")
    }

    func deleteSelected() -> Bool {
        guard let doc = document, let id = selectedID, doc.annotation(id: id) != nil else { return false }
        var nd = doc
        nd.remove(id: id)
        selectedID = nil
        commit(nd, from: doc, actionName: "削除")
        return true
    }

    // MARK: - トリミング（SPEC 5.6）

    func applyPendingCrop() {
        guard let doc = document, let rect = pendingCrop else { tool = .arrow; return }
        var nd = doc
        let r = rect.integral.intersection(doc.fullRect)
        nd.crop = (r.isNull || r == doc.fullRect) ? nil : r
        pendingCrop = nil
        tool = .arrow
        if nd.crop != doc.crop { commit(nd, from: doc, actionName: "トリミング") }
    }

    func cancelPendingCrop() {
        pendingCrop = nil
        tool = .arrow
    }

    // MARK: - クリップボードの確認（中身を読まない。SPEC 5.8）

    /// 型名の一覧だけで画像の有無を判定する。
    /// detectedMetadata(for: [\.contentType]) はファイル参照以外では Cocoa エラー 67587 になったため使わない（2026-12-04 確認）。
    func checkClipboardWithoutReading() {
        clipboardHasImage = NSPasteboard.general.availableType(from: PasteboardIO.readableTypes) != nil
    }
}
