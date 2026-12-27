import ImageIO
import UIKit

/// Downloads images, keeping the files on disk and small thumbnails in memory.
/// Keyboards get very little memory, so full-size images are never decoded.
final class ImageStore {
    private let dir: URL
    private let thumbs = NSCache<NSString, UIImage>()
    private let session: URLSession

    init() {
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("images")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        thumbs.totalCostLimit = 12 * 1024 * 1024
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.urlCache = nil // the files in `dir` are the cache
        session = URLSession(configuration: config)
    }

    func cachedThumb(_ combo: Combo) -> UIImage? {
        thumbs.object(forKey: combo.fileName as NSString)
    }

    /// Calls back on the main queue with the PNG file, or nil if it couldn't be downloaded.
    func png(_ combo: Combo, completion: @escaping (URL?) -> Void) {
        let file = dir.appendingPathComponent(combo.fileName)
        if FileManager.default.fileExists(atPath: file.path) {
            completion(file)
            return
        }
        session.downloadTask(with: combo.url) { temp, response, _ in
            var saved: URL?
            if let temp, (response as? HTTPURLResponse)?.statusCode == 200 {
                try? FileManager.default.removeItem(at: file)
                if (try? FileManager.default.moveItem(at: temp, to: file)) != nil { saved = file }
            }
            DispatchQueue.main.async { completion(saved) }
        }.resume()
    }

    /// Calls back on the main queue with a small version for the grid, or nil.
    func thumb(_ combo: Combo, completion: @escaping (UIImage?) -> Void) {
        png(combo) { [thumbs] file in
            guard let file else {
                completion(nil)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let image = Self.downsample(file)
                DispatchQueue.main.async {
                    if let image {
                        thumbs.setObject(image, forKey: combo.fileName as NSString, cost: 192 * 192 * 4)
                    }
                    completion(image)
                }
            }
        }
    }

    private static func downsample(_ file: URL) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 192,
        ]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }

    /// Deletes the oldest downloads once the cache passes 100 MB.
    func trim() {
        let keys: Set<URLResourceKey> = [.creationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: Array(keys))) ?? []
        let newestFirst = files
            .compactMap { file in (try? file.resourceValues(forKeys: keys)).map { (file, $0) } }
            .sorted { ($0.1.creationDate ?? .distantPast) > ($1.1.creationDate ?? .distantPast) }
        var total = 0
        for (file, values) in newestFirst {
            total += values.fileSize ?? 0
            if total > 100 * 1024 * 1024 { try? FileManager.default.removeItem(at: file) }
        }
    }
}
