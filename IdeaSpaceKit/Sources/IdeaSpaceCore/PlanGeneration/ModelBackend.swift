import Foundation

/// The model class a plan generator runs on (contract v4, 2026-07-19). Identifies
/// which backend produced a draft and supplies the user-facing labels the
/// generating overlay shows. `privateCloudCompute` exists as an honest identity
/// even though its generator is always unavailable today (see
/// `PrivateCloudComputePlanGenerator`).
public enum ModelBackendID: String, Codable, Sendable, CaseIterable {
    case onDevice
    case privateCloudCompute
    case claude
    case openAI
    case gemini
    case grok

    /// Short name for Settings and pickers.
    public var displayName: String {
        switch self {
        case .onDevice: return "Apple Intelligence (on-device)"
        case .privateCloudCompute: return "Apple Private Cloud Compute"
        case .claude: return "Claude"
        case .openAI: return "OpenAI GPT"
        case .gemini: return "Google Gemini"
        case .grok: return "xAI Grok"
        }
    }

    /// Verbatim copy for the "what the model is doing right now" overlay.
    public var planningLabel: String {
        switch self {
        case .onDevice: return "Planning with Apple Intelligence on this device"
        case .privateCloudCompute: return "Planning with Apple Private Cloud Compute"
        case .claude: return "Planning with Claude"
        case .openAI: return "Planning with OpenAI GPT"
        case .gemini: return "Planning with Google Gemini"
        case .grok: return "Planning with Grok"
        }
    }
}

/// The user's chosen routing policy (Settings). `privateCloudCompute` is
/// deliberately absent — a user can't pin a backend that does not yet exist.
/// Stored in plain `UserDefaults` under `model.backendPreference`, the same
/// idiom as `AIAssistPreference`; views re-read `current` on render.
public enum ModelBackendPreference: String, CaseIterable, Sendable {
    case automatic
    case onDevice
    case claude
    case openAI
    case gemini
    case grok

    static let defaultsKey = "model.backendPreference"

    /// Defaults to `.automatic` until the user chooses. Backed by
    /// `UserDefaults.standard`; no actor isolation needed (UserDefaults is
    /// thread-safe and this is a pure computed accessor).
    public static var current: ModelBackendPreference {
        get {
            let raw = UserDefaults.standard.string(forKey: defaultsKey) ?? ""
            return ModelBackendPreference(rawValue: raw) ?? .automatic
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }
}
