import SwiftUI
import UniformTypeIdentifiers
import UIKit

@main
struct StarCardApp: App {
    var body: some Scene {
        WindowGroup { CardView() }
    }
}

private let amber = Color.orange
private let panel = Color(uiColor: .secondarySystemGroupedBackground)

struct PreviewImage: View {
    let url: URL
    let pixels: Int
    @State private var thumbnail: UIImage?
    @State private var finished = false

    var body: some View {
        ZStack {
            Color(uiColor: .tertiarySystemFill)
            if let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFit()
            } else if finished {
                Label("无预览", systemImage: "photo").foregroundStyle(.secondary)
            } else { ProgressView() }
        }
        .task(id: url) {
            finished = false
            thumbnail = nil
            let source = url, size = pixels
            let job = Task.detached(priority: .utility) {
                if Task.isCancelled { return nil as UIImage? }
                return autoreleasepool { Thumbnails.load(source, pixels: size) }
            }
            let result = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
            if !Task.isCancelled { thumbnail = result; finished = true }
        }
    }
}

struct PhotoTile: View {
    let frame: Frame
    let pairText: String?
    let merged: Bool
    let rawPartner: Frame?
    let saving: Bool
    let selected: Bool
    let saved: Bool
    let toggle: () -> Void
    let preview: () -> Void
    let rate: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                Button(action: preview) {
                    Color.clear.aspectRatio(1.5, contentMode: .fit)
                        .overlay { PreviewImage(url: frame.url, pixels: 480) }
                        .contentShape(Rectangle())
                }.accessibilityLabel("全屏预览 " + frame.relative)
                Button(action: toggle) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title2).foregroundStyle(selected ? amber : Color.white)
                        .background(.black.opacity(0.4), in: Circle()).frame(width: 46,height: 46)
                        .contentShape(Rectangle())
                }.accessibilityLabel((selected ? "取消选择 " : "选择 ") + frame.relative)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(merged ? (rawPartner?.format ?? "RAW") + " + JPG" : frame.format).font(.caption.bold())
                    if rawPartner?.hasRatingSlot == false {
                        Image(systemName: "lock").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel("RAW 无可写星级字段")
                    }
                    Spacer()
                    if saved { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    if pairText != nil { Image(systemName: "link").foregroundStyle(.secondary) }
                }
                Text(merged ? frame.url.deletingPathExtension().lastPathComponent : frame.url.lastPathComponent).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                Text(pairText ?? (frame.stars > 0 ? frame.source : frame.ratingText))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
            }.padding(.horizontal,12).padding(.top,9).contentShape(Rectangle()).onTapGesture(perform: toggle)
            RatingRow(score: frame.stars, rate: rate)
                .disabled(saving || frame.stars == -3).padding(.horizontal,6).padding(.bottom,4)
        }
        .buttonStyle(.plain)
        .background(panel)
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .overlay {
            RoundedRectangle(cornerRadius: 15).strokeBorder(selected ? amber : Color(uiColor: .separator), lineWidth: selected ? 2 : 1)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    @ViewBuilder func floatingBar() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: .rect(cornerRadius: 24))
        } else {
            self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        }
        #else
        self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        #endif
    }
}

struct RatingRow: View {
    let score: Int
    let rate: (Int) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { n in
                Button { rate(n) } label: {
                    Image(systemName: n <= score ? "star.fill" : "star")
                        .foregroundStyle(n <= score ? amber : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 42).contentShape(Rectangle())
                }.accessibilityLabel("设为 \(n) 星")
            }
            Button { rate(0) } label: {
                Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 42).contentShape(Rectangle())
            }.accessibilityLabel("清除星级")
        }.buttonStyle(.plain)
    }
}

