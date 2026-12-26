import SwiftUI
import UIKit

enum Kind: String, CaseIterable {
    case all = "全部格式", raw = "RAW", jpeg = "JPG"
}
struct WorkProgress {
    let title: String
    let done: Int
    let total: Int
}

struct RunLog: Sendable {
    var title: String
    var lines: [String] = []
    var saved = Set<URL>()
}

@MainActor
final class Session: ObservableObject {
    @Published var levels: Set<Int> = []
    @Published var recursive = false
    @Published var merge = true { didSet { refreshDisplay() } }
    @Published var kind: Kind = .all { didSet { refreshDisplay() } }
    @Published var rawFormat = "" { didSet { refreshDisplay() } }
    private(set) var rawFormats = [String]()
    @Published var embeddedOnly = false { didSet { refreshDisplay() } }
    @Published var rule: SyncRule = .higher
    @Published var saving = false
    @Published var saveStatus = ""
    @Published var saveError = false
    @Published private(set) var catalog = Catalog()
    @Published private(set) var root: FolderAccess?
    @Published private(set) var rows = [Frame]()
    @Published private(set) var counts = [Int:Int]()
    @Published var chosen = Set<URL>()
    @Published var saved = Set<URL>()
    @Published var progress: WorkProgress?
    @Published var log: RunLog?
    @Published var showLog = false
    @Published var cancelling = false
    @Published var notice: String?
    private var running: Task<Void,Never>?
    private var operation = UUID()
    private var ratingQueue = [(url:URL, value:Int)]()
    var busy: Bool { progress != nil || saving }

    var merged: Bool { merge && kind == .all }
    func refreshDisplay() {
        rows = catalog.ordered.compactMap { frame -> Frame? in
            if kind == .raw && (!frame.raw || (!rawFormat.isEmpty && frame.format != rawFormat)) { return nil }
            if kind == .jpeg && frame.raw { return nil }
            if embeddedOnly && frame.source != "内嵌" && !(merged && catalog.mate(frame)?.source == "内嵌") { return nil }
            return catalog.representative(frame, merged: merged)
        }
        summarize()
        chosen.formIntersection(Set(shown.map(\.id)))
    }
    func exportMembers(_ frame: Frame) -> [Frame] {
        guard let original = catalog.index[frame.id] else { return [] }
        return merged ? catalog.members(original) : [original]
    }
    func bucket(_ score: Int) -> Int { score == -2 ? 0 : score }
    func switchLevel(_ level: Int) {
        if !levels.insert(level).inserted { levels.remove(level) }
        chosen.removeAll()
    }
    var shown: [Frame] {
        rows.filter { f in
            return levels.isEmpty || levels.contains(bucket(f.stars))
        }
    }
    var selected: [Frame] { shown.filter { chosen.contains($0.id) }.flatMap { exportMembers($0) } }
    var newSelections: [Frame] { selected.filter { !saved.contains($0.id) } }
    func stop() { cancelling = true; running?.cancel() }

    func begin(_ title: String) -> UUID {
        operation = UUID()
        progress = WorkProgress(title: title, done: 0, total: 0)
        cancelling = false
        UIApplication.shared.isIdleTimerDisabled = true
        return operation
    }
    func end() {
        progress = nil
        operation = UUID()
        running = nil
        cancelling = false
        UIApplication.shared.isIdleTimerDisabled = false
    }
    func tick(_ id: UUID, _ title: String, _ done: Int, _ total: Int) {
        if operation == id { progress = WorkProgress(title: title, done: done, total: total) }
    }
    func clear() {
        catalog = Catalog(); rows = []; chosen = []; counts = [:]; saveStatus = ""; saveError = false
        root = nil; log = nil
        rawFormats = []; rawFormat = ""
    }
    func open(_ url: URL) {
        guard !busy else { return }
        let access = FolderAccess(url)
        clear()
        root = access
        let id = begin("查找照片")
        let deep = recursive
        running = Task.detached(priority: .userInitiated) { [self] in
            do {
                let result = try CardScanner.run(url, recursive: deep) { done,total in
                    let label = total == 0 ? "查找照片" : "读取星级"
                    Task { @MainActor in self.tick(id, label, done, total) }
                }
                try Task.checkCancellation()
                await self.loaded(result)
            } catch {
                await self.failed(error)
            }
        }
    }
    func failed(_ error: Error) {
        if rows.isEmpty { root = nil }
        notice = error is CancellationError ? "已停止扫描。" : error.localizedDescription
        end()
    }
    func loaded(_ result: ScanResult) {
        catalog = Catalog(result.rows)
        rawFormats = Set(result.rows.filter { $0.raw }.map { $0.format }).sorted()
        refreshDisplay()
        if !result.errors.isEmpty {
            log = RunLog(title: "扫描时遇到 \(result.errors.count) 个问题", lines: result.errors)
            showLog = true
        } else if rows.isEmpty {
            notice = "此层没有照片，可展开侧栏进入子目录，或打开「包含子文件夹」。"
        }
        end()
    }

