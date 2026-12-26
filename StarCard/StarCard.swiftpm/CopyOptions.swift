import SwiftUI

struct CopyRequest: Identifiable {
    let id = UUID()
    let folder: FolderAccess
    let source: URL
    let selection: [Frame]
    let catalog: Catalog
}

private struct DirectorySnapshot {
    let groups: [[Frame]]
    let occupied: Set<String>
}

struct CopyOptions: View {
    let request: CopyRequest
    let onCopy: ([NamedPhoto]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rename = false
    @State private var rule = NamingRule()
    @State private var directory: DirectorySnapshot?
    @State private var items = [NamedPhoto]()
    @State private var error: String?
    @State private var plannedRule: NamingRule?
    private var activeRule: NamingRule? { rename ? rule : nil }
    private var ready: Bool {
        !items.isEmpty && plannedRule == activeRule && error == nil
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(request.folder.url.lastPathComponent, systemImage: "folder")
                    Toggle("批量重命名", isOn: $rename)
                    if rename {
                        LabeledContent("文件名前缀") {
                            TextField("可留空", text: $rule.prefix)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .multilineTextAlignment(.trailing)
                        }
                        LabeledContent("起始编号") {
                            TextField("1", text: $rule.start)
                                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                        Picker("编号位数", selection: $rule.digits) {
                            ForEach(1...6, id: \.self) { n in Text("\(n) 位").tag(n) }
                        }
                    }
                } footer: {
                    Text(rename
                        ? "只改副本名，按列表顺序编号。成对的 RAW 和 JPG 共用编号，遇到已有名称会跳过该编号。"
                        : "直接存入所选文件夹，不创建子目录。重名时自动添加 _2、_3 等后缀，保留已有文件。")
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                } else if ready {
                    Section("文件名预览 · \(items.count) 个文件") {
                        ForEach(items) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.frame.relative).font(.caption).foregroundStyle(.secondary)
                                Label(item.name, systemImage: "arrow.right")
                                    .font(.body.monospacedDigit())
                            }
                        }
                    }
                } else {
                    ProgressView("正在检查文件名…")
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("拷贝选项")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("开始拷贝") {
                        guard ready else { return }
                        onCopy(items)
                        dismiss()
                    }.disabled(!ready)
                }
            }
        }
        .task(id: activeRule) { await preview(activeRule) }
    }

    @MainActor private func preview(_ naming: NamingRule?) async {
        items = []
        error = naming?.error
        guard error == nil else { return }
        do {
            if directory == nil {
                let request = request
                let snapshot = try await Task.detached(priority: .userInitiated) {
                    let existing = try FilePlan.existing(in: request.folder.url, source: request.source)
                    return DirectorySnapshot(groups: FilePlan.groups(request.selection, catalog: request.catalog),
                                             occupied: existing)
                }.value
                try Task.checkCancellation()
                directory = snapshot
            }
            guard let directory else { return }
            let job = Task.detached(priority: .userInitiated) {
                try FilePlan.make(groups: directory.groups, occupied: directory.occupied, rule: naming)
            }
            let result = try await withTaskCancellationHandler(operation: { try await job.value },
                                                                onCancel: { job.cancel() })
            try Task.checkCancellation()
            plannedRule = naming
            items = result
        } catch let issue {
            if !Task.isCancelled { error = issue.localizedDescription }
        }
    }
}