@MainActor
struct CardView: View {
    @StateObject private var model = Session()
    @StateObject private var places = Locations()
    @State private var picker = false
    @State private var isExport = false
    @State private var copyRequest: CopyRequest?
    @State private var pendingCopy: (() -> Void)?
    @State private var replaceID: UUID?
    @State private var confirm = false
    @State private var preview: PreviewSet?
    @State private var help = false
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @State private var visibility: NavigationSplitViewVisibility = .all
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var compact: Bool { sizeClass == .compact }
    private var locked: Bool { model.busy }

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility, preferredCompactColumn: $compactColumn) {
            sidebar
        } detail: {
            detail
                .navigationTitle(model.root?.url.lastPathComponent ?? "星选")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { tools }
        }
        .navigationSplitViewStyle(.balanced)
        .task { places.refresh() }
        .fileImporter(isPresented: $picker, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                if isExport {
                    if let root = model.root {
                        copyRequest = CopyRequest(destination: .folder(FolderAccess(url), source: root.url),
                                                  selection: model.selected, catalog: model.catalog)
                    }
                }
                else {
                    places.add(url, replacing: replaceID)
                    let dcim = url.appendingPathComponent("DCIM", isDirectory: true)
                    if (try? dcim.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])).map({ $0.isDirectory == true && $0.isSymbolicLink != true }) == true {
                        model.recursive = true
                        browse(dcim)
                    } else {
                        model.recursive = url.lastPathComponent.uppercased() == "DCIM"
                        browse(url)
                    }
                    if let msg = places.message { model.notice = msg; places.message = nil }
                }
            case .failure(let error): model.notice = error.localizedDescription
            }
        }
        .alert("提示", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("好") { model.notice = nil }
        } message: { Text(model.notice ?? "") }
        .alert("添加 \(model.newSelections.count) 个文件到「照片」？", isPresented: $confirm) {
            Button("取消", role: .cancel) {}
            Button("添加原片") { model.importPhotos() }
        } message: { Text("RAW 和 JPG 分开导入。本次打开期间已成功导入的路径会跳过，不检查系统图库。") }
        .fullScreenCover(item: $preview) { set in Viewer(model: model, pages: set, close: { preview = nil }).ignoresSafeArea() }
        .sheet(isPresented: $model.showLog) { ReportView(model: model) }
        .sheet(item: $copyRequest, onDismiss: {
            let start = pendingCopy
            pendingCopy = nil
            start?()
        }) { request in
            CopyOptions(request: request) { items, folder in
                pendingCopy = { model.transfer(items, destination: folder) }
            }
        }
        .sheet(isPresented: $help) { instructions }
        .onChange(of: model.merge) { _, _ in model.chosen.removeAll() }
        .onChange(of: model.kind) { _, _ in model.chosen.removeAll() }
        .onChange(of: model.embeddedOnly) { _, _ in model.chosen.removeAll() }
    }

    func choose(_ export: Bool = false, replacing id: UUID? = nil) {
        isExport = export
        replaceID = id
        picker = true
    }
    func browse(_ url: URL) {
        guard !locked else { return }
        compactColumn = .detail
        model.open(url)
    }
    func toggle(_ frame: Frame) {
        if !model.chosen.insert(frame.id).inserted { model.chosen.remove(frame.id) }
    }
    private var mergeButton: some View {
        Button { model.merge.toggle() } label: {
            Label("合并 RAW 和 JPG",systemImage: model.merge ? "square.stack.3d.up.fill" : "square.stack.3d.up")
        }
        .disabled(locked || model.kind != .all)
        .accessibilityValue(model.merge ? "开" : "关")
    }
    private var syncButton: some View {
        Button { model.synchronize(model.syncIDs) } label: {
            Label(model.chosen.isEmpty ? "同步当前结果的星级" : "同步所选星级", systemImage: "arrow.up.arrow.down")
        }.disabled(!model.canSync)
    }
    private var ruleMenu: some View {
        Menu {
            Section("同步规则") {
                Picker("同步规则", selection: $model.rule) {
                    ForEach(SyncRule.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.inline).disabled(locked)
            }
            Section {
                Button("添加位置", systemImage: "folder.badge.plus") { choose() }.disabled(locked)
                if let root = model.root {
                    Button("重新扫描", systemImage: "arrow.clockwise") { browse(root.url) }.disabled(locked)
                    Button("关闭目录", systemImage: "xmark") { model.clear() }.disabled(locked)
                }
                Toggle("仅内嵌来源", isOn: $model.embeddedOnly)
                if model.log != nil { Button("任务记录") { model.showLog = true }.disabled(locked) }
            }
        } label: { Label("同步规则与更多操作", systemImage: "ellipsis") }
    }
    @ToolbarContentBuilder var tools: some ToolbarContent {
        if model.root != nil {
            ToolbarItem(placement: .topBarTrailing) { mergeButton.labelStyle(.iconOnly) }
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            #endif
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if model.root != nil { syncButton.labelStyle(.iconOnly) }
            ruleMenu.labelStyle(.iconOnly)
        }
    }

    var sidebar: some View {
        List {
            Section {
                Button { choose() } label: { Label("添加位置", systemImage: "folder.badge.plus") }.disabled(locked)
                ForEach(places.entries) { place in
                    Group {
                        if let url = places.access[place.id]?.url {
                            FolderBranch(folder: url, label: place.name, isRoot: true, current: model.root?.url, select: browse)
                                .id(places.refreshID.uuidString + place.id.uuidString)
                        } else {
                            Button { choose(replacing: place.id) } label: {
                                Label(place.name + " · 重新授权", systemImage: "externaldrive.badge.exclamationmark")
                            }
                        }
                    }
                    .contextMenu {
                        Button("重新授权") { choose(replacing: place.id) }
                        Button("移除位置", role: .destructive) {
                            model.clear()
                            places.forget(place.id)
                        }
                    }.disabled(locked)
                }
            } header: { Text("位置") } footer: {
                Text("点箭头展开，点名称浏览。长按可移除授权记录。")
            }
            Section {
                Toggle("包含子文件夹", isOn: Binding(get: { model.recursive }, set: { enabled in
                    model.recursive = enabled
                    if let url = model.root?.url { browse(url) }
                })).disabled(locked)
                Toggle("合并 RAW 和 JPG", isOn: $model.merge).disabled(locked)
                Button {
                    model.synchronize(model.syncIDs)
                    compactColumn = .detail
                } label: {
                    Label("一键同步星级", systemImage: "arrow.up.arrow.down")
                }.disabled(!model.canSync)
            } header: { Text("浏览") } footer: {
                if model.root != nil {
                    let scope = model.chosen.isEmpty ? "当前筛选" : "已选照片"
                    Text(scope + " · " + model.rule.rawValue)
                }
            }
        }.listStyle(.sidebar).navigationTitle("星选")
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    Button { help = true } label: {
                        Label("使用帮助", systemImage: "questionmark.circle").font(.callout.weight(.medium))
                            .padding(.horizontal,16).padding(.vertical,12).floatingBar()
                    }
                    Spacer()
                }.padding(.horizontal,16).padding(.vertical,10)
            }
            .toolbar {
                Button { places.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("重新连接位置").disabled(locked)
            }
    }

    @ViewBuilder var detail: some View {
        if let p = model.progress { working(p) }
        else if model.root == nil {
            ContentUnavailableView {
                Label("从存储卡选片", systemImage: "sdcard")
            } description: {
                Text("第一次连接，在「文件」里授权 SD 卡根目录或 DCIM。\n之后从侧栏展开文件夹，选择要浏览的位置。")
            } actions: {
                Button("添加位置") { choose() }.buttonStyle(.borderedProminent).controlSize(.large)
            }
        } else { gallery }
    }
    func working(_ p: WorkProgress) -> some View {
        VStack(spacing: 18) {
            Spacer()
            Text(model.cancelling ? "正在停止…" : p.title).font(.title3.bold()).lineLimit(2)
            if p.total > 0 {
                ProgressView(value: Double(p.done), total: Double(p.total))
                Text("\(p.done) / \(p.total)").monospacedDigit()
            } else {
                ProgressView()
                if p.done > 0 { Text("已找到 \(p.done) 个文件") }
            }
            Text("请保持前台运行，暂时不要拔出读卡器。").foregroundStyle(.secondary)
            Button("停止") { model.stop() }.buttonStyle(.bordered).disabled(model.cancelling)
            Spacer()
        }.padding(22).frame(maxWidth: 480, maxHeight: .infinity)
    }

    func chip(_ label: String, active: Bool, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(label).font(.subheadline.weight(.medium)).monospacedDigit()
                .padding(.horizontal, 13).frame(minHeight: 38)
                .foregroundStyle(active ? Color.white : Color.primary)
                .background(active ? Color.accentColor : Color(uiColor: .tertiarySystemFill), in: Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    var filters: some View {
        VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        chip("全部", active: model.levels.isEmpty) {
                            model.levels = []; model.chosen.removeAll()
                        }
                        ForEach([1,2,3,4,5,0,-1,-3], id: \.self) { n in
                            let title = n > 0 ? "\(n) ★" : n == 0 ? "未评级" : n == -1 ? "已拒绝" : "异常"
                            chip(title + "  \(model.counts[n] ?? 0)", active: model.levels.contains(n)) {
                                model.switchLevel(n)
                            }
                        }
                    }
                }
                HStack {
                    Text("匹配 \(model.shown.count) / \(model.rows.count)").font(.subheadline.monospacedDigit())
                    Spacer()
                    Picker("格式", selection: $model.kind) {
                        ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).frame(maxWidth: 252)
                }
            if model.kind == .raw && model.rawFormats.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        chip("全部 RAW", active: model.rawFormat.isEmpty) {
                            model.chosen.removeAll()
                            model.rawFormat = ""
                        }
                        ForEach(model.rawFormats, id: \.self) { ext in
                            chip(ext, active: model.rawFormat == ext) {
                                model.chosen.removeAll()
                                model.rawFormat = ext
                            }
                        }
                    }
                }
            }
            if !model.saveStatus.isEmpty {
                SaveBanner(model: model) { model.showLog = true }
            }
        }.padding(.horizontal,16).padding(.vertical,8)
    }

    var gallery: some View {
        let files = model.shown
        return VStack(spacing: 0) {
            filters
            HStack {
                Text("已选 \(model.chosen.count)").font(.subheadline.weight(.medium))
                Spacer()
                if !model.chosen.isEmpty {
                    Menu("批量改星") {
                        ForEach(1...5, id: \.self) { n in
                            Button("\(n) 星") { model.rate(model.chosen,n) }
                        }
                        Button("清除星级") { model.rate(model.chosen,0) }
                    }
                    .disabled(model.busy)
                    Button("取消选择") { model.chosen.removeAll() }
                }
                Button("全选") { model.chosen = Set(files.map(\.id)) }.disabled(files.isEmpty)
            }.padding(.horizontal,18).padding(.vertical,8)
            ScrollView {
                if files.isEmpty {
                    ContentUnavailableView("没有匹配的照片", systemImage: "photo.on.rectangle",
                        description: Text("点「全部」清除星级筛选，或在侧边栏打开「包含子文件夹」。"))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 158 : 218), spacing: 14)], spacing: 14) {
                        ForEach(files) { frame in
                            let paired = model.catalog.peer[frame.id] != nil
                            PhotoTile(frame: frame, pairText: paired ? model.catalog.summary(frame) : nil,
                                merged: paired && model.merged,
                                rawPartner: frame.raw ? frame : model.catalog.mate(frame), saving: model.saving,
                                selected: model.chosen.contains(frame.id),
                                saved: model.exportMembers(frame).allSatisfy { model.saved.contains($0.id) },
                                toggle: { toggle(frame) },
                                preview: { preview = PreviewSet(items: files.map(\.id), initial: frame.id, merged: model.merged) },
                                rate: { n in model.rate([frame.id],n) })
                        }
                    }.padding(.horizontal,16).padding(.vertical,10)
                }
            }
            .safeAreaInset(edge: .bottom) { actionBar }
        }.background(Color(uiColor: .systemGroupedBackground))
    }

    var actionBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                Text(ByteCountFormatter.string(fromByteCount: model.selected.reduce(Int64(0)) { $0+$1.bytes }, countStyle: .file))
                    .monospacedDigit().foregroundStyle(.secondary)
                exportButtons
            }.fixedSize()
            HStack(spacing: 14) { exportButtons }.fixedSize()
            HStack(spacing: 14) { exportButtons }.labelStyle(.titleOnly).fixedSize()
            HStack(spacing: 18) { exportButtons }.labelStyle(.iconOnly)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal,16).padding(.vertical,8).floatingBar().padding(10)
        .disabled(model.busy)
    }
    @ViewBuilder private var exportButtons: some View {
        Button { choose(true) } label: {
            Label("存到文件夹", systemImage: "folder").frame(minWidth: 44, minHeight: 44)
        }.disabled(model.chosen.isEmpty)
        Button {
            copyRequest = CopyRequest(destination: .lightroom, selection: model.selected, catalog: model.catalog)
        } label: {
            Label("导入 Lr", systemImage: "square.and.arrow.up").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("导入 Lightroom")
        .disabled(model.chosen.isEmpty)
        Button { confirm = true } label: {
            Label("导入照片", systemImage: "photo.badge.plus")
        }
        .controlSize(.large).buttonStyle(.borderedProminent).disabled(model.newSelections.isEmpty)
    }
    var instructions: some View {
        NavigationStack {
            List {
                Section("选择位置") {
                    Text("首次用「添加位置」选择卡根目录或 DCIM。箭头展开目录，点名称查看照片。重插卡后点刷新，若授权失效，长按位置重新授权。")
                }
                Section("合并与导入") {
                    Text("默认将同一目录、同一主文件名的一份 RAW 和一份 JPG 合并，优先用 JPG 预览。重名不明确时分开显示。合并后按较高星级筛选，卡片列出两份原片实际星级。")
                    Text("点图全屏预览，点左上角勾选。合并选中会导入两份文件。选择 RAW 或 JPG 筛选可单独导入该格式。顶部星级可多选。")
                }
                Section("拷贝与批量重命名") {
                    Text("勾选照片，点「存到文件夹」并选择目标位置。文件直接存入所选目录，不复制原路径。可开启「批量重命名」预览编号，确认后只改副本名。同组 RAW 和 JPG 共用编号，已有文件不会被覆盖。")
                }
                Section("导入 Lightroom") {
                    Text("勾选后点「导入 Lr」，或在全屏预览的「…」中选择「导入 Lightroom」。选择发送格式，需要时开启批量重命名。核对文件名后点「分享」，再选 Lightroom。")
                    Text("发送使用本机临时副本，不改原片。请预留足够空间，准备期间不要拔卡。是否导入成功请在 Lightroom 中核对。若未显示 Lightroom，可尝试减少张数，或先存到文件夹再从 Lightroom 导入。")
                }
                Section("RAW 格式") {
                    Text("佳能 CR2、CR3 · 尼康 NEF、NRW · 索尼 ARW、SR2、SRF · 松下 RW2 · 徕卡 RWL · 富士 RAF · 奥林巴斯和 OM SYSTEM ORF · 宾得 PEF · 三星 SRW · 哈苏 3FR、FFF · 通用 DNG")
                    Text("选择 RAW 后，若目录中有多种 RAW，可按扩展名筛选。混有同名 DNG、其他 RAW 和 JPG 时会分开显示。")
                    Text("系统预览不可用时会尝试内嵌 JPEG。不同机型的解码和「照片」导入能力取决于 iPadOS，也可选择存到文件夹。")
                    Text("锁形图标表示 RAW 缺少可安全改写的星级位置。仍可查看、筛选和复制。需要改动该 RAW 时会跳过整个配对。已有旁车只用于显示，不会创建或修改旁车。")
                }
                Section("直接改星") {
                    Text("星星和清除键直接修改当前来源里的原文件，不会另存备份。即使只显示一种格式，改星仍同步修改同名配对文件。保存完成前不要拔卡。")
                    Text("全屏左右拖动滚动翻页，双击或双指缩放，单击隐藏控件。放大时拖动平移，缩回后可继续翻页。点左上角叉号退出。改星后本次全屏顺序不变。")
                }
                Section("全屏键盘操作") {
                    Text("← 和 → 翻页，也可以按 A 和 D。1 至 5 直接改星，0 清除星级，Esc 退出。评分作用于按键时的照片并直接保存。")
                }
                Section("同步已有星级") {
                    Text("点击右上角上下双箭头或侧边栏「一键同步星级」。同步规则在双箭头右侧的「…」里。全屏的同步按钮只处理当前配对。")
                    Text("有勾选时同步所选组，否则同步当前筛选结果中的配对。默认取两份内嵌评分中较高的值；也可以指定 RAW 或 JPG 为准。明确的 0 星会清除另一份评分，缺失字段不会用来清除。")
                    Text("只读、已拒绝、解析异常或无法安全改星的文件会阻止整组开始保存。两个文件依次写入，异常中断可能只完成一份。点提示看记录，重新扫描核对。")
                }
            }.navigationTitle("使用帮助").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { help = false } }
        }
    }
}

struct SaveBanner: View {
    @ObservedObject var model: Session
    let details: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            if model.saving { ProgressView().controlSize(.small) }
            else { Image(systemName: model.saveError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(model.saveError ? Color.orange : Color.green) }
            Text(model.saveStatus).font(.caption).lineLimit(2)
            if model.saveError { Button("详情", action: details).font(.caption.bold()) }
        }.frame(maxWidth: .infinity, alignment: .center)
    }
}

struct ReportView: View {
    @ObservedObject var model: Session
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Text(model.log?.title ?? "").font(.title2.bold())
                    Text((model.log?.lines ?? []).joined(separator: "\n")).textSelection(.enabled)
                }.padding().frame(maxWidth: .infinity, alignment: .leading)
            }.navigationTitle("任务记录").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { dismiss() } }
        }
    }
}
