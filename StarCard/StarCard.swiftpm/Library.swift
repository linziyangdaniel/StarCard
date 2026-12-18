import Foundation
import Photos
import ImageIO
import UIKit

final class FolderAccess {
    let url: URL
    private let scoped: Bool
    init(_ url: URL) {
        self.url = url
        scoped = url.startAccessingSecurityScopedResource()
    }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

struct ScanResult: Sendable {
    var rows: [Frame] = []
    var errors: [String] = []
    var warnings = 0
}

// The scanner only reads. All changes to card files are isolated in CardWriter.
enum CardScanner {
    static func key(_ url: URL) -> String {
        url.deletingLastPathComponent().path + "/" + url.deletingPathExtension().lastPathComponent.lowercased()
    }

    static func run(_ root: URL, recursive: Bool, update: (Int,Int) -> Void) throws -> ScanResult {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        var skipped = [String]()
        guard let walk = fm.enumerator(at: root, includingPropertiesForKeys: keys,
            options: recursive ? [.skipsHiddenFiles, .skipsPackageDescendants] : [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants], errorHandler: { url, error in
                skipped.append(url.lastPathComponent + "  " + error.localizedDescription)
                return true
            }) else { throw CardError.folder }
        var images = [Frame](), sidecars = [String:URL]()
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        for case let url as URL in walk {
            try Task.checkCancellation()
            let ext = url.pathExtension.lowercased()
            guard PhotoFormats.scanned.contains(ext) else { continue }
            do {
                let props = try url.resourceValues(forKeys: Set(keys))
                guard props.isRegularFile == true, props.isSymbolicLink != true else { continue }
                if ext == "xmp" { sidecars[key(url)] = url; continue }
                let relative = url.path.hasPrefix(prefix) ? String(url.path.dropFirst(prefix.count)) : url.lastPathComponent
                images.append(Frame(url: url, relative: relative, bytes: Int64(props.fileSize ?? 0),
                                    modified: props.contentModificationDate, stars: -2, source: "内嵌"))
                if images.count % 100 == 0 { update(images.count, 0) }
            } catch { skipped.append(url.lastPathComponent + "  " + error.localizedDescription) }
        }
        var result = ScanResult()
        let reader = MetadataReader()
        for (i, original) in images.enumerated() {
            try Task.checkCancellation()
            var frame = original
            let group = key(frame.url)
            do {
                frame.stars = try autoreleasepool { try reader.rating(frame.url) }
                frame.embedded = frame.stars
                if frame.raw { frame.hasRatingSlot = reader.canEdit(frame.url, current: frame.stars) }
                if frame.stars == -2 {
                    let specific = group + "." + frame.url.pathExtension.lowercased()
                    if let side = sidecars[specific] ?? sidecars[group] {
                        let v = try reader.rating(side)
                        if v >= -1 { frame.stars = v; frame.source = "XMP 旁车" }
                        if v == -3 { skipped.append(side.lastPathComponent + "  无法解析旁车") }
                    }
                }
            } catch {
                skipped.append(frame.relative + "  " + error.localizedDescription)
                frame.stars = -3
                frame.embedded = -3
                frame.hasRatingSlot = false
            }
            if frame.stars == -3 { result.warnings += 1 }
            result.rows.append(frame)
            if i % 16 == 0 || i+1 == images.count { update(i+1,images.count) }
        }
        result.errors = skipped
        result.rows.sort {
            if $0.stars != $1.stars { return $0.stars > $1.stars }
            return $0.relative < $1.relative
        }
        return result
    }
}

enum Output {
    static func ensureAccess() async throws {
        guard Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") != nil else {
            throw CardError.photoAccess
        }
        let state = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard state == .authorized || state == .limited else { throw CardError.photoAccess }
    }

    static func add(_ frame: Frame) async throws {
        try SourceCheck.validate(frame)
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }
        let tmp = scratch.appendingPathComponent(frame.url.lastPathComponent)
        try verifiedCopy(frame, to: tmp)
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = frame.url.lastPathComponent
            options.shouldMoveFile = false
            request.addResource(with: .photo, fileURL: tmp, options: options)
        }
    }

    static func verifiedCopy(_ frame: Frame, to url: URL) throws {
        let fm = FileManager.default
        try fm.copyItem(at: frame.url, to: url)
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              Int64(size) == frame.bytes else {
            try? fm.removeItem(at: url)
            throw CardError.verify
        }
    }

    static func newFolder(in dest: URL, root: URL) throws -> URL {
        let a = root.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        let b = dest.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        guard b != a, !b.hasPrefix(a + "/") else { throw CardError.same }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let name = "StarCard-" + stamp.string(from: Date()) + "-" + String(UUID().uuidString.prefix(4))
        let sub = dest.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        return sub
    }

    static func copy(_ frame: Frame, into dir: URL) throws {
        try SourceCheck.validate(frame)
        let parts = frame.relative.split(separator: "/")
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { throw CardError.invalidPath }
        var folder = dir
        for part in parts.dropLast() { folder.appendPathComponent(String(part), isDirectory: true) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent(frame.url.lastPathComponent)
        try verifiedCopy(frame, to: dest)
    }
}

enum Thumbnails {
    private static let slots = DispatchSemaphore(value: 3)
    static func load(_ url: URL, pixels: Int) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        slots.wait()
        defer { slots.signal() }
        guard !Task.isCancelled else { return nil }
        var opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if pixels > 1000 && ["jpg","jpeg"].contains(url.pathExtension.lowercased()) {
            opts.removeValue(forKey: kCGImageSourceCreateThumbnailFromImageIfAbsent)
            opts[kCGImageSourceCreateThumbnailFromImageAlways] = true
        }
        let primary = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
            CGImageSourceCreateThumbnailAtIndex($0, 0, opts as CFDictionary)
        }
        if let primary, !PhotoFormats.isRaw(url) || max(primary.width,primary.height) >= min(pixels,1600) {
            return UIImage(cgImage: primary)
        }
        // When ImageIO only found a tiny image, check standard preview directories.
        // Never scan for arbitrary JPEG signatures in the sensor data.
        if !Task.isCancelled, PhotoFormats.isRaw(url), url.pathExtension.lowercased() != "cr3",
           let (bytes, orientation) = try? MetadataReader().embeddedPreview(url),
           let embedded = CGImageSourceCreateWithData(bytes as CFData, nil) {
            opts.removeValue(forKey: kCGImageSourceCreateThumbnailFromImageIfAbsent)
            opts[kCGImageSourceCreateThumbnailFromImageAlways] = true
            let props = CGImageSourceCopyPropertiesAtIndex(embedded, 0, nil) as? [CFString: Any]
            let oriented = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            if let image = CGImageSourceCreateThumbnailAtIndex(embedded, 0, opts as CFDictionary),
               max(image.width,image.height) > max(primary?.width ?? 0,primary?.height ?? 0) {
                let turns: [UIImage.Orientation] = [.up,.up,.upMirrored,.down,.downMirrored,
                                                    .leftMirrored,.right,.rightMirrored,.left]
                let direction = oriented == 1 && turns.indices.contains(orientation) ? turns[orientation] : .up
                return UIImage(cgImage: image, scale: 1, orientation: direction)
            }
        }
        return primary.map { UIImage(cgImage: $0) }
    }
}
