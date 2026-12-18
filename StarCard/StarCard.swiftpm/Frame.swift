import Foundation

enum PhotoFormats {
    static let raw: Set<String> = [
        "cr2", "cr3", "nef", "nrw", "arw", "sr2", "srf", "rw2", "rwl",
        "dng", "raf", "orf", "pef", "srw", "3fr", "fff"
    ]
    static let scanned = raw.union(["jpg","jpeg","xmp"])
    static func isRaw(_ url: URL) -> Bool { raw.contains(url.pathExtension.lowercased()) }
}

struct Frame: Identifiable, Sendable {
    let url: URL
    let relative: String
    var bytes: Int64
    var modified: Date?
    var stars: Int
    var source: String
    var embedded = -2
    var id: URL { url }
    var raw: Bool { PhotoFormats.isRaw(url) }
    // Format capability only. Card permissions and changes are rechecked just before saving.
    var hasRatingSlot = true
    var format: String { url.pathExtension.uppercased() }
    var ratingText: String {
        switch stars {
        case 1...5: return String(repeating: "★", count: stars)
        case -1: return "已拒绝"
        case -3: return "解析异常"
        case -2: return "无星级字段"
        default: return "0 星"
        }
    }
}

enum CardError: LocalizedError {
    case folder, changed, same, photoAccess, verify, invalidPath
    var errorDescription: String? {
        switch self {
        case .folder: return "无法打开文件夹，请检查读卡器或重新选择目录。"
        case .changed: return "文件已变化，请重新扫描。"
        case .same: return "请在来源目录之外选择保存位置，例如「我的 iPad」。"
        case .photoAccess: return "没有添加照片权限。请允许添加，或选择存到文件夹。"
        case .verify: return "副本大小异常，请检查可用空间和读卡器。"
        case .invalidPath: return "文件路径无效。"
        }
    }
}

enum SourceCheck {
    static func validate(_ frame: Frame) throws {
        let attrs = try URL(fileURLWithPath: frame.url.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey])
        guard attrs.isSymbolicLink != true, let count = attrs.fileSize, count > 0,
              Int64(count) == frame.bytes, attrs.contentModificationDate == frame.modified else { throw CardError.changed }
    }

}