    func summarize() {
        counts = Dictionary(grouping: rows, by: { bucket($0.stars) }).mapValues { $0.count }
    }
    func rate(_ ids: Set<URL>, _ value: Int) {
        guard !busy, (0...5).contains(value) else { return }
        save(catalog.jobs(ids: ids, rating: value), syncing: false)
    }
    // Capture the URL at key-down, not at the time the previous SD write ends.
    func rateInViewer(_ id: URL, _ value: Int) {
        guard progress == nil, (0...5).contains(value), catalog.index[id] != nil else { return }
        if !saving { rate([id],value); return }
        let peer = catalog.peer[id]
        ratingQueue.removeAll { $0.url == id || $0.url == peer }
        ratingQueue.append((id,value))
        saveStatus = "正在保存 · 还有 \(ratingQueue.count) 组"
    }
    var syncIDs: Set<URL> { chosen.isEmpty ? Set(shown.map(\.id)) : chosen }
    var canSync: Bool {
        guard !busy, !catalog.peer.isEmpty else { return false }
        if !chosen.isEmpty { return chosen.contains { catalog.peer[$0] != nil } }
        return shown.contains { catalog.peer[$0.id] != nil }
    }
    func synchronize(_ ids: Set<URL>) {
        guard !busy else { return }
        save(catalog.jobs(ids: ids, rule: rule), syncing: true)
    }
    private func save(_ jobs: [RatingJob], syncing: Bool) {
        saveError = false
        guard !jobs.isEmpty else {
            saveStatus = syncing ? "当前范围没有可同步的差异" : "星级未变化"
            return
        }
        saving = true
        saveStatus = "正在保存…"
        UIApplication.shared.isIdleTimerDisabled = true
        let source = catalog
        running = Task.detached(priority: .userInitiated) { [self] in
            var updates = [URL:Frame]()
            var report = RunLog(title: "")
            var complete = 0
            var attempted = 0
            for job in jobs {
                if Task.isCancelled { break }
                attempted += 1
                if attempted % 10 == 1 && jobs.count > 1 {
                    await self.saveProgress(attempted,jobs.count)
                }
                var changes = 0
                do {
                    try autoreleasepool { try CardWriter.check(job) }
                    for frame in job.changes {
                        let updated = try autoreleasepool { try CardWriter.commit(frame, value: job.value) }
                        updates[frame.id] = updated
                        changes += 1
                    }
                    complete += 1
                } catch {
                    let path = job.files.map(\.relative).joined(separator: " + ")
                    let prefix = changes > 0 ? "部分成功，请重新扫描。 " : ""
                    report.lines.append(path + "  " + prefix + error.localizedDescription)
                    // A card disconnect or verification failure must halt subsequent writes.
                    if changes > 0 { break }
                    if let reason = error as? WriteIssue {
                        if case .verification = reason { break }
                    } else { break }
                }
            }
            let updated = source.replacing(updates)
            let verb = syncing ? "已同步" : "已保存"
            report.title = "\(verb) \(complete) 组 · \(updates.count) 个文件"
            if jobs.count > attempted { report.lines.append("未处理 \(jobs.count-attempted) 组") }
            await self.didSave(updated, report: report)
        }
    }
    private func saveProgress(_ done: Int, _ total: Int) {
        saveStatus = "正在保存 \(done) / \(total)"
    }
    private func didSave(_ updated: Catalog, report: RunLog) {
        catalog = updated
        refreshDisplay()
        log = report
        saveError = !report.lines.isEmpty
        saving = false
        running = nil
        if saveError {
            if !ratingQueue.isEmpty {
                log?.lines.append("以下照片尚未处理，请先重新扫描。")
                for entry in ratingQueue { log?.lines.append(entry.url.lastPathComponent + "  目标 \(entry.value) 星") }
                ratingQueue.removeAll()
            }
            saveStatus = report.title + " · 有项目未完成"
        } else {
            while !ratingQueue.isEmpty {
                let entry = ratingQueue.removeFirst()
                let jobs = catalog.jobs(ids: [entry.url], rating: entry.value)
                if !jobs.isEmpty {
                    save(jobs, syncing: false)
                    return
                }
            }
            saveStatus = report.title
        }
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func importPhotos() {
        let items = newSelections.map { NamedPhoto(frame: $0, name: $0.url.lastPathComponent) }
        transfer(items, destination: nil)
    }

    func transfer(_ items: [NamedPhoto], destination: FolderAccess?) {
        guard !busy, root != nil, !items.isEmpty else { return }
        saveStatus = ""
        let photos = destination == nil
        let id = begin(photos ? "准备添加原片" : "准备复制")
        running = Task.detached(priority: .userInitiated) { [self] in
            defer { withExtendedLifetime(destination) {} }
            if photos {
                do { try await Output.ensureAccess() }
                catch { await self.failed(error); return }
            }
            var report = RunLog(title: "")
            var count = 0
            var mappings = [String]()
            for item in items {
                if Task.isCancelled { break }
                await self.tick(id, item.name, count, items.count)
                do {
                    if let destination {
                        try FilePlan.copy(item, into: destination.url)
                        if item.name != item.frame.url.lastPathComponent {
                            mappings.append(item.frame.relative + " → " + item.name)
                        }
                    } else {
                        try await Output.add(item.frame)
                    }
                    report.saved.insert(item.id)
                } catch {
                    report.lines.append(item.frame.relative + "  " + error.localizedDescription)
                }
                count += 1
            }
            let action = photos ? "已添加到照片" : "已复制"
            report.title = "\(action) \(report.saved.count) 个 · 失败 \(report.lines.count) 个 · 未处理 \(items.count-count) 个"
            if let destination {
                report.lines.insert("目标文件夹  " + destination.url.lastPathComponent, at: 0)
                report.lines.append(contentsOf: mappings)
            }
            await self.finished(report, photos: photos)
        }
    }
    func finished(_ result: RunLog, photos: Bool) {
        if photos { saved.formUnion(result.saved) }
        chosen.removeAll()
        log = result
        end()
        showLog = true
    }
}
