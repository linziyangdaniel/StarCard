import Foundation

enum ShareFormat: String, CaseIterable, Sendable {
    case raw = "仅 RAW", jpeg = "仅 JPG", both = "RAW + JPG"

    func includes(_ frame: Frame) -> Bool {
        self == .both || frame.raw == (self == .raw)
    }

    // Filter before assigning numbers so omitted formats never leave gaps.
    func groups(from all: [[Frame]]) -> [[Frame]] {
        all.compactMap { group in
            let files = group.filter(includes)
            return files.isEmpty ? nil : files
        }
    }
}

// Give the receiving extension local files with the previewed names. Never expose
// writable URLs on a memory card or require a photo-library round trip.
final class ShareBatch: Sendable {
    private let folder: URL
    let urls: [URL]

    private init(folder: URL, urls: [URL]) {
        self.folder = folder
        self.urls = urls
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    static func prepare(_ items: [NamedPhoto],
                        in scratch: URL = FileManager.default.temporaryDirectory,
                        progress: (Int) async -> Void) async throws -> ShareBatch {
        guard !items.isEmpty else { throw CardError.invalidPath }
        try Task.checkCancellation()
        let folder = scratch.appendingPathComponent("StarCard-Share-" + UUID().uuidString, isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            var urls = [URL]()
            for item in items {
                try Task.checkCancellation()
                try FilePlan.copy(item, into: folder)
                urls.append(folder.appendingPathComponent(item.name, isDirectory: false))
                await progress(urls.count)
            }
            try Task.checkCancellation()
            return ShareBatch(folder: folder, urls: urls)
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }
}
