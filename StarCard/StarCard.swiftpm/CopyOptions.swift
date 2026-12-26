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
    @State var rename = false
    private enum Field { case prefix, start }
    @FocusState private var focused: Field?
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
            Form {
                destination
                if rename { namingFields }
                filePreview
            }
            .formStyle(.grouped)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("拷贝选项")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .confirmationAction) {
                    copyButton.disabled(!ready)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if focused != nil {
                        Spacer()
                        Button("完成") { focused = nil }
                    }
                }
            }
        }
        .modifier(CopySheetCorners())
        .task(id: activeRule) { await preview(activeRule) }
    }

    @ViewBuilder private var copyButton: some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            Button("开始拷贝", action: startCopy)
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
        } else {
            standardButton
        }
        #else
        standardButton
        #endif
    }

    private var standardButton: some View {
        Button("开始拷贝", action: startCopy)
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
    }

    private func startCopy() {
        guard ready else { return }
        focused = nil
        onCopy(items)
        dismiss()
    }

    private var destination: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text("存到文件夹").font(.subheadline).foregroundStyle(.secondary)
                    Text(request.folder.url.lastPathComponent).font(.headline)
                        .lineLimit(2).truncationMode(.middle)
                }
            } icon: {
                Image(systemName: "folder.fill").foregroundStyle(.tint)
            }
            Toggle(isOn: $rename) {
                Label("批量重命名", systemImage: "pencil.line")
            }
        } footer: {
            if !rename {
                Text("直接存入所选文件夹。同名文件自动添加 _2、_3 等后缀。")
            }
        }
    }

    private var namingFields: some View {
        Section {
            LabeledContent("文件名前缀") {
                TextField("可留空", text: $rule.prefix)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
                    .focused($focused, equals: .prefix)
                    .submitLabel(.next)
                    .onSubmit { focused = .start }
                    .accessibilityLabel("文件名前缀")
            }
            LabeledContent("起始编号") {
                TextField("1", text: $rule.start)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .focused($focused, equals: .start)
                    .accessibilityLabel("起始编号")
            }
            Picker("编号位数", selection: $rule.digits) {
                ForEach(1...6, id: \.self) { n in
                    Text("\(n) 位").tag(n)
                }
            }
            .pickerStyle(.menu)
        } header: {
            Text("命名规则")
        } footer: {
            if let message = rule.error {
                Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.red)
            } else {
                Text("仅重命名副本。配对的 RAW 和 JPG 共用编号，自动跳过已用名称。")
            }
        }
    }

    @ViewBuilder private var filePreview: some View {
        if let error {
            if activeRule?.error == nil {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        } else if ready {
            Section {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.frame.relative)
                            .font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(2).truncationMode(.middle)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "arrow.turn.down.right")
                                .font(.footnote.weight(.semibold)).foregroundStyle(.tint)
                                .accessibilityHidden(true)
                            Text(item.name).font(.body.monospacedDigit().weight(.medium))
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 3)
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("文件名预览 · \(items.count) 个文件")
            }
        } else {
            ProgressView("正在检查文件名…").frame(maxWidth: .infinity)
        }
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

// Use the system's concentric sheet and form corners on iOS 26.
private struct CopySheetCorners: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
        } else {
            content.presentationCornerRadius(32)
        }
    }
}
