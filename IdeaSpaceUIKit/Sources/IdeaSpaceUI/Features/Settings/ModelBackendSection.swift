import SwiftUI
import IdeaSpaceCore

/// The "AI model" chooser (founder round: multi-backend planning). Rendered by
/// `AIAssistanceSection` ONLY while AI assistance is enabled, so it appears and
/// disappears live with the master toggle.
///
/// `ModelBackendPreference` is plain UserDefaults (not observable), same idiom as
/// `AIAssistPreference`: the picker binds through a computed `Binding` that
/// re-reads `.current` on every render and writes straight back. The set of
/// connected external providers (Claude, OpenAI, Google Gemini, xAI Grok) is
/// mirrored in local @State and refreshed whenever it can change (after the
/// External Accounts sheet dismisses). The picker only offers a provider as a
/// fixed choice while it is actually connected.
struct ModelBackendSection: View {
    @State private var connectedProviders = ModelBackendSection.currentlyConnected()
    @State private var showAccounts = false

    var body: some View {
        Section {
            Picker("AI model", selection: modelSelection) {
                Text("Automatic (best available)").tag(ModelBackendPreference.automatic)
                Text("On-device").tag(ModelBackendPreference.onDevice)
                // One fixed choice per CONNECTED provider, labelled by its backend
                // display name and tagged with the matching preference case.
                ForEach(connectedProviders) { provider in
                    Text(provider.backendID.displayName).tag(preference(for: provider))
                }
            }
            .accessibilityIdentifier("settings.modelPicker")

            externalAccountsRow
            privateCloudComputeRow
        } header: {
            Text("AI model")
        } footer: {
            // REQUIRED privacy-boundary copy — do not soften or drop.
            Text("When a connected model plans for you, that idea's text and your answers are sent to that provider to draft the plan. Nothing is ever sent automatically — coaching, photo insights, and suggestions always run on this device.")
        }
    }

    // MARK: External accounts row

    /// A single row that always opens the multi-provider manager sheet. The
    /// caption summarises the current connection state. The presentation hangs off
    /// this one leaf button (repo rule: never a Group/ForEach that vends multiple
    /// rows), and its `onDismiss` is the only place we refresh `connectedProviders`,
    /// so the button stays a stable presenter for the sheet's whole lifecycle.
    private var externalAccountsRow: some View {
        Button {
            showAccounts = true
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("External Accounts")
                Text(accountsCaption)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        // Identifier name is historical (this row once connected Claude only); it
        // is the frozen E2E contract identifier, so keep it verbatim.
        .accessibilityIdentifier("settings.claudeConnect")
        .sheet(isPresented: $showAccounts, onDismiss: refreshConnections) {
            ExternalAccountView()
        }
    }

    /// Natural-language summary of which providers are connected. Names come from
    /// `provider.backendID.displayName` (matching the picker's labels).
    private var accountsCaption: String {
        let names = connectedProviders.map { $0.backendID.displayName }
        switch names.count {
        case 0: return "e.g. OpenAI, Claude, etc\u{2026}"
        case 1: return "\(names[0]) connected"
        case 2: return "\(names[0]) and \(names[1]) connected"
        default: return "\(names.count) connected"
        }
    }

    // MARK: Private Cloud Compute (coming soon)

    /// Visible but inert: no fake toggle, honest "coming soon" copy.
    private var privateCloudComputeRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Private Cloud Compute")
                    .foregroundStyle(Theme.primaryText)
                Spacer()
                Text("Coming soon")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            Text("Planning on Apple's Private Cloud Compute needs a future update.")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        .disabled(true)
    }

    // MARK: Preference binding

    /// Reads/writes `ModelBackendPreference.current` on the fly. If the stored
    /// value pins a provider that is no longer connected, DISPLAY `.automatic`
    /// (that provider's tag isn't offered, so the picker would otherwise show
    /// blank). The guard covers all four external providers.
    private var modelSelection: Binding<ModelBackendPreference> {
        Binding(
            get: {
                let stored = ModelBackendPreference.current
                if let provider = provider(for: stored), !connectedProviders.contains(provider) {
                    return .automatic
                }
                return stored
            },
            set: { ModelBackendPreference.current = $0 }
        )
    }

    // MARK: Provider / preference mapping

    /// The preference case that pins a given provider.
    private func preference(for provider: ExternalProvider) -> ModelBackendPreference {
        switch provider {
        case .claude: return .claude
        case .openAI: return .openAI
        case .gemini: return .gemini
        case .grok: return .grok
        }
    }

    /// The provider a preference pins, or `nil` for the non-provider policies.
    private func provider(for preference: ModelBackendPreference) -> ExternalProvider? {
        switch preference {
        case .claude: return .claude
        case .openAI: return .openAI
        case .gemini: return .gemini
        case .grok: return .grok
        case .automatic, .onDevice: return nil
        }
    }

    // MARK: Connection lifecycle

    private static func currentlyConnected() -> [ExternalProvider] {
        ExternalProvider.allCases.filter { ProviderAccount(provider: $0).isConnected }
    }

    private func refreshConnections() {
        connectedProviders = Self.currentlyConnected()
    }
}
