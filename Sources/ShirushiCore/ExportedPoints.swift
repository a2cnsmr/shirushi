import Foundation

/// 「最後にコピー・保存した時点」を、画像ごとに覚える（閉じる時の確認に使う）。
/// 状態には変更のたびに新しい番号を振り、Undo / Redo では戻した先の状態の番号に戻す前提。
/// 画像を置き換えても前の画像の記録は残るので、Undo で前の画像の保存した時点に戻れば未保存とみなさない。
/// 同じ画像では最後の1点だけを覚える（上書き保存した後に、前に保存した状態へ戻すのは未保存）
public struct ExportedPoints {
    private var points: [ObjectIdentifier: Int] = [:]

    public init() {}

    public mutating func mark(image: AnyObject, state: Int) {
        points[ObjectIdentifier(image)] = state
    }

    /// 状態の番号は使い回さないので、解放された画像と同じ ObjectIdentifier が後で現れても誤って一致しない
    public func isExported(image: AnyObject, state: Int) -> Bool {
        points[ObjectIdentifier(image)] == state
    }
}
