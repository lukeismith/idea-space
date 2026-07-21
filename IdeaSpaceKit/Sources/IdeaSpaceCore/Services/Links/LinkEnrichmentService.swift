import Foundation
import SwiftData
#if canImport(LinkPresentation)
import LinkPresentation
#endif
#if canImport(WebKit)
import WebKit
#endif

/// Best-effort, in-place enrichment of shared iCloud-NOTE links (v2 plan §W3)
/// — the same pattern as voice transcription filling its placeholder after
/// capture. Fetches a title via LinkPresentation, then tries a WKWebView
/// render-and-extract, which works for "anyone with the link" shares but
/// CANNOT work for invite-only collaboration links (auth-gated, no public
/// API) — those are handled by the remediation card + Send Copy guide.
///
/// PRIVACY BOUNDARY (charter: "your ideas never leave your devices"): both
/// fetches send the idea's URL to a server, so enrichment is restricted to
/// the one case where the user's intent to import is unambiguous — a shared
/// icloud.com/notes link. Generic shared URLs are never auto-fetched. The
/// Settings privacy copy discloses the shared-note exception; widening this
/// scope is a founder decision, not a refactor.
///
/// Capture-funnel philosophy: failures are silent, the body is never made
/// worse, and every enriched idea ends with a non-nil title so it never
/// re-enters the sweep queue.
@MainActor
public final class LinkEnrichmentService {

    /// LinkPresentation metadata fetch budget.
    nonisolated static let metadataTimeout: TimeInterval = 10
    /// Total budget for the WKWebView render-and-extract attempt.
    nonisolated static let extractionTimeout: TimeInterval = 12
    /// How often the rendered page is re-polled for text.
    nonisolated static let extractionPollInterval: Duration = .milliseconds(600)
    /// Rendered text counts as the note's content only past this many
    /// characters after iCloud page chrome is stripped.
    nonisolated static let minimumMeaningfulCharacters = 40

    public init() {}

    // MARK: - Enrichment

    /// Enriches one bare-link idea in place and saves. Non-bare-link bodies
    /// are left untouched (nothing to enrich; text already survived capture).
    public func enrich(_ idea: Idea, in context: ModelContext) async {
        let originalBody = idea.bodyPlainText
        // Self-guarding, not sweep-trusting: only share-sourced, shared-note
        // bare links may trigger a network fetch (see PRIVACY BOUNDARY above).
        guard idea.source == .share,
              IdeaLinkClassifier.isBareLink(body: originalBody),
              let url = IdeaLinkClassifier.extractURL(fromBody: originalBody),
              IdeaLinkClassifier.isSharedNoteLink(url) else {
            return
        }

        let metadataTitle = await fetchMetadataTitle(for: url)
        if idea.title == nil, let metadataTitle {
            idea.title = metadataTitle
        }

        // The extraction can take seconds; if the body changed meanwhile (user
        // edit, or an overlapping enrichment), never overwrite the newer text.
        if IdeaLinkClassifier.isSharedNoteLink(url),
           let noteText = await extractSharedNoteText(from: url),
           idea.bodyPlainText == originalBody {
            idea.bodyPlainText = noteText + "\n" + url.absoluteString
        }

        if idea.title == nil {
            idea.title = url.host() ?? url.absoluteString
        }

        try? context.save()
    }

    // MARK: - Sweep

    /// Finds every enrichment candidate and enriches them serially in a
    /// MainActor task. Safe to call on every launch/foreground: enrichment
    /// always ends with a non-nil title, so ideas leave the queue whether or
    /// not extraction succeeded. Never throws; failures are silent.
    /// Guards against overlapping sweeps: enrichment runs for seconds per idea,
    /// and rapid foregrounding would otherwise re-fetch the same still-untitled
    /// candidates and enrich them twice concurrently.
    private static var sweepInFlight = false

