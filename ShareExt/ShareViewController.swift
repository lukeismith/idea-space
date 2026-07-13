import UIKit
import SwiftUI
import SwiftData
import WidgetKit
import UniformTypeIdentifiers
import IdeaSpaceCore

// Thin share-extension shell (design §4). Payload → CaptureInput mapping lives
// in IdeaSpaceCore.SharedPayloadReader; the capture itself in CaptureService.
// This file is only NSItemProvider glue + a confirmation UI. Best-effort: any
// failure still completes the request so the user is never trapped in the sheet.

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        installConfirmationUI()
        Task { await run() }
    }

    private func run() async {
        if let input = await extractInput() {
            await save(input)
        }
        try? await Task.sleep(for: .seconds(0.8))
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func save(_ input: CaptureInput) async {
        do {
            let container = try Persistence.modelContainer()
            let context = ModelContext(container)
            try CaptureService().capture(input, in: context)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // Best-effort; fall through to completeRequest in `run`.
        }
    }

    // MARK: - Payload extraction (precedence resolved by SharedPayloadReader)

    private func extractInput() async -> CaptureInput? {
        let providers = (extensionContext?.inputItems ?? [])
            .compactMap { $0 as? NSExtensionItem }
            .flatMap { $0.attachments ?? [] }

        var url: URL?
        var text: String?
        var imageData: Data?

        // Load URL AND text when both arrive — Apple Notes' Collaborate share
        // sends the note text alongside an icloud.com link, and dropping the
        // text was the v1 Notes-import bug (v2 plan §W3). A provider carrying
        // both types is a single item (a URL in two representations), so text
        // is read only from providers that are not also URLs.
        if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) }) {
            url = await loadURL(provider)
        }
        if let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
                && !$0.hasItemConformingToTypeIdentifier(UTType.url.identifier)
        }) {
            text = await loadText(provider)
        }
        if text == url?.absoluteString {
            text = nil
        }
        if url == nil, text == nil,
           let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) {
            imageData = await loadImageData(provider)
        }

        return SharedPayloadReader.captureInput(text: text, url: url, imageData: imageData)
    }

    private func loadURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                continuation.resume(returning: item as? URL)
            }
        }
    }

    private func loadText(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                let text = (item as? String)
                    ?? (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
                continuation.resume(returning: text)
            }
        }
    }

    private func loadImageData(_ provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            // Discard the returned Progress so the closure infers a Void result.
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    // MARK: - Confirmation UI

    private func installConfirmationUI() {
        let hosting = UIHostingController(rootView: ShareConfirmationView())
        hosting.view.backgroundColor = .clear
        addChild(hosting)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        hosting.didMove(toParent: self)
    }
}

private struct ShareConfirmationView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("Saved to your Idea Space")
                .font(.headline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
    }
}
