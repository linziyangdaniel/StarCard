import SwiftUI
import UIKit
import GameController

@MainActor
struct Viewer: UIViewControllerRepresentable {
    @ObservedObject var model: Session
    let pages: PreviewSet
    let close: () -> Void
    func makeUIViewController(context: Context) -> PhotoController {
        PhotoController(model: model, pages: pages, close: close)
    }
    func updateUIViewController(_ controller: PhotoController, context: Context) {
        controller.refresh()
    }
    static func dismantleUIViewController(_ controller: PhotoController, coordinator: ()) {
        controller.stop()
    }
}

@MainActor
private final class GlassPlate: UIView {
    private let material: UIVisualEffectView
    init() {
        let effect: UIVisualEffect
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            effect = UIGlassEffect(style: .regular)
        } else {
            effect = UIBlurEffect(style: .systemMaterial)
        }
        #else
        effect = UIBlurEffect(style: .systemMaterial)
        #endif
        material = UIVisualEffectView(effect: effect)
        super.init(frame: .zero)
        // The material is purely decorative. Its sibling buttons receive events.
        material.isUserInteractionEnabled = false
        material.clipsToBounds = true
        material.layer.cornerCurve = .continuous
        addSubview(material)
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view only") }
    override func layoutSubviews() {
        super.layoutSubviews()
        material.frame = bounds
        material.layer.cornerRadius = min(26,bounds.height/2)
    }
}

// Use a real view in the presented hierarchy as the keyboard target.
// Its next responder is PhotoController, which owns the key commands.
@MainActor
private final class PhotoSurface: UIView {
    override var canBecomeFirstResponder: Bool { true }
}

