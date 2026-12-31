import SwiftUI

struct CopyRequest: Identifiable {
    let id = UUID()
    enum Destination {
        case folder(FolderAccess, source: URL)
        case lightroom
    }
    let destination: Destination
    let selection: [Frame]
    let catalog: Catalog

    var isLightroom: Bool {
        if case .lightroom = destination { return true }
        return false
    }
}

private struct PlanKey: Equatable {
    let rule: NamingRule?
    let format: ShareFormat?
}

private struct DirectorySnapshot {
    let groups: [[Frame]]
    let occupied: Set<String>
}

struct CopyOptions: View {
    let request: CopyRequest
    var onCopy: (([NamedPhoto], FolderAccess) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State var rename = false
    private enum Field { case prefix, start }
    @FocusState private var focused: Field?
    @State private var rule = NamingRule()
    @State private var directory: DirectorySnapshot?
    @State private var items = [NamedPhoto]()
    @State private var error: String?
    @State private var planned: PlanKey?
    @State private var format: ShareFormat?
    @State private var batch: ShareBatch?
    @State private var preparation: Task<Void, Never>?
    @State private var copied = 0
    @State private var shareError: String?
    private var working: Bool { preparation != nil || batch != nil }
    private var selectedFormat: ShareFormat {
        format ?? (request.selection.contains(where: { $0.raw }) ? .raw : .jpeg)
    }
    private var key: PlanKey {
        PlanKey(rule: activeRule, format: request.isLightroom ? selectedFormat : nil)
    }
    private var actionTitle: String { request.isLightroom ? "分享" : "开始拷贝" }
    private var activeRule: NamingRule? { rename ? rule : nil }
    private var ready: Bool {
        !items.isEmpty && planned == key && error == nil && !working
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
            .navigationTitle(request.isLightroom ? "导入 Lightroom" : "拷贝选项")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(working)
            .overlay {
                if preparation != nil {
                    VStack(spacing: 14) {
                        Text("正在准备原片").font(.headline)
                        ProgressView(value: Double(copied), total: Double(items.count))
                        Text("\(copied) / \(items.count)").monospacedDigit()
                        Button("停止") { preparation?.cancel() }
                    }
                    .padding(24).frame(maxWidth: 300)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly).disabled(working)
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
        .interactiveDismissDisabled(working)
        .background {
            if let batch {
                SharePresenter(batch: batch) { completed, failure in
                    self.batch = nil
                    if let failure {
                        shareError = failure.localizedDescription
                    } else if completed {
                        dismiss()
                    }
                }
            }
        }
        .alert("无法分享", isPresented: Binding(get: { shareError != nil },
                                            set: { if !$0 { shareError = nil } })) {
            Button("好") { shareError = nil }
        } message: { Text(shareError ?? "") }
        .task(id: key) { await preview(key) }
        .onDisappear { preparation?.cancel() }
    }

    @ViewBuilder private var copyButton: some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            Button(actionTitle, action: startCopy)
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
        Button(actionTitle, action: startCopy)
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
    }

    private func startCopy() {
        guard ready else { return }
        focused = nil
        switch request.destination {
        case .folder(let folder, _):
            onCopy?(items, folder)
            dismiss()
        case .lightroom:
            let files = items
            copied = 0
            preparation = Task { @MainActor in
                defer { preparation = nil }
                do {
                    let prepared = try await ShareBatch.prepare(files) { count in
                        await MainActor.run { copied = count }
                    }
                    try Task.checkCancellation()
                    batch = prepared
                } catch is CancellationError {
                    // The user can adjust the selection and retry.
                } catch {
                    shareError = error.localizedDescription
                }
            }
        }
    }

    private var destination: some View {
        Section {
            switch request.destination {
            case .folder(let folder, _):
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("存到文件夹").font(.subheadline).foregroundStyle(.secondary)
                        Text(folder.url.lastPathComponent).font(.headline)
                            .lineLimit(2).truncationMode(.middle)
                    }
                } icon: {
                    Image(systemName: "folder.fill").foregroundStyle(.tint)
                }
            case .lightroom:
                Picker("发送格式", selection: Binding(get: { selectedFormat }, set: { format = $0 })) {
                    ForEach(ShareFormat.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }.pickerStyle(.segmented)
            }
            Toggle(isOn: $rename) {
                Label("批量重命名", systemImage: "pencil.line")
            }
        } footer: {
            if request.isLightroom {
                Text("点「分享」后选择 Lightroom。原片会临时复制到本机，无需导入系统相册。")
            } else if !rename {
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
            } else if request.isLightroom {
                Text("仅重命名发送的副本。同组 RAW 和 JPG 共用编号。")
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
        } else if planned == key && items.isEmpty {
            Label("所选照片中没有这个格式，请切换发送格式。", systemImage: "info.circle")
        } else if planned == key {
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
                Text("文件名预览 · \(items.count) 个文件 · \(ByteCountFormatter.string(fromByteCount: items.reduce(0) { $0 + $1.frame.bytes }, countStyle: .file))")
            }
        } else {
            ProgressView("正在检查文件名…").frame(maxWidth: .infinity)
        }
    }

    @MainActor private func preview(_ plan: PlanKey) async {
        let naming = plan.rule
        planned = nil
        items = []
        error = naming?.error
        guard error == nil else { return }
        do {
            if directory == nil {
                let request = request
                let snapshot = try await Task.detached(priority: .userInitiated) {
                    let existing: Set<String>
                    switch request.destination {
                    case .folder(let folder, let source):
                        existing = try FilePlan.existing(in: folder.url, source: source)
                    case .lightroom:
                        existing = []
                    }
                    return DirectorySnapshot(groups: FilePlan.groups(request.selection, catalog: request.catalog),
                                             occupied: existing)
                }.value
                try Task.checkCancellation()
                directory = snapshot
            }
            guard let directory else { return }
            let job = Task.detached(priority: .userInitiated) {
                let filtered = plan.format?.groups(from: directory.groups) ?? directory.groups
                return try FilePlan.make(groups: filtered, occupied: directory.occupied, rule: naming)
            }
            let result = try await withTaskCancellationHandler(operation: { try await job.value },
                                                                onCancel: { job.cancel() })
            try Task.checkCancellation()
            planned = plan
            items = result
            #if SHARE_PREVIEW
            // Simulator-only host captures the options and the actual system share sheet.
            let scratch = FileManager.default.temporaryDirectory
            try Data().write(to: scratch.appendingPathComponent("options-ready"))
            while !FileManager.default.fileExists(atPath: scratch.appendingPathComponent("start-test").path) {
                try await Task.sleep(for: .milliseconds(250))
            }
            startCopy()
            #endif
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
