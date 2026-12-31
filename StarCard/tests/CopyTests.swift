import Foundation

@main
struct CopyTests {
    static func main() async throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        let src = tmp.appendingPathComponent("DCIM", isDirectory: true)
        let dst = tmp.appendingPathComponent("exports", isDirectory: true)
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)

        func photo(_ relative: String) throws -> Frame {
            let url = src.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let sample = "DNG-Test/PAIR_01." + url.pathExtension.uppercased()
            try fm.copyItem(at: URL(fileURLWithPath: sample), to: url)
            let attrs = try url.resourceValues(forKeys: [.fileSizeKey,.contentModificationDateKey])
            return Frame(url: url, relative: relative, bytes: Int64(attrs.fileSize!),
                         modified: attrs.contentModificationDate, stars: -2, source: "内嵌")
        }
        let a = try photo("A/IMG.JPG"), b = try photo("B/IMG.JPG")
        let raw = try photo("A/img.dng"), other = try photo("C/IMG.dng")
        let photos = [a,b,raw,other]
        let catalog = Catalog(photos)
        let groups = FilePlan.groups(photos, catalog: catalog)
        precondition(groups.count == 3 && groups[0].count == 2)
        let single = FilePlan.groups([a], catalog: catalog)
        precondition(single[0].count == 1)
        let orig = try photos.map { try Data(contentsOf: $0.url) }
        let sentinel = dst.appendingPathComponent("img.jpg")
        try Data([1,2]).write(to: sentinel)
        let used = try FilePlan.existing(in: dst, source: src)
        let items = try FilePlan.make(groups: groups, occupied: used, rule: nil)
        precondition(items.map(\.name) == ["IMG_2.JPG","img_2.dng","IMG_3.JPG","IMG_4.dng"])
        for item in items {
            try FilePlan.copy(item, into: dst)
            let copied = try Data(contentsOf: dst.appendingPathComponent(item.name))
            let original = try Data(contentsOf: item.frame.url)
            precondition(copied == original)
        }
        let files = try fm.contentsOfDirectory(atPath: dst.path)
        precondition(Set(files) == Set(items.map(\.name) + ["img.jpg"]))
        let rule = NamingRule(prefix: "旅行_", start: "8", digits: 2)
        let names = try FilePlan.make(groups: groups, occupied: ["旅行_09"], rule: rule)
        precondition(names.map(\.name) == ["旅行_08.JPG","旅行_08.dng","旅行_10.JPG","旅行_11.dng"])
        for item in names { try FilePlan.copy(item, into: dst) }
        let rawOnly = try FilePlan.make(groups: ShareFormat.raw.groups(from: groups), occupied: [], rule: rule)
        precondition(rawOnly.map(\.name) == ["旅行_08.dng","旅行_09.dng"])
        let jpegOnly = try FilePlan.make(groups: ShareFormat.jpeg.groups(from: groups), occupied: [], rule: nil)
        precondition(jpegOnly.map(\.name) == ["IMG.JPG","IMG_2.JPG"])
        precondition(ShareFormat.raw.groups(from: single).isEmpty)
        let combined = try FilePlan.make(groups: ShareFormat.both.groups(from: groups), occupied: [], rule: rule)
        precondition(combined.map(\.name) == ["旅行_08.JPG","旅行_08.dng","旅行_09.JPG","旅行_10.dng"])
        let scratch = tmp.appendingPathComponent("scratch", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        func checkScratch() throws {
            let remaining = try fm.contentsOfDirectory(atPath: scratch.path)
            precondition(remaining.isEmpty)
        }
        func checkShare() async throws {
            let batch = try await ShareBatch.prepare(combined, in: scratch) { _ in }
            precondition(batch.urls.map(\.lastPathComponent) == combined.map(\.name))
            for (url,item) in zip(batch.urls,combined) {
                let copy = try Data(contentsOf: url)
                let source = try Data(contentsOf: item.frame.url)
                precondition(copy == source && url != item.frame.url)
            }
        }
        try await checkShare()
        try checkScratch()
        let cancelling = Task {
            try await ShareBatch.prepare(combined, in: scratch) { count in
                if count == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do { _ = try await cancelling.value; fatalError("not cancelled") } catch is CancellationError {}
        try checkScratch()
        var stale = b
        stale.bytes += 1
        do {
            _ = try await ShareBatch.prepare([combined[0], NamedPhoto(frame: stale, name: "changed.JPG")],
                                             in: scratch) { _ in }
            fatalError("stale source")
        } catch CardError.changed {}
        try checkScratch()
        print("PASS: Lightroom formats, numbering, original bytes, cancellation and cleanup")
        let unchanged = try photos.map { try Data(contentsOf: $0.url) }
        precondition(orig == unchanged)
        let blocked = NamedPhoto(frame: a, name: "img.jpg")
        do { try FilePlan.copy(blocked, into: dst); fatalError("overwritten") } catch {}
        let old = try Data(contentsOf: sentinel)
        precondition(old == Data([1,2]))
        for prefix in ["../bad","a/b","a:b",".hidden"," space","a\\b"] {
            precondition(NamingRule(prefix: prefix).error != nil)
        }
        for start in ["","-1","1.1","1234567890"] { precondition(NamingRule(start: start).error != nil) }
        for folder in [src,src.appendingPathComponent("A")] {
            do { _ = try FilePlan.existing(in: folder, source: src); fatalError("unsafe destination") }
            catch CardError.same {}
        }
        print("PASS: flat exports, paired numbering, collisions, no overwrites, source integrity and validation")
    }
}
