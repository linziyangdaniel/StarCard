import SwiftUI

// Simulator-only host. The app target never includes files from tests/.
@main
struct CopyPreview: App {
    @State private var presented = false
    private let request: CopyRequest

    init() {
        let tmp = FileManager.default.temporaryDirectory
        let folder = tmp.appendingPathComponent("旅行精选", isDirectory: true)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = tmp.appendingPathComponent("DCIM", isDirectory: true)
        let files = (1...8).flatMap { index in
            ["CR3", "JPG"].map { ext in
                let name = "100CANON/IMG_\(6020 + index).\(ext)"
                return Frame(url: source.appendingPathComponent(name), relative: name,
                             bytes: 1, modified: nil, stars: 4, source: "内嵌")
            }
        }
        request = CopyRequest(folder: FolderAccess(folder), source: source,
                              selection: files, catalog: Catalog(files))
    }

    var body: some Scene {
        WindowGroup {
            Color(uiColor: .secondarySystemBackground)
                .onAppear { presented = true }
                .sheet(isPresented: $presented) {
                    CopyOptions(request: request, onCopy: { _ in }, rename: true)
                }
        }
    }
}
