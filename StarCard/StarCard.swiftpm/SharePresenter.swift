import SwiftUI
import UIKit

// Present from the sheet that owns the batch, including when that sheet was
// opened from the UIKit viewer. Anchor the activity popover on iPad.
struct SharePresenter: UIViewControllerRepresentable {
    let batch: ShareBatch
    let finish: (Bool, Error?) -> Void

    func makeUIViewController(context: Context) -> Host {
        Host(batch: batch, finish: finish)
    }
    func updateUIViewController(_ controller: Host, context: Context) {}

    final class Host: UIViewController, UIPopoverPresentationControllerDelegate {
        private let batch: ShareBatch
        private var finish: ((Bool, Error?) -> Void)?
        private var started = false

        init(batch: ShareBatch, finish: @escaping (Bool, Error?) -> Void) {
            self.batch = batch
            self.finish = finish
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { fatalError("Programmatic view only") }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard !started else { return }
            started = true
            let activity = UIActivityViewController(activityItems: batch.urls, applicationActivities: nil)
            if let popover = activity.popoverPresentationController {
                popover.sourceView = view
                popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
                popover.permittedArrowDirections = []
                popover.delegate = self
            }
            activity.completionWithItemsHandler = { [weak self, batch] _, completed, _, error in
                withExtendedLifetime(batch) { self?.complete(completed, error) }
            }
            present(activity, animated: true) {
                #if SHARE_PREVIEW
                let scratch = FileManager.default.temporaryDirectory
                try? Data().write(to: scratch.appendingPathComponent("share-ready"))
                #endif
            }
        }
        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            complete(false, nil)
        }
        private func complete(_ completed: Bool, _ error: Error?) {
            let callback = finish
            finish = nil
            callback?(completed, error)
        }
    }
}
