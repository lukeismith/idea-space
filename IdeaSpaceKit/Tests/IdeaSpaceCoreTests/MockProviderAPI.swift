import Foundation
import Testing
@testable import IdeaSpaceCore

// MARK: - Shared network mock

/// Parallel-safe `URLProtocol` mock shared by every provider's generator and
/// account tests. Each test registers a handler under a UNIQUE api key; the
/// protocol routes each request to its handler by extracting that key from
/// whichever auth header the provider uses (`x-api-key` for Claude,
/// `x-goog-api-key` for Gemini, `Authorization: Bearer …` for OpenAI/Grok) — so
/// tests never share mutable routing state and no real network is touched.
final class MockProviderAPI: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    // Safety is provided by `lock`; the compiler can't see that, so opt out.
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]

    /// Registers `handler` under `apiKey` and returns a session whose requests
    /// route to it.
    static func session(apiKey: String, handler: @escaping Handler) -> URLSession {
        lock.lock()
        handlers[apiKey] = handler
        lock.unlock()

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockProviderAPI.self]
        return URLSession(configuration: config)
    }

    /// Builds a JSON `(response, data)` pair for the given request.
    static func json(_ object: Any, status: Int, for request: URLRequest) -> (HTTPURLResponse, Data) {
        let data = try! JSONSerialization.data(withJSONObject: object)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (response, data)
    }

    /// The api key a request carries, pulled from whichever auth header its
    /// provider uses. Mirrors the routing key each test registered under.
    static func routingKey(from request: URLRequest) -> String {
        if let key = request.value(forHTTPHeaderField: "x-api-key"), !key.isEmpty { return key }
        if let key = request.value(forHTTPHeaderField: "x-goog-api-key"), !key.isEmpty { return key }
        if let auth = request.value(forHTTPHeaderField: "Authorization"), auth.hasPrefix("Bearer ") {
            return String(auth.dropFirst("Bearer ".count))
        }
        return ""
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = Self.routingKey(from: request)
        Self.lock.lock()
        let handler = Self.handlers[key]
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

// MARK: - Shared fixtures

/// A unique api key per test so the parallel mock routes deterministically.
enum ProviderTestKey {
    static func unique(prefix: String = "sk-test-") -> String { "\(prefix)\(UUID().uuidString)" }
}

/// A rich idea whose body clears `PlanContextGate` (so parsing — not the sparse
/// gate — is what's under test).
let richTestIdea = IdeaContext(
    text: "Build a 10x12 raised garden bed\nUsing cedar boards, budget about $200, done this weekend.",
    domainTag: "diy"
)

/// Lock-guarded progress sink (Swift Testing runs suites in parallel).
final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [PlanGenerationProgress] = []

    func record(_ progress: PlanGenerationProgress) {
        lock.lock(); defer { lock.unlock() }
        storage.append(progress)
    }

    var stages: [PlanGenerationProgress] {
        lock.lock(); defer { lock.unlock() }
        return storage
    }
}

/// Asserts `body` throws `PlanGenerationError.generationFailed(_)` (payload text
/// varies, so the associated value is not matched).
func expectGenerationFailed(_ body: () async throws -> Void) async {
    do {
        try await body()
        Issue.record("expected generationFailed, but no error was thrown")
    } catch let error as PlanGenerationError {
        guard case .generationFailed = error else {
            Issue.record("expected generationFailed, got \(error)")
            return
        }
    } catch {
        Issue.record("expected PlanGenerationError, got \(error)")
    }
}

// MARK: - Shared structured-payload fixtures

/// The inner model JSON that OpenAI, Grok, and Gemini all return (each wrapped in
/// its own envelope). The plan carries an untrimmed title and a `null` detail so
/// tests exercise both `DraftValidator` trimming and the nullable-field decode.
enum CloudFixtures {
    static var planInner: [String: Any] {
        [
            "title": "  Paint the front door  ",
            "complexity": "simple",
            "milestones": [
                [
                    "title": "",
                    "steps": [
                        ["title": "Sand the door", "detail": "120 grit", "effortMinutes": 30],
                        ["title": "Prime the surface", "detail": NSNull(), "effortMinutes": 45],
                        ["title": "Paint two coats", "detail": NSNull(), "effortMinutes": NSNull()],
                    ],
                ],
            ],
            "materials": ["primer", "exterior paint", "brush"],
            "confidence": 0.9,
        ]
    }

    static var assessmentInner: [String: Any] {
        [
            "isSufficient": false,
            "questions": [
                ["prompt": "What color paint?", "placeholder": "navy"],
                ["prompt": "What is the door made of?", "placeholder": NSNull()],
            ],
        ]
    }

    /// Wraps an inner object in the OpenAI/Grok chat-completions envelope — the
    /// structured JSON is a STRING in `choices[0].message.content`.
    static func openAIChatResponse(_ inner: [String: Any]) -> [String: Any] {
        let data = try! JSONSerialization.data(withJSONObject: inner)
        let content = String(data: data, encoding: .utf8)!
        return ["choices": [["message": ["role": "assistant", "content": content]]]]
    }

    /// Wraps an inner object in the Gemini envelope — the structured JSON is the
    /// text of `candidates[0].content.parts[0]`.
    static func geminiResponse(_ inner: [String: Any]) -> [String: Any] {
        let data = try! JSONSerialization.data(withJSONObject: inner)
        let text = String(data: data, encoding: .utf8)!
        return ["candidates": [["content": ["parts": [["text": text]]]]]]
    }
}
