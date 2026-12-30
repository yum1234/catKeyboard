import ImageIO
import UIKit

/// Downloads images, keeping the files on disk and small thumbnails in memory.
/// Keyboards get very little memory, so full-size images are never decoded.
final class ImageStore {
    private let dir: URL
    private let thumbs = NSCache<NSString, UIImage>()
    private let session: URLSession
    private var waiting: [String: [(URL?) -> Void]] = [:] // downloads under way; main queue only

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

    /// Lets go of the small versions in memory; the files stay.
    func forget() {
        thumbs.removeAllObjects()
    }

    /// Calls back on the main queue with the PNG file, or nil if it couldn't be downloaded.
    /// Call it on the main queue.
    func png(_ combo: Combo, completion: @escaping (URL?) -> Void) {
        let name = combo.fileName
        let file = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: file.path) {
            completion(file)
            return
        }
        if waiting[name] != nil { // typing redraws the grid: do not ask for the same image twice
            waiting[name]?.append(completion)
            return
        }
        waiting[name] = [completion]
        session.downloadTask(with: combo.url) { [weak self] temp, response, _ in
            var saved: URL?
            if let temp, (response as? HTTPURLResponse)?.statusCode == 200 {
                try? FileManager.default.removeItem(at: file)
                if (try? FileManager.default.moveItem(at: temp, to: file)) != nil { saved = file }
            }
            DispatchQueue.main.async {
                for waiter in self?.waiting.removeValue(forKey: name) ?? [] { waiter(saved) }
            }
        }.resume()
    }

    /// Calls back on the main queue with a small version for the grid, or nil.
    func thumb(_ combo: Combo, completion: @escaping (UIImage?) -> Void) {
        png(combo) { [thumbs] file in
            guard let file else {
                completion(nil)
                return
            }
            if let made = thumbs.object(forKey: combo.fileName as NSString) {
                completion(made) // another cell asked for it first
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
