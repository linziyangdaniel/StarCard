import SwiftUI

// Simulator-only host. The app target never includes files from tests/.
@main
struct CopyPreview: App {
    @State private var presented = false
    private let request: CopyRequest

    init() {
        let tmp = FileManager.default.temporaryDirectory
        let source = tmp.appendingPathComponent("DCIM/100CANON", isDirectory: true)
        try! FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let files: [Frame] = (1...3).flatMap { index in
            ["DNG", "JPG"].map { ext in
                let name = "IMG_\(6020 + index).\(ext)"
                let file = source.appendingPathComponent(name)
                if !FileManager.default.fileExists(atPath: file.path) {
                    try! FileManager.default.copyItem(at: Bundle.main.url(forResource: "PAIR_01", withExtension: ext)!, to: file)
                }
                let attrs = try! file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                return Frame(url: file, relative: "100CANON/" + name,
                             bytes: Int64(attrs.fileSize!), modified: attrs.contentModificationDate,
                             stars: 4, source: "内嵌")
            }
        }
        request = CopyRequest(destination: .lightroom, selection: files, catalog: Catalog(files))
    }

    var body: some Scene {
        WindowGroup {
            Color(uiColor: .secondarySystemBackground)
                .onAppear { presented = true }
                .sheet(isPresented: $presented) {
                    CopyOptions(request: request, rename: true)
                }
        }
    }
}
