import UIKit

// Only the photograph participates in panning, zooming and the tap-to-hide gesture.
@MainActor
final class PhotoPage: UIScrollView, UIScrollViewDelegate {
    let source: URL
    var toggle: (() -> Void)?
    var zoomChanged: ((Bool) -> Void)?
    private let image = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let unavailable = UILabel()
    private var loader: Task<Void, Never>?
    private var pageSize = CGSize.zero

    init(source: URL, pixels: Int) {
        self.source = source
        super.init(frame: .zero)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        allowsKeyboardScrolling = false
        backgroundColor = .systemBackground
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        minimumZoomScale = 1
        maximumZoomScale = 6
        bouncesZoom = true
        panGestureRecognizer.isEnabled = false
        image.contentMode = .scaleAspectFit
        image.isAccessibilityElement = true
        image.accessibilityLabel = source.lastPathComponent
        addSubview(image)
        addSubview(spinner)
        spinner.startAnimating()
        unavailable.text = "此文件暂无预览"
        unavailable.textColor = .secondaryLabel
        unavailable.sizeToFit()
        unavailable.isHidden = true
        addSubview(unavailable)
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped))
        let double = UITapGestureRecognizer(target: self, action: #selector(enlarge(_:)))
        double.numberOfTapsRequired = 2
        single.require(toFail: double)
        addGestureRecognizer(single)
        addGestureRecognizer(double)
        loader = Task { [weak self] in
            let job = Task.detached(priority: .userInitiated) { () -> UIImage? in
                if Task.isCancelled { return nil }
                return autoreleasepool { Thumbnails.load(source, pixels: pixels) }
            }
            let result = await withTaskCancellationHandler(operation: { await job.value },
                onCancel: { job.cancel() })
            guard !Task.isCancelled, let self else { return }
            self.spinner.stopAnimating()
            self.unavailable.isHidden = result != nil
            self.image.image = result
            self.layoutPhoto()
        }
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view only") }
    func detach() {
        loader?.cancel()
        zoomChanged = nil
        toggle = nil
        removeFromSuperview()
    }
    func resize(to rect: CGRect) {
        frame = rect
        guard rect.size != pageSize else { return }
        pageSize = rect.size
        layoutPhoto()
    }
    private func layoutPhoto() {
        guard pageSize.width > 0, pageSize.height > 0 else { return }
        reset()
        let size = image.image?.size ?? pageSize
        let factor = min(pageSize.width / max(size.width,1), pageSize.height / max(size.height,1))
        let scaled = CGSize(width: size.width * factor, height: size.height * factor)
        image.frame = CGRect(origin: .zero, size: scaled)
        contentSize = scaled
        centerPhoto()
        spinner.center = CGPoint(x: pageSize.width/2, y: pageSize.height/2)
        unavailable.center = spinner.center
    }
    private func centerPhoto() {
        image.center = CGPoint(x: max(pageSize.width,contentSize.width)/2,
                               y: max(pageSize.height,contentSize.height)/2)
    }
    func reset() {
        setZoomScale(1, animated: false)
        setContentOffset(.zero, animated: false)
        panGestureRecognizer.isEnabled = false
        zoomChanged?(false)
    }
    @objc private func tapped() { toggle?() }
    @objc private func enlarge(_ tap: UITapGestureRecognizer) {
        guard image.image != nil else { return }
        if zoomScale > 1.01 { setZoomScale(1, animated: true); return }
        let point = tap.location(in: image)
        let w = pageSize.width / 2.5, h = pageSize.height / 2.5
        zoom(to: CGRect(x: point.x-w/2, y: point.y-h/2, width: w, height: h), animated: true)
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { image }
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerPhoto()
        let enlarged = zoomScale > 1.01
        if panGestureRecognizer.isEnabled != enlarged { panGestureRecognizer.isEnabled = enlarged }
        zoomChanged?(enlarged)
    }
}
