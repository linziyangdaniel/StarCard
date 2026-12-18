import Foundation

enum SyncRule: String, CaseIterable, Sendable {
    case higher = "取较高星级", raw = "以 RAW 为准", jpeg = "以 JPG 为准"
}
struct RatingJob: Sendable {
    let files: [Frame]
    let value: Int
    var changes: [Frame] {
        files.filter { frame in
            if frame.embedded == -2 && value == 0 && frame.source == "内嵌" { return false }
            return frame.embedded != value
        }
    }
}

struct Catalog: Sendable {
    let ordered: [Frame]
    let index: [URL:Frame]
    let peer: [URL:URL]
    init(_ files: [Frame] = []) {
        ordered = files
        index = Dictionary(files.map { ($0.id,$0) }, uniquingKeysWith: { first,_ in first })
        var links = [URL:URL]()
        // Directory is case sensitive. Only the base name is case folded.
        let grouped = Dictionary(grouping: files) { f in
            f.url.deletingLastPathComponent().standardizedFileURL.path + "/" +
                f.url.deletingPathExtension().lastPathComponent.lowercased()
        }
        for group in grouped.values where group.count == 2 && group[0].raw != group[1].raw {
            links[group[0].id] = group[1].id
            links[group[1].id] = group[0].id
        }
        peer = links
    }
    private init(ordered: [Frame], index: [URL:Frame], peer: [URL:URL]) {
        self.ordered = ordered
        self.index = index
        self.peer = peer
    }
    func replacing(_ changes: [URL:Frame]) -> Catalog {
        if changes.isEmpty { return self }
        var newIndex = index
        for (id,f) in changes { newIndex[id] = f }
        return Catalog(ordered: ordered.map { changes[$0.id] ?? $0 }, index: newIndex, peer: peer)
    }
    func mate(_ f: Frame) -> Frame? {
        guard let id = peer[f.id] else { return nil }
        return index[id]
    }
    func members(_ f: Frame) -> [Frame] {
        guard let other = mate(f) else { return [f] }
        return f.raw ? [f, other] : [other, f]
    }
    func representative(_ f: Frame, merged: Bool) -> Frame? {
        guard merged, let other = mate(f) else { return f }
        if f.raw { return nil }
        var photo = f
        photo.stars = max(f.stars,other.stars)
        return photo
    }
    func summary(_ f: Frame) -> String {
        let group = members(f)
        let hint = group.contains { $0.raw && !$0.hasRatingSlot } ? " · RAW 只读" : ""
        guard group.count == 2 else { return f.source + hint }
        func mark(_ n: Int) -> String {
            switch n {
            case -3: return "异常"
            case -2: return "–"
            case -1: return "拒绝"
            default: return "\(n)★"
            }
        }
        return "\(group[0].format) \(mark(group[0].embedded))  JPG \(mark(group[1].embedded))" + hint
    }
    func jobs(ids: Set<URL>, rating: Int? = nil, rule: SyncRule = .higher) -> [RatingJob] {
        var seen = Set<URL>()
        var result = [RatingJob]()
        for file in ordered where ids.contains(file.id) && !seen.contains(file.id) {
            let group = members(file)
            seen.formUnion(group.map(\.id))
            let value: Int
            if let rating {
                value = rating
            } else {
                guard group.count == 2 else { continue }
                let raw = group[0].embedded, jpg = group[1].embedded
                guard raw != jpg else { continue }
                switch rule {
                case .higher: value = max(raw,jpg)
                case .raw: value = raw
                case .jpeg: value = jpg
                }
                // Missing metadata must never be interpreted as an instruction to clear.
                if value == -2 { continue }
            }
            let job = RatingJob(files: group, value: value)
            if !job.changes.isEmpty { result.append(job) }
        }
        return result
    }
}
