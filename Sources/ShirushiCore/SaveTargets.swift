import Foundation

/// 保存先（2回目以降の Cmd+S で上書きするファイル）を、画像ごとに覚える。
/// Undo で前の画像に戻った時に、別の画像の保存先へ上書きしないようにするため。
/// 画像そのものを弱く参照して同一性を確かめるので、解放された画像の番地が別の画像に使い回されても取り違えない
public struct SaveTargets {
    private struct Entry {
        weak var image: AnyObject?
        var url: URL
    }

    private var entries: [Entry] = []

    public init() {}

    public func url(for image: AnyObject) -> URL? {
        entries.first { $0.image === image }?.url
    }

    public mutating func set(_ url: URL, for image: AnyObject) {
        entries.removeAll { $0.image == nil || $0.image === image }
        entries.append(Entry(image: image, url: url))
    }
}
