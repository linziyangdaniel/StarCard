// Optional macOS integration test. Run in the directory containing StarCard.swiftpm.
// swiftc StarCard.swiftpm/{Metadata,Frame,CardWriter,Pairing,Paging}.swift tests/main.swift -o /tmp/cardcheck && /tmp/cardcheck
import Foundation
let reader = MetadataReader()
let fm = FileManager.default
let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
try fm.createDirectory(at: base, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: base) }
for (i, expected) in [-2, 1, 3, 4, 5].enumerated() {
    let original = URL(fileURLWithPath: "TestCard/DCIM/100CANON/TEST_000\(i + 1).JPG")
    let url = base.appendingPathComponent(original.lastPathComponent)
    try fm.copyItem(at: original, to: url)
    let score = try reader.rating(url)
    precondition(score == expected)
    let attrs = try url.resourceValues(forKeys: [.fileSizeKey,.contentModificationDateKey])
    let frame = Frame(url: url, relative: url.lastPathComponent, bytes: Int64(attrs.fileSize!),
                      modified: attrs.contentModificationDate, stars: score, source: "内嵌", embedded: score)
    try CardWriter.check(RatingJob(files: [frame], value: 2))
    let updated = try CardWriter.commit(frame, value: 2)
    let reread = try reader.rating(url)
    precondition(reread == 2 && updated.stars == reread && updated.embedded == 2)
    let before = try Data(contentsOf: original)
    let after = try Data(contentsOf: url)
    if expected >= 0 {
        precondition(before.count == after.count && zip(before, after).filter { $0.0 != $0.1 }.count == 1)
    } else {
        precondition(after.count == before.count + MetadataReader.jpegMarker(2).count)
    }
}
func file(_ path: String, _ value: Int) -> Frame {
    Frame(url: base.appendingPathComponent(path), relative: path, bytes: 100, modified: nil,
          stars: value, source: "内嵌", embedded: value)
}
let raw = file("100CANON/IMG_0001.CR3",2)
let jpg = file("100CANON/img_0001.JPG",5)
let lone = file("101CANON/IMG_0001.JPG",1)
let c = Catalog([raw, jpg, lone])
precondition(c.mate(raw)?.url == jpg.url && c.mate(lone) == nil)
precondition(c.representative(raw, merged:true) == nil)
precondition(c.representative(jpg, merged:true)?.stars == 5)
let both: Set<URL> = [raw.id,jpg.id]
let change = c.jobs(ids: both, rating: 3)
precondition(change.count == 1 && change[0].changes.count == 2)
precondition(c.jobs(ids: [jpg.id], rating: 0)[0].changes.count == 2)
precondition(c.jobs(ids: both, rule: .higher)[0].changes.first?.url == raw.url)
precondition(c.jobs(ids: [raw.id], rule: .raw)[0].value == 2)
precondition(c.jobs(ids: [raw.id], rule: .jpeg)[0].value == 5)
precondition(c.jobs(ids: [lone.id], rule: .higher).isEmpty)
let ambiguous = Catalog([raw,jpg,file("100CANON/IMG_0001.CR2",4)])
precondition(ambiguous.peer.isEmpty)
let missing = Catalog([file(raw.relative,-2),jpg])
precondition(missing.jobs(ids: both,rule: .raw).isEmpty)
let zero = Catalog([file(raw.relative,0),jpg])
precondition(zero.jobs(ids: both,rule: .raw)[0].value == 0)
print("JPEG write, pair detection, merged display and sync rule tests passed.")

var cursor = Paging(count: 5, initial: 2)
precondition(cursor.index == 2 && cursor.previous && cursor.next)
precondition(cursor.move(to: 1))
precondition(cursor.move(to: 0))
precondition(!cursor.move(to: -1))
precondition(!cursor.previous && cursor.next)
precondition(cursor.nearest(512, width: 1024) == 1)
precondition(cursor.nearest(-70, width: 1024) == 0)
precondition(cursor.nearest(4700, width: 1024) == 4)
precondition(cursor.move(to: 4))
precondition(!cursor.next && !cursor.move(to: 5))
for i in 0...5 { precondition(Paging.score(for: String(i)) == i) }
for bad in ["6","9","x","12","-1"] { precondition(Paging.score(for: bad) == nil) }
print("Paging and rating key tests passed.")

for direction in [-1,1] {
    let routes: [ArrowGate.Input] = [.hardware,.press,.command]
    for first in routes {
        for second in routes {
            var gate = ArrowGate()
            precondition(gate.accept(direction, from: first, at: 10))
            precondition(!gate.accept(direction, from: second, at: 10.008))
            precondition(gate.accept(direction, from: second, at: 10.15))
            precondition(gate.accept(-direction, from: first, at: 10.17))
        }
    }
}
print("Arrow gate tests passed.")

for ext in PhotoFormats.raw {
    let item = file("Mixed/DSC_001." + ext.uppercased(), 4)
    let companion = file("Mixed/dsc_001.JpEg", 1)
    let pair = Catalog([item,companion])
    precondition(item.raw && !companion.raw && pair.mate(item)?.id == companion.id)
    precondition(pair.representative(companion,merged:true)?.stars == 4)
    precondition(pair.jobs(ids: [companion.id],rule: .raw).first?.value == 4)
}
let three = Catalog([file("ABC.NEF",1),file("ABC.dng",2),file("ABC.JPG",3)])
precondition(three.peer.isEmpty)
for i in [1,2] {
    let old = i == 1 ? 3 : -2
    let url = base.appendingPathComponent("PAIR_0\(i).DNG")
    let src = URL(fileURLWithPath: "DNG-Test/PAIR_0\(i).DNG")
    try fm.copyItem(at: src, to: url)
    let first = try reader.rating(url)
    precondition(first == old && reader.canEdit(url,current:first))
    let previewBefore = try reader.embeddedPreview(url)
    let props = try url.resourceValues(forKeys: [.fileSizeKey,.contentModificationDateKey])
    let frame = Frame(url:url, relative:url.lastPathComponent, bytes:Int64(props.fileSize!),
                      modified:props.contentModificationDate, stars:first,source:"内嵌",embedded:first)
    try CardWriter.check(RatingJob(files:[frame],value:5))
    let edited = try CardWriter.commit(frame,value:5)
    let data = try Data(contentsOf: url)
    let initial = try Data(contentsOf: src)
    let previewAfter = try reader.embeddedPreview(url)
    precondition(edited.stars == 5 && data.count == initial.count)
    precondition(previewBefore != nil && previewAfter?.0 == previewBefore?.0)
    precondition(initial.suffix(327680) == data.suffix(327680))
    let cleared = try CardWriter.commit(edited,value:0)
    let reread = try reader.rating(url)
    precondition(cleared.stars == 0 && reread == 0)
}
print("Multi-brand pairing, ambiguous names, embedded DNG previews and fixed-size writes passed.")