    public static func sweep(context: ModelContext) {
        guard !sweepInFlight else { return }
        let shareRaw = IdeaSource.share.rawValue
        let inboxRaw = IdeaStatus.inbox.rawValue
        let priorityRaw = IdeaStatus.priority.rawValue
        let somedayRaw = IdeaStatus.someday.rawValue
        let descriptor = FetchDescriptor<Idea>(
            predicate: #Predicate {
                $0.sourceRaw == shareRaw
                    && ($0.statusRaw == inboxRaw || $0.statusRaw == priorityRaw || $0.statusRaw == somedayRaw)
                    && $0.title == nil
            },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        guard let fetched = try? context.fetch(descriptor) else { return }
        let candidates = fetched.filter {
            isEnrichmentCandidate(
                source: $0.source, status: $0.status,
                title: $0.title, bodyPlainText: $0.bodyPlainText
            )
        }
        guard !candidates.isEmpty else { return }

        let service = LinkEnrichmentService()
        sweepInFlight = true
        Task { @MainActor in
            defer { sweepInFlight = false }
            for idea in candidates {
                await service.enrich(idea, in: context)
            }
        }
    }

    /// The sweep's candidate rule, factored pure so it is testable without a
    /// store or network: an untitled, still-triageable share whose body is
    /// nothing but a link. Priority is a triage lane too (board rework, founder
    /// 2026-07-13), so priority ideas are candidates alongside inbox and someday.
    nonisolated static func isEnrichmentCandidate(
        source: IdeaSource,
        status: IdeaStatus,
        title: String?,
        bodyPlainText: String
    ) -> Bool {
        source == .share
            && (status == .inbox || status == .priority || status == .someday)
            && title == nil
            && IdeaLinkClassifier.isBareLink(body: bodyPlainText)
            && IdeaLinkClassifier.extractURL(fromBody: bodyPlainText)
                .map(IdeaLinkClassifier.isSharedNoteLink) == true
    }

    // MARK: - Link metadata (LinkPresentation)

    private func fetchMetadataTitle(for url: URL) async -> String? {
        #if canImport(LinkPresentation)
        let provider = LPMetadataProvider()
        provider.timeout = Self.metadataTimeout
        let title: String? = await withCheckedContinuation { continuation in
            provider.startFetchingMetadata(for: url) { metadata, _ in
                continuation.resume(returning: metadata?.title)
            }
        }
        guard let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
        #else
        return nil
        #endif
    }

    // MARK: - Shared-note text extraction (WKWebView)

    /// Renders the note page offscreen and polls `document.body.innerText`
    /// until meaningful text appears or the budget runs out. Returns nil on
    /// any failure — invite-only links never render content, by design.
    private func extractSharedNoteText(from url: URL) async -> String? {
        #if canImport(WebKit)
        // Non-persistent store: the fetch runs on the user's behalf — no
        // existing iCloud cookies are sent, none are left behind.
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 1080, height: 1920),
            configuration: configuration
        )
        webView.load(URLRequest(url: url))
        defer { webView.stopLoading() }

        let deadline = ContinuousClock.now.advanced(by: .seconds(Self.extractionTimeout))
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: Self.extractionPollInterval)
            if Task.isCancelled { return nil }
            guard let rendered = await renderedBodyText(of: webView) else { continue }
            if let noteText = Self.meaningfulNoteText(fromRenderedBody: rendered) {
                return noteText
            }
        }
        return nil
        #else
        return nil
        #endif
    }

    #if canImport(WebKit)
    private func renderedBodyText(of webView: WKWebView) async -> String? {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript("document.body ? document.body.innerText : ''") { result, _ in
                continuation.resume(returning: result as? String)
            }
        }
    }
    #endif

    /// Strips lines that are pure iCloud page chrome; the rest counts as the
    /// note only past `minimumMeaningfulCharacters`. Factored pure so the
    /// heuristic is testable without a web view or network.
    nonisolated static func meaningfulNoteText(fromRenderedBody rendered: String) -> String? {
        let chromeLines: Set<String> = [
            "icloud", "notes", "icloud notes", "shared note", "note",
            "loading", "loading…", "loading...",
            "sign in", "sign in to icloud", "sign in with apple id",
            "open in notes", "open notes", "open in the notes app",
            "download", "view the note", "not found",
            "this note has been deleted", "you don't have access to this note",
        ]
        let lines = rendered
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !chromeLines.contains($0.lowercased()) }
        let text = lines.joined(separator: "\n")
        guard text.count > minimumMeaningfulCharacters else { return nil }
        return text
    }
}