@MainActor
final class PhotoController: UIViewController, UIScrollViewDelegate {
    private let model: Session
    private let pages: PreviewSet
    private let close: () -> Void
    private var cursor: Paging
    private let pager = UIScrollView()
    private var cells: [Int: PhotoPage] = [:]
    private var size = CGSize.zero
    private var alternate = false
    private var chrome = true
    private var mountedCenter: Int?
    private var programmatic = false
    private var positioning = false
    private var closed = false
    private var visible = false
    private let arrowButtons = ArrowButtons()
    private var arrowGate = ArrowGate()
    private var cue = ""
    private var cueReset: Task<Void,Never>?
    private var priorRule: SyncRule?
    private let exitPlate = GlassPlate()
    private let titlePlate = GlassPlate()
    private let variantPlate = GlassPlate()
    private let syncPlate = GlassPlate()
    private let dock = GlassPlate()
    private let name = UILabel()
    private let count = UILabel()
    private let summary = UILabel()
    private let done = UIButton(type: .system)
    private let variant = UIButton(type: .system)
    private let sync = UIButton(type: .system)
    private let menu = UIButton(type: .system)
    private let previousButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let stars = (0..<6).map { _ in UIButton(type: .system) }
    private let status = UIButton(type: .system)
    private let symbol = UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)

    init(model: Session, pages: PreviewSet, close: @escaping () -> Void) {
        self.model = model
        self.pages = pages
        self.close = close
        self.cursor = Paging(count: pages.items.count, initial: pages.items.firstIndex(of: pages.initial) ?? 0)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view only") }
    override func loadView() { view = PhotoSurface() }
    override var prefersStatusBarHidden: Bool { true }
    override var canBecomeFirstResponder: Bool { !closed }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        visible = true
        resumeInput()
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        visible = false
        pauseInput()
    }
    // UIKit has already routed local events to this responder chain.
    // Only the process-wide GCKeyboard callback needs a key-window/scene check.
    private var acceptsKeys: Bool {
        visible && !closed && viewIfLoaded?.window != nil &&
        presentedViewController == nil && !menu.isHighlighted
    }
    private var ownsHardwareInput: Bool {
        guard acceptsKeys, let window = viewIfLoaded?.window else { return false }
        return window.isKeyWindow && window.windowScene?.activationState == .foregroundActive
    }
    private func focusPhoto() {
        guard acceptsKeys, !view.isFirstResponder, !isFirstResponder else { return }
        if !view.becomeFirstResponder() { _ = becomeFirstResponder() }
    }
    private func resumeInput() {
        guard acceptsKeys else { return }
        focusPhoto()
        if ownsHardwareInput {
            arrowButtons.attach { [weak self] delta in
                guard let self, self.ownsHardwareInput else { return }
                self.keyboardStep(delta, from: .hardware)
            }
        } else {
            arrowButtons.detach()
        }
        DispatchQueue.main.async { [weak self] in self?.focusPhoto() }
    }
    private func pauseInput() {
        arrowButtons.detach()
        if viewIfLoaded?.isFirstResponder == true { viewIfLoaded?.resignFirstResponder() }
        if isFirstResponder { resignFirstResponder() }
    }
    @objc private func inputChanged(_ note: Notification) {
        if let window = note.object as? UIWindow, window !== viewIfLoaded?.window { return }
        if let scene = note.object as? UIScene, scene !== viewIfLoaded?.window?.windowScene { return }
        if note.name == UIWindow.didResignKeyNotification || note.name == UIScene.willDeactivateNotification {
            pauseInput()
        } else {
            DispatchQueue.main.async { [weak self] in self?.resumeInput() }
        }
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let events: [Notification.Name] = [UIWindow.didBecomeKeyNotification, UIWindow.didResignKeyNotification,
            UIScene.didActivateNotification, UIScene.willDeactivateNotification,
            .GCKeyboardDidConnect, .GCKeyboardDidDisconnect]
        for event in events {
            NotificationCenter.default.addObserver(self, selector: #selector(inputChanged(_:)), name: event, object: nil)
        }
        pager.delegate = self
        pager.allowsKeyboardScrolling = false
        pager.contentInsetAdjustmentBehavior = .never
        pager.isPagingEnabled = true
        pager.isDirectionalLockEnabled = true
        pager.showsHorizontalScrollIndicator = false
        pager.showsVerticalScrollIndicator = false
        pager.scrollsToTop = false
        pager.panGestureRecognizer.maximumNumberOfTouches = 1
        view.addSubview(pager)
        // Controls are real siblings ABOVE the pager, never children of a gesture surface.
        for item in [exitPlate,titlePlate,variantPlate,syncPlate,dock] { view.addSubview(item) }
        install(done, in: exitPlate, image: "xmark", label: "关闭预览", action: #selector(exitViewer))
        install(previousButton, in: dock, image: "chevron.left", label: "上一张", action: #selector(goBack))
        install(nextButton, in: dock, image: "chevron.right", label: "下一张", action: #selector(goForward))
        install(sync, in: syncPlate, image: "arrow.up.arrow.down", label: "同步当前照片的星级", action: #selector(syncPair))
        install(menu, in: syncPlate, image: "ellipsis", label: "同步规则和导入 Lightroom", action: nil)
        menu.showsMenuAsPrimaryAction = true
        install(variant, in: variantPlate, image: nil, label: "切换 RAW 和 JPG", action: #selector(changeVariant))
        variant.titleLabel?.font = .systemFont(ofSize: 14,weight: .semibold)
        for (i,button) in stars.enumerated() {
            let n = (i+1)%6
            button.tag = n
            install(button, in: dock, image: n == 0 ? "xmark.circle" : "star",
                    label: n == 0 ? "清除星级" : "设为 \(n) 星", action: #selector(rateTap(_:)))
        }
        name.font = .systemFont(ofSize: 16,weight: .semibold)
        name.lineBreakMode = .byTruncatingMiddle
        count.font = .monospacedDigitSystemFont(ofSize: 12,weight: .regular)
        summary.font = .monospacedDigitSystemFont(ofSize: 13,weight: .medium)
        for label in [name,count,summary] {
            label.textAlignment = .center
            label.textColor = .label
            label.isUserInteractionEnabled = false
            if label === summary { dock.addSubview(label) } else { titlePlate.addSubview(label) }
        }
        install(status, in: dock, image: nil, label: "保存状态", action: #selector(report))
        status.titleLabel?.font = .systemFont(ofSize: 12, weight: .medium)
        status.titleLabel?.adjustsFontSizeToFitWidth = true
        status.titleLabel?.minimumScaleFactor = 0.72
        refresh()
    }
    private func install(_ button: UIButton, in host: UIView, image: String?, label: String, action: Selector?) {
        if let image { button.setImage(UIImage(systemName: image, withConfiguration: symbol), for: .normal) }
        button.tintColor = .label
        button.accessibilityLabel = label
        if let action { button.addTarget(self, action: action, for: .touchUpInside) }
        host.addSubview(button)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        guard !closed, bounds.width > 0, bounds.height > 0 else { return }
        if size != bounds.size {
            positioning = true
            programmatic = false
            size = bounds.size
            pager.frame = bounds
            pager.contentSize = CGSize(width: size.width * CGFloat(cursor.count), height: size.height)
            pager.setContentOffset(CGPoint(x: CGFloat(cursor.index)*size.width,y: 0), animated: false)
            mount(around: cursor.index)
            positioning = false
        }
        layoutControls()
    }

    private func layoutControls() {
        let safe = view.safeAreaInsets
        let left = safe.left+16
        let right = size.width-safe.right-16
        let width = max(1,right-left)
        let middle = (left+right)/2
        // Leave room for the iPad window controls and the Swift Playground overlay.
        let top = max(48,safe.top+24)
        let h: CGFloat = 48
        exitPlate.frame = CGRect(x: left, y: top, width: h, height: h)
        done.frame = exitPlate.bounds
        syncPlate.frame = CGRect(x: right-100, y: top, width: 100,height: h)
        sync.frame = CGRect(x: 0,y: 0,width: 50,height: h)
        menu.frame = CGRect(x: 50,y: 0,width: 50,height: h)
        variantPlate.frame = CGRect(x: right-180,y: top,width: 70,height: h)
        variant.frame = variantPlate.bounds
        let reserve: CGFloat = variantPlate.isHidden ? 112 : 192
        let stacked = width - 2*reserve < 174 && size.height > 420
        let small = width - 2*reserve < 174 && !stacked
        let tw = stacked ? min(width,300) : small ? max(0,width-reserve-58) : min(370,width-2*reserve)
        titlePlate.frame = CGRect(x: small ? left+58 : middle-tw/2, y: stacked ? top+h+8 : top, width: tw,height: h)
        name.frame = CGRect(x: 10,y: 4,width: max(0,tw-20),height: 22)
        count.frame = CGRect(x: 4,y: 25,width: max(0,tw-8),height: 19)
        count.adjustsFontSizeToFitWidth = true
        count.minimumScaleFactor = 0.75
        let dw = min(524,width)
        let dh: CGFloat = model.saveStatus.isEmpty ? 82 : 110
        let bottom = size.height-max(28,safe.bottom+14)
        dock.frame = CGRect(x: middle-dw/2, y: bottom-dh, width: dw,height: dh)
        summary.frame = CGRect(x: 6,y: 5,width: dw-12,height: 21)
        let step = dw / 8
        previousButton.frame = CGRect(x: 0,y: 26,width: step,height: 51)
        nextButton.frame = CGRect(x: dw-step,y: 26,width: step,height: 51)
        for (i,star) in stars.enumerated() {
            star.frame = CGRect(x: CGFloat(i+1)*step,y: 26,width: step,height: 51)
        }
        status.frame = CGRect(x: 8,y: 77,width: dw-16,height: 30)
    }

    private var active: Frame? {
        guard pages.items.indices.contains(cursor.index) else { return nil }
        return model.catalog.index[pages.items[cursor.index]]
    }
    private func source(_ i: Int) -> URL {
        let url = pages.items[i]
        if i == cursor.index && alternate { return model.catalog.peer[url] ?? url }
        return url
    }
    private func mount(around center: Int) {
        guard size.width > 0, cursor.count > 0 else { return }
        mountedCenter = center
        let start = max(center-1,0), end = min(cursor.count-1,center+1)
        for i in Array(cells.keys) where i < start || i > end || cells[i]?.source != source(i) {
            cells.removeValue(forKey: i)?.detach()
        }
        let pixels = min(4000,max(2048,Int(max(size.width,size.height) * view.traitCollection.displayScale * 1.25)))
        for i in [center,center-1,center+1] where i >= start && i <= end {
            if cells[i] == nil {
                let page = PhotoPage(source: source(i), pixels: pixels)
                page.toggle = { [weak self] in self?.toggleBars() }
                page.zoomChanged = { [weak self] zoomed in
                    guard let self, self.cursor.index == i else { return }
                    self.pager.panGestureRecognizer.isEnabled = !zoomed
                }
                pager.addSubview(page)
                cells[i] = page
            }
            cells[i]?.resize(to: CGRect(x: CGFloat(i)*size.width,y: 0,width: size.width,height: size.height))
        }
    }
    private func toggleBars() {
        focusPhoto()
        chrome.toggle()
        refresh()
    }
    func refresh() {
        guard isViewLoaded, !closed else { return }
        exitPlate.isHidden = !chrome
        guard let first = active else { return }
        if model.saveError { chrome = true; exitPlate.isHidden = false }
        let mate = model.catalog.mate(first)
        let shown = alternate ? (mate ?? first) : first
        let value = pages.merged ? max(first.stars, mate?.stars ?? -3) : shown.stars
        titlePlate.isHidden = !chrome && cue.isEmpty
        dock.isHidden = !chrome
        variantPlate.isHidden = !chrome || mate == nil
        syncPlate.isHidden = !chrome
        name.text = shown.url.lastPathComponent
        count.text = cue + "\(cursor.index+1) / \(cursor.count)"
        variant.setTitle(shown.raw ? "看 JPG" : "看 RAW", for: .normal)
        previousButton.isEnabled = cursor.previous
        nextButton.isEnabled = cursor.next
        sync.isEnabled = mate != nil && !model.busy
        menu.isEnabled = !model.busy
        if model.rule != priorRule {
            priorRule = model.rule
            let options = SyncRule.allCases.map { rule in
                UIAction(title: rule.rawValue, state: rule == model.rule ? .on : .off) { [weak self] _ in
                    self?.model.rule = rule
                    self?.refresh()
                }
            }
            let send = UIAction(title: "导入 Lightroom", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                self?.sendToLightroom()
            }
            let rules = UIMenu(title: "同步规则", options: .displayInline, children: options)
            menu.menu = UIMenu(children: [send, rules])
        }
        for star in stars {
            let n = star.tag
            let lit = n > 0 && n <= value
            star.setImage(UIImage(systemName: n == 0 ? "xmark.circle" : lit ? "star.fill" : "star",
                                  withConfiguration: symbol), for: .normal)
            star.tintColor = lit ? .systemOrange : .label
            star.isEnabled = model.progress == nil && first.stars != -3
        }
        summary.text = model.catalog.summary(first)
        status.isHidden = model.saveStatus.isEmpty
        status.setTitle(model.saveStatus + (model.saveError ? " · 详情" : ""), for: .normal)
        status.tintColor = model.saveError ? .systemOrange : .label
        status.isUserInteractionEnabled = model.saveError
        if size.width > 0 { layoutControls() }
    }
    private func go(_ delta: Int) {
        guard !closed, !pager.isDragging, size.width > 0 else { return }
        let old = cursor.index
        guard cursor.move(to: old+delta) else { return }
        alternate = false
        cells[old]?.reset()
        pager.panGestureRecognizer.isEnabled = true
        programmatic = true
        mount(around: cursor.index)
        refresh()
        let target = CGPoint(x: size.width * CGFloat(cursor.index),y: 0)
        let animate = !UIAccessibility.isReduceMotionEnabled && abs(pager.contentOffset.x-target.x) > 0.5
        pager.setContentOffset(target, animated: animate)
        if !animate { settle() }
    }
    @objc private func goBack() { go(-1) }
    @objc private func goForward() { go(1) }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        programmatic = false
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !positioning, size.width > 0, !closed else { return }
        let nearest = cursor.nearest(scrollView.contentOffset.x, width: size.width)
        if !programmatic, cursor.move(to: nearest) {
            alternate = false
            refresh()
        }
        if mountedCenter != nearest && (!programmatic || cells[nearest] == nil) { mount(around: nearest) }
    }
    private func settle() {
        focusPhoto()
        programmatic = false
        let destination = cursor.nearest(pager.contentOffset.x, width: size.width)
        if cursor.move(to: destination) {
            alternate = false
        }
        mount(around: cursor.index)
        refresh()
    }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settle() }
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { settle() }

    @objc private func changeVariant() {
        guard !pager.isDragging, let f = active, model.catalog.peer[f.id] != nil else { return }
        alternate.toggle()
        pager.panGestureRecognizer.isEnabled = true
        mount(around: cursor.index)
        refresh()
    }
    @objc private func rateTap(_ button: UIButton) { rate(button.tag) }
    private func rate(_ score: Int) {
        guard let f = active, !pager.isDragging, !closed, f.stars != -3 else { return }
        chrome = true
        model.rateInViewer(f.id, score)
        refresh()
    }
    @objc private func syncPair() {
        guard let f = active, !pager.isDragging, !model.busy else { return }
        model.synchronize([f.id])
        refresh()
    }
    private func sendToLightroom() {
        guard let frame = active, !closed, !pager.isDragging, !model.busy, presentedViewController == nil else { return }
        let request = CopyRequest(destination: .lightroom, selection: model.catalog.members(frame),
                                  catalog: model.catalog)
        let options = UIHostingController(rootView: CopyOptions(request: request))
        options.modalPresentationStyle = .pageSheet
        present(options, animated: true)
        options.presentationController?.delegate = self
    }

    @objc private func report() {
        guard presentedViewController == nil else { return }
        let details = UIHostingController(rootView: ReportView(model: model))
        details.modalPresentationStyle = .pageSheet
        present(details, animated: true)
        details.presentationController?.delegate = self
    }
    @objc private func exitViewer() {
        guard !closed else { return }
        stop()
        close()
    }
    func stop() {
        closed = true
        visible = false
        NotificationCenter.default.removeObserver(self)
        cueReset?.cancel()
        pauseInput()
        pager.delegate = nil
        for page in cells.values { page.detach() }
        cells.removeAll()
    }
    private func keyboardStep(_ delta: Int, from route: ArrowGate.Input) {
        guard acceptsKeys, arrowGate.accept(delta, from: route, at: ProcessInfo.processInfo.systemUptime) else { return }
        let before = cursor.index
        if delta < 0 { goBack() } else { goForward() }
        if cursor.index != before {
            cue = delta < 0 ? "←   " : "→   "
        } else if cursor.count <= 1 {
            cue = "仅一张   "
        } else if pager.isDragging {
            cue = "拖动中   "
        } else {
            cue = delta < 0 ? "已到首张   " : "已到末张   "
        }
        titlePlate.isHidden = false
        count.text = cue + "\(cursor.index+1) / \(cursor.count)"
        cueReset?.cancel()
        cueReset = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 1_500_000_000) } catch { return }
            guard let self, !self.closed else { return }
            self.cue = ""
            self.titlePlate.isHidden = !self.chrome
            self.count.text = "\(self.cursor.index+1) / \(self.cursor.count)"
        }
    }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard acceptsKeys else { super.pressesBegan(presses, with: event); return }
        var rest = presses
        for press in presses {
            guard let key = press.key, key.modifierFlags.intersection([.command,.control,.alternate,.shift]).isEmpty else { continue }
            switch key.keyCode {
            case .keyboardLeftArrow: keyboardStep(-1, from: .press)
            case .keyboardRightArrow: keyboardStep(1, from: .press)
            case .keyboardA: keyboardStep(-1, from: .press)
            case .keyboardD: keyboardStep(1, from: .press)
            default: continue
            }
            rest.remove(press)
        }
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }
    override var keyCommands: [UIKeyCommand]? {
        guard !closed, presentedViewController == nil else { return nil }
        let keys = [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, UIKeyCommand.inputEscape,
                    "a","d","0","1","2","3","4","5"]
        return keys.map { key in
            let cmd = UIKeyCommand(input: key, modifierFlags: [], action: #selector(keyPressed(_:)))
            cmd.wantsPriorityOverSystemBehavior = true
            return cmd
        }
    }
    @objc private func keyPressed(_ command: UIKeyCommand) {
        guard acceptsKeys, let key = command.input else { return }
        switch key {
        case UIKeyCommand.inputLeftArrow: keyboardStep(-1, from: .command)
        case UIKeyCommand.inputRightArrow: keyboardStep(1, from: .command)
        case "a": keyboardStep(-1, from: .command)
        case "d": keyboardStep(1, from: .command)
        case UIKeyCommand.inputEscape: exitViewer()
        default: if let n = Paging.score(for: key) { rate(n) }
        }
    }
}

extension PhotoController: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        resumeInput()
    }
}
