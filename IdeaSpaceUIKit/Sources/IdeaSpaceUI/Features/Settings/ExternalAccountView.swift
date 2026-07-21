import Foundation
import SwiftUI
import IdeaSpaceCore

/// The "External Accounts" sheet: a multi-provider API-key manager. Each provider
/// (Claude, OpenAI, Google Gemini, xAI Grok) gets one row. A connected provider
/// shows its masked key and a Disconnect button; a disconnected one pushes a
/// generic key-entry form. Keys are pay-as-you-go API keys the user brings
/// themselves; this manager handles API keys only.
struct ExternalAccountView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(ExternalProvider.allCases) { provider in
                        ProviderAccountRow(provider: provider, onConnected: { dismiss() })
                    }
                } header: {
                    Text("Providers")
                } footer: {
                    Text("Keys are stored only on this device and used solely when you generate a plan.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("External Accounts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

/// One provider's row inside the manager. Self-contained: it mirrors its own
/// connection state in @State and refreshes it after a disconnect, so the row
/// flips between the connected layout and the connect link live. The
/// confirmationDialog hangs off the single Disconnect button (repo rule: never a
/// Group/ForEach that vends multiple rows), which is why each provider is its own
/// view instance rather than inline rows.
private struct ProviderAccountRow: View {
    let provider: ExternalProvider
    /// Called on a successful connect; dismisses the whole sheet (a pushed view's
    /// own `dismiss` would only pop the key-entry form).
    let onConnected: () -> Void

    @State private var isConnected: Bool
    @State private var maskedKey: String?
    @State private var showDisconnectConfirm = false

    init(provider: ExternalProvider, onConnected: @escaping () -> Void) {
        self.provider = provider
        self.onConnected = onConnected
        let account = ProviderAccount(provider: provider)
        _isConnected = State(initialValue: account.isConnected)
        _maskedKey = State(initialValue: account.maskedKey)
    }

    var body: some View {
        if isConnected {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Label("\(provider.displayName) connected", systemImage: "checkmark.circle.fill")
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.success)
                if let maskedKey {
                    Text(maskedKey)
                        .font(Theme.Font.footnote.monospaced())
                        .foregroundStyle(Theme.secondaryText)
                }
            }

            Button("Disconnect", role: .destructive) {
                showDisconnectConfirm = true
            }
            .confirmationDialog(
                "Disconnect \(provider.displayName)?",
                isPresented: $showDisconnectConfirm,
                titleVisibility: .visible
            ) {
                Button("Disconnect", role: .destructive) { disconnect() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("\(provider.displayName) will stop drafting plans. You can reconnect any time by pasting your API key again.")
            }
        } else {
            NavigationLink {
                ProviderKeyEntryView(provider: provider, onConnected: onConnected)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.displayName)
                        .foregroundStyle(Theme.primaryText)
                    Text("Not connected")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }

    private func disconnect() {
        try? ProviderAccount(provider: provider).disconnect()
        let account = ProviderAccount(provider: provider)
        isConnected = account.isConnected
        maskedKey = account.maskedKey
    }
}

/// The generic API-key entry form, pushed inside `ExternalAccountView`'s stack for
/// one provider. The key is validated OFF the main actor (repo rule: no blocking
/// IPC on main — `ProviderAccount().connect` is awaited so the button never blocks
/// the UI), is entered through a `SecureField`, is never logged, and is never
/// shown in full again after entry. On success it calls `onConnected`, which
/// dismisses the whole sheet (a pushed view's own `dismiss` would only pop).
struct ProviderKeyEntryView: View {
    let provider: ExternalProvider
    let onConnected: () -> Void

    @State private var apiKey = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?

    private var trimmedKey: String {
        apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Form {
            Section {
                SecureField(provider.keyPlaceholder, text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(isConnecting)
                    .accessibilityIdentifier("settings.providerKeyField")
            } header: {
                Text("\(provider.displayName) API key")
            } footer: {
                Text(provider.consoleHint)
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(Theme.Font.subheadline)
                        .foregroundStyle(Theme.warning)
                }
            }

            Section {
                Button(action: connect) {
                    HStack {
                        Text("Connect")
                        Spacer()
                        if isConnecting {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(trimmedKey.isEmpty || isConnecting)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Connect \(provider.displayName)")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Validate off-main via a Task (the enclosing view is main-actor isolated, so
    /// `await` suspends and the network round-trip runs off the main actor). The
    /// button is disabled and a spinner shows while it runs. The key never leaves
    /// this closure — no logging, no echo.
    private func connect() {
        let key = trimmedKey
        guard !key.isEmpty, !isConnecting else { return }
        errorMessage = nil
        isConnecting = true
        Task {
            do {
                try await ProviderAccount(provider: provider).connect(apiKey: key)
                isConnecting = false
                onConnected()
            } catch {
                isConnecting = false
                errorMessage = message(for: error)
            }
        }
    }

    /// Calm copy, never containing the key. A transport failure (URLError) gets a
    /// network message; anything else means the provider rejected the key.
    private func message(for error: Error) -> String {
        if let urlError = error as? URLError {
            return "Couldn't reach \(provider.displayName): \(urlError.localizedDescription) Check your connection and try again."
        }
        return "That key was rejected. Double-check it and paste it again."
    }
}

#if DEBUG
#Preview("External accounts") {
    ExternalAccountView()
}
#endif
