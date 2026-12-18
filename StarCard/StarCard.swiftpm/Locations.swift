import SwiftUI

struct Place: Identifiable, Codable {
    var id = UUID()
    var name: String
    var bookmark: Data?
}

@MainActor
final class Locations: ObservableObject {
    @Published var entries: [Place] = []
    @Published var access = [UUID:FolderAccess]()
    @Published var message: String?
    @Published var refreshID = UUID()
    private let key = "StarCard.places.2"
    init() {
        if let d = UserDefaults.standard.data(forKey: key),
           let items = try? JSONDecoder().decode([Place].self, from: d) {
            entries = items
        }
    }
    func save() {
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: key) }
    }
    func refresh() {
        for i in entries.indices {
            let place = entries[i]
            guard let data = place.bookmark else { continue }
            var stale = false
            do {
                let u = try URL(resolvingBookmarkData: data, options: [.withoutUI],
                                relativeTo: nil, bookmarkDataIsStale: &stale)
                let grant = FolderAccess(u)
                guard try u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                    access[place.id] = nil
                    continue
                }
                access[place.id] = grant
                if stale, let fresh = try? u.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
                    entries[i].bookmark = fresh
                }
            } catch { access[place.id] = nil }
        }
        save()
        refreshID = UUID()
    }
    func add(_ url: URL, replacing id: UUID?) {
        let grant = FolderAccess(url)
        let data = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        let existing = access.first { $0.value.url.standardizedFileURL == url.standardizedFileURL }?.key
        let place = Place(id: id ?? existing ?? UUID(), name: url.lastPathComponent, bookmark: data)
        entries.removeAll { $0.id == place.id }
        entries.insert(place, at: 0)
        access[place.id] = grant
        if data == nil { message = "这个位置暂时无法记住，下次请重新授权。" }
        save()
        refreshID = UUID()
    }
    func forget(_ id: UUID) {
        entries.removeAll { $0.id == id }
        access[id] = nil
        save()
    }
}

struct FolderBranch: View {
    let folder: URL
    let label: String
    let isRoot: Bool
    let current: URL?
    let select: (URL) -> Void
    @State private var expanded = false
    @State private var subfolders: [URL] = []
    @State private var failed = false
    @State private var loading = true

    nonisolated static func children(_ folder: URL) throws -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        let entries = try FileManager.default.contentsOfDirectory(at: folder,
            includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        return entries.filter {
            guard let v = try? $0.resourceValues(forKeys: Set(keys)) else { return false }
            return v.isDirectory == true && v.isSymbolicLink != true && v.isPackage != true
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if loading { ProgressView() }
            else if failed { Text("未连接，请重新授权").font(.caption) }
            else if subfolders.isEmpty { Text("无子文件夹").font(.caption).foregroundStyle(.secondary) }
            ForEach(subfolders, id: \.self) { sub in
                FolderBranch(folder: sub, label: sub.lastPathComponent, isRoot: false,
                             current: current, select: select)
            }
        } label: {
            Button { select(folder) } label: {
                Label(label, systemImage: isRoot ? "externaldrive" : "folder")
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6).contentShape(Rectangle())
                    .foregroundStyle(current == folder ? Color.accentColor : Color.primary)
            }.buttonStyle(.borderless)
        }
        .task(id: expanded) {
            guard expanded else { return }
            loading = true
            let source = folder
            let result = await Task.detached(priority: .userInitiated) { try? Self.children(source) }.value
            guard !Task.isCancelled else { return }
            failed = result == nil
            subfolders = result ?? []
            loading = false
        }
    }
}
