import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// 取り込んだ画像。DPI とカラープロファイル（cgImage.colorSpace）を書き出しまで保持する。
public struct LoadedImage {
    public var cgImage: CGImage
    public var dpi: CGSize

    public init(cgImage: CGImage, dpi: CGSize = CGSize(width: 72, height: 72)) {
        self.cgImage = cgImage; self.dpi = dpi
    }

    /// 1pt あたりのピクセル数（Retina のスクリーンショットなら 2）
    public var pixelsPerPoint: CGFloat { max(dpi.width, 1) / 72 }
}

public enum ImageIOError: Error { case unreadable, encodeFailed }

public enum ImageCodec {
    public static func load(data: Data) throws -> LoadedImage {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { throw ImageIOError.unreadable }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let dx = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        let dy = (props[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue ?? dx
        return LoadedImage(cgImage: img, dpi: CGSize(width: dx, height: dy))
    }

    public static func encode(_ image: CGImage, dpi: CGSize, type: UTType = .png) throws -> Data {
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)
        else { throw ImageIOError.encodeFailed }
        let props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi.width,
            kCGImagePropertyDPIHeight: dpi.height,
        ]
        CGImageDestinationAddImage(dst, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { throw ImageIOError.encodeFailed }
        return out as Data
    }
}

/// クリップボードとの受け渡し。読み取りは必ずユーザー操作（貼り付け）から呼ぶこと。
public enum PasteboardIO {
    /// 画像として受け付ける型。DPI を保つため、まず生データ（PNG / TIFF）を読む。
    public static let readableTypes: [NSPasteboard.PasteboardType] = [.png, .tiff]

    public static func readImage(from pb: NSPasteboard) -> LoadedImage? {
        for t in readableTypes {
            if let d = pb.data(forType: t), let img = try? ImageCodec.load(data: d) { return img }
        }
        // ブラウザ等が別の表現で置いた画像
        if let ns = NSImage(pasteboard: pb), let tiff = ns.tiffRepresentation {
            return try? ImageCodec.load(data: tiff)
        }
        return nil
    }

    public static func write(_ image: CGImage, dpi: CGSize, to pb: NSPasteboard) throws {
        let png = try ImageCodec.encode(image, dpi: dpi, type: .png)
        let tiff = try ImageCodec.encode(image, dpi: dpi, type: .tiff)
        pb.clearContents()
        pb.setData(png, forType: .png)
        pb.setData(tiff, forType: .tiff)
    }
}

/// 選択中のオブジェクトのコピー（Cmd+C）。アプリ内用の独自の型で、別ウィンドウにも貼れる（SPEC 5.7）。
public enum AnnotationClipboard {
    public static let type = NSPasteboard.PasteboardType("local.shirushi.annotations")

    public static func write(_ anns: [Annotation], to pb: NSPasteboard) throws {
        let data = try JSONEncoder().encode(anns)
        pb.clearContents()
        pb.setData(data, forType: type)
    }

    public static func read(from pb: NSPasteboard) -> [Annotation]? {
        guard let data = pb.data(forType: type) else { return nil }
        return try? JSONDecoder().decode([Annotation].self, from: data)
    }
}

public enum ExportName {
    /// 保存時のファイル名案 `Annotated_YYYYMMDD-HHmmss.png`（SPEC 5.7）
    public static func defaultFileName(for date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return "Annotated_\(f.string(from: date)).png"
    }
}
