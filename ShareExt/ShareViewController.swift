import UIKit

// Wave D replaces this with the real share-to-inbox flow (text/URL/image
// into the shared store). The stub accepts and immediately completes.

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        extensionContext?.completeRequest(returningItems: nil)
    }
}
