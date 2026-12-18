import Foundation

enum WriteIssue: LocalizedError {
    case incompatible, verification, locked, tooBig, rejected
    var errorDescription: String? {
        switch self {
        case .incompatible: return "没有可安全改写的内嵌星级位置，或 XMP 预留空间不足。"
        case .verification: return "保存后校验未通过，请重新扫描并核对原片。"
        case .locked: return "文件只读、受保护或无法访问。"
        case .tooBig: return "新增 JPEG 元数据时文件不能超过 150 MiB。"
        case .rejected: return "存在已拒绝或解析异常的文件，已跳过。"
        }
    }
}

enum CardWriter {
    // Preflight both partners, including the authoritative member during sync.
    static func check(_ job: RatingJob) throws {
        guard (0...5).contains(job.value) else { throw WriteIssue.rejected }
        let changing = Set(job.changes.map(\.id))
        for f in job.files {
            guard f.embedded != -3 && f.embedded != -1 && f.stars != -3 else { throw WriteIssue.rejected }
            try SourceCheck.validate(f)
            if changing.contains(f.id) {
                _ = try prepare(f, f.url, job.value)
            } else {
                guard try MetadataReader().rating(f.url) == f.embedded else { throw CardError.changed }
            }
        }
    }

    private static func prepare(_ f: Frame, _ url: URL, _ value: Int) throws -> RatingEdit {
        guard url.standardizedFileURL == f.url.standardizedFileURL, (0...5).contains(value) else { throw CardError.changed }
        let attrs = try url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.isUserImmutableKey,.isWritableKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true, attrs.isUserImmutable != true,
              attrs.isWritable != false, FileManager.default.isWritableFile(atPath: url.path) else { throw WriteIssue.locked }
        try SourceCheck.validate(f)
        let plan = try MetadataReader().plan(url, old: f.embedded, new: value)
        guard plan.offset >= 2, Int64(plan.offset) < f.bytes, Int64(plan.before.count) <= f.bytes-Int64(plan.offset) else { throw WriteIssue.incompatible }
        if plan.insert {
            guard !f.raw else { throw WriteIssue.incompatible }
            guard f.bytes <= 150*1024*1024 else { throw WriteIssue.tooBig }
        }
        return plan
    }

    static func commit(_ frame: Frame, value: Int) throws -> Frame {
        var issue: NSError?
        var result: Result<Frame,Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: frame.url, options: [], error: &issue) { url in
            result = Result { try coordinated(frame, url, value) }
        }
        if let issue { throw issue }
        guard let result else { throw CardError.changed }
        return try result.get()
    }

    private static func coordinated(_ f: Frame, _ url: URL, _ value: Int) throws -> Frame {
        let plan = try prepare(f,url,value)
        var expectedSize = f.bytes
        if plan.insert {
            // Only a new JPEG APP1 needs a temporary atomic replacement.
            var data = try Data(contentsOf: url)
            guard data.count == Int(f.bytes) else { throw CardError.changed }
            data.insert(contentsOf: plan.after, at: plan.offset)
            expectedSize = Int64(data.count)
            try SourceCheck.validate(f)
            try data.write(to: url, options: .atomic)
        } else {
            guard !plan.before.isEmpty, plan.before.count == plan.after.count else { throw WriteIssue.incompatible }
            let h = try FileHandle(forUpdating: url)
            defer { try? h.close() }
            let pos = UInt64(plan.offset)
            try h.seek(toOffset: pos)
            guard try h.read(upToCount: plan.before.count) == plan.before else { throw CardError.changed }
            try h.seek(toOffset: pos)
            try h.write(contentsOf: plan.after)
            try h.synchronize()
            try h.seek(toOffset: pos)
            guard try h.read(upToCount: plan.after.count) == plan.after else { throw WriteIssue.verification }
        }
        let fresh = URL(fileURLWithPath: url.path)
        let attrs = try fresh.resourceValues(forKeys: [.contentModificationDateKey,.fileSizeKey])
        guard let size = attrs.fileSize, Int64(size) == expectedSize,
              try MetadataReader().rating(url) == value else { throw WriteIssue.verification }
        var saved = f
        saved.modified = attrs.contentModificationDate
        saved.bytes = expectedSize
        saved.stars = value
        saved.embedded = value
        saved.hasRatingSlot = true
        saved.source = "内嵌"
        return saved
    }
}
