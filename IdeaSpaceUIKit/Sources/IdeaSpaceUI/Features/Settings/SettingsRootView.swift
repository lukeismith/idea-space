import SwiftUI
import SwiftData
import UserNotifications
import IdeaSpaceCore

/// The Settings tab. Membership + caps, in-place survey editing, free export,
/// the guided Notes-import entry, an About block, and a debug-only developer
/// section. Frozen signature: `SettingsRootView()`. Owns its NavigationStack so
/// its NavigationLinks push (see report note if the app shell wraps tabs).
public struct SettingsRootView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]

    // The library chain pushes programmatically: TemplateDetailView hands back a
    // started Project, which we append here. All three destinations register at
    // this stack ROOT (below), never on the pushed LibraryView — the pattern the
    // old Library tab used.
    @State private var path = NavigationPath()

    public init() {}

    public var body: some View {
        NavigationStack(path: $path) {
            Form {
                MembershipSection()

                // Renders nothing until the buddy relay is enabled (v2 plan §W5).
                BuddySection()

                if let profile = profiles.first {
                    PreferencesSection(profile: profile)
                }

                Section("Your data") {
                    ExportDataView()
                }

                Section {
                    NavigationLink {
                        NotesImportGuideView()
                    } label: {
                        Label("Import from Apple Notes", systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text("Import")
                } footer: {
                    Text("No Notes password or account needed — it uses the share sheet.")
                }

                Section {
                    NavigationLink(value: LibraryRoute.library) {
                        Label("Starter Projects", systemImage: "books.vertical")
                    }
                    .accessibilityIdentifier("settings.libraryLink")
                } header: {
                    Text("Library")
                } footer: {
                    Text("Ready-made project plans you can browse and start any time.")
                }

                AboutSection()

                #if DEBUG
                DeveloperSection()
                #endif
            }
            .navigationTitle("Settings")
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            // The whole library chain registers at the stack root — attaching
            // destinations to the Form, never inside a lazy container or the
            // pushed LibraryView, is what makes the pushes resolve correctly.
            .navigationDestination(for: LibraryRoute.self) { _ in
                LibraryView()
            }
            .navigationDestination(for: PlanTemplate.self) { template in
                TemplateDetailView(template: template) { project in
                    path.append(project)
                }
            }
            .navigationDestination(for: Project.self) { project in
                ProjectDetailView(project: project)
            }
            .task { ensureProfileExists() }
        }
    }

    /// UserProfile is a singleton row created during onboarding; create one if a
    /// user somehow reaches Settings without it so the preferences bind to it.
    private func ensureProfileExists() {
        guard profiles.isEmpty else { return }
        modelContext.insert(UserProfile())
        try? modelContext.save()
    }
}

// MARK: - Membership

private struct MembershipSection: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.modelContext) private var modelContext

    @State private var purchase = PurchaseModel()
    @State private var showPaywall = false
    @State private var isRestoring = false

    var body: some View {
        Section {
            HStack {
                Label {
                    Text(tierTitle).foregroundStyle(Theme.primaryText)
                } icon: {
                    Image(systemName: tierIcon).foregroundStyle(Theme.accent)
                }
                Spacer()
                if isPro {
                    Text("Active")
                        .font(Theme.Font.footnote)
                        .foregroundStyle(Theme.success)
                }
            }

            if let caps = capsSummary {
                Text(caps)
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }

            if !isPro {
                Button {
                    showPaywall = true
                } label: {
                    Label("Upgrade to Pro", systemImage: "sparkles")
                }
            }

            Button {
                Task { await restore() }
            } label: {
                HStack {
                    Text("Restore purchases")
                    Spacer()
                    if isRestoring { ProgressView() }
                }
            }
            .disabled(isRestoring)
        } header: {
            Text("Membership")
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
        }
    }

    private var isPro: Bool { env.entitlements.entitlement == .pro }

    private var tierTitle: String {
        switch env.entitlements.entitlement {
        case .pro: "Pro"
        case .trial(let endsAt): "Trial — \(trialCountdown(until: endsAt))"
        case .basic: "Basic"
        }
    }

    private var tierIcon: String {
        switch env.entitlements.entitlement {
        case .pro: "checkmark.seal.fill"
        case .trial: "clock.badge"
        case .basic: "person"
        }
    }

    private func trialCountdown(until endsAt: Date) -> String {
        // Calendar-day distance, not elapsed 24h periods: a trial ending
        // tomorrow evening must read "1 day left", not "ends today".
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: .now),
            to: calendar.startOfDay(for: endsAt)
        ).day ?? 0
        if days <= 0 { return "ends today" }
        return "\(days) day\(days == 1 ? "" : "s") left"
    }

    private var capsSummary: String? {
        guard case .basic = env.entitlements.entitlement else { return nil }
        let projects = env.entitlements.activeProjectLimit ?? EntitlementLimits.basicActiveProjectLimit
        let remaining = env.entitlements.remainingAIPlans(in: modelContext) ?? 0
        return "Up to \(projects) active projects · \(remaining) AI plan\(remaining == 1 ? "" : "s") left this month"
    }

    private func restore() async {
        isRestoring = true
        defer { isRestoring = false }
        await purchase.restore()
        await env.entitlements.refresh()
    }
}

// MARK: - Preferences (in-place survey editing)

private struct PreferencesSection: View {
    @Bindable var profile: UserProfile
    @Environment(\.modelContext) private var modelContext

    private let kindOptions = ProjectKinds.all
    private let hours = Array(0..<24)

    var body: some View {
        Section("Projects") {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Text("What kinds of projects?")
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                FlowLayout(spacing: Theme.Spacing.s) {
                    ForEach(kindOptions, id: \.self) { kind in
                        kindChip(kind)
                    }
                }
            }
            .padding(.vertical, Theme.Spacing.xs)

            Picker("Structure", selection: $profile.structureAppetite) {
                Text("Light").tag(StructureAppetite.light)
                Text("Balanced").tag(StructureAppetite.balanced)
                Text("Detailed").tag(StructureAppetite.detailed)
            }
            .pickerStyle(.segmented)
        }

        Section("Coaching") {
            Picker("Tone", selection: $profile.tone) {
                ForEach(Tone.allCases, id: \.self) { tone in
                    Text(tone.displayName).tag(tone)
                }
            }
        }

        AIAssistanceSection()

        Section {
            Toggle("Daily next-action reminder", isOn: reminderBinding)
                .task { await syncAuthorizationStatus() }
            if profile.notificationAppetite == .daily {
                Picker("Time", selection: $profile.notificationHour) {
                    ForEach(hours, id: \.self) { hour in
                        Text(hourLabel(hour)).tag(hour)
                    }
                }
                .onChange(of: profile.notificationHour) {
                    save()
                    NotificationScheduler.reschedule(context: modelContext)
                }
                if !profile.notificationsAuthorized {
                    Text("Turn on notifications for idea-space in the Settings app to receive reminders.")
                        .font(Theme.Font.footnote)
                        .foregroundStyle(Theme.warning)
                }
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text("One quiet daily nudge with your next action. Nothing else.")
        }
    }

    // MARK: Project-kind chips

    private func kindChip(_ kind: String) -> some View {
        let selected = profile.projectKinds.contains(kind)
        return Button {
            toggleKind(kind)
        } label: {
            Text(kind)
                .font(Theme.Font.subheadline)
                .foregroundStyle(selected ? Color.white : Theme.primaryText)
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.vertical, Theme.Spacing.s)
                .background(selected ? Theme.accent : Theme.fill, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func toggleKind(_ kind: String) {
        Haptics.tick()
        if let index = profile.projectKinds.firstIndex(of: kind) {
            profile.projectKinds.remove(at: index)
        } else {
            profile.projectKinds.append(kind)
        }
        save()
    }

    // MARK: Notifications

    /// Every change reschedules immediately — the shell only re-rolls the queue
    /// on the NEXT foreground, which would silently delay changes made here.
    private var reminderBinding: Binding<Bool> {
        Binding(
            get: { profile.notificationAppetite == .daily },
            set: { isOn in
                profile.notificationAppetite = isOn ? .daily : .none
                save()
                if isOn {
                    Task {
                        await requestAuthorizationIfNeeded()
                        NotificationScheduler.reschedule(context: modelContext)
                    }
                } else {
                    NotificationScheduler.reschedule(context: modelContext)
                }
            }
        )
    }

    private func requestAuthorizationIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        switch status {
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            setAuthorized(granted)
        case .authorized, .provisional, .ephemeral:
            setAuthorized(true)
        default:
            setAuthorized(false)
        }
    }

    private func syncAuthorizationStatus() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        let authorized = status == .authorized || status == .provisional || status == .ephemeral
        if profile.notificationsAuthorized != authorized { setAuthorized(authorized) }
    }

    private func setAuthorized(_ value: Bool) {
        guard profile.notificationsAuthorized != value else { return }
        profile.notificationsAuthorized = value
        save()
        NotificationScheduler.reschedule(context: modelContext)
    }

    private func hourLabel(_ hour: Int) -> String {
        let date = Calendar.current.date(from: DateComponents(hour: hour)) ?? .now
        return date.formatted(.dateTime.hour())
    }

    private func save() { try? modelContext.save() }
}

// MARK: - AI assistance

/// The master switch that makes "AI is optional" literal (v2 plan §W2).
/// `AIAssistPreference` is plain UserDefaults — not observable — so a local
/// @State mirrors it for the Toggle and onChange writes through. The AI-model
/// chooser lives directly below and is gated on the SAME `isEnabled` state, so it
/// appears and disappears live as the toggle flips.
private struct AIAssistanceSection: View {
    @State private var isEnabled = AIAssistPreference.isEnabled

    var body: some View {
        Section {
            Toggle("AI assistance", isOn: $isEnabled)
                .onChange(of: isEnabled) { _, newValue in
                    AIAssistPreference.isEnabled = newValue
                }
                .accessibilityIdentifier("settings.aiAssistToggle")
        } header: {
            Text("AI assistance")
        } footer: {
            // Copy note: plan drafting is on-device UNLESS the user connects a
            // cloud model below — the AI-model footer carries the precise
            // privacy statement, so this line must not over-promise "on-device".
            Text("AI features are always optional. Turning this off hides every AI feature, including the model options below.")
        }

        if isEnabled {
            ModelBackendSection()
        }
    }
}

// MARK: - About

private struct AboutSection: View {
    var body: some View {
        Section {
            LabeledContent("Version", value: Self.versionString)

            // The buddy clause appears with the feature (v2 plan §W5) — the
            // promise must not mention sharing while sharing doesn't exist.
            // The shared-note clause is load-bearing either way: importing a
            // shared note fetches its icloud.com link (LinkEnrichmentService),
            // and the promise must disclose the one automatic network fetch.
            Text(BuddyConfig.isEnabled
                ? "On-device AI. No trackers. Your ideas never leave your devices unless you export them, import a shared note (its link is fetched to pull the note in), or share a project with a buddy."
                : "On-device AI. No trackers. Your ideas never leave your devices unless you export them or import a shared note (its link is fetched to pull the note in).")
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Link(destination: SettingsLinks.privacyPolicy) {
                Label("Privacy Policy", systemImage: "hand.raised")
            }
            Link(destination: SettingsLinks.terms) {
                Label("Terms of Use", systemImage: "doc.text")
            }
        } header: {
            Text("About")
        }
    }

    static var versionString: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}

/// Placeholder destinations — real URLs wired in a later wave.
private enum SettingsLinks {
    static let privacyPolicy = URL(string: "https://idea-space.app/privacy")!
    static let terms = URL(string: "https://idea-space.app/terms")!
}

// MARK: - Developer (debug only)

#if DEBUG
private struct DeveloperSection: View {
    @Environment(AppEnvironment.self) private var env
    @State private var override: String = UserDefaults.standard.string(forKey: EntitlementService.debugOverrideKey) ?? Self.off

    private static let off = "off"

    var body: some View {
        Section {
            Picker("Tier override", selection: $override) {
                Text("Off (live)").tag(Self.off)
                Text("Trial").tag("trial")
                Text("Pro").tag("pro")
                Text("Basic").tag("basic")
                Text("Trial expired").tag("trialExpired")
            }
            .onChange(of: override) { _, newValue in
                EntitlementService.setDebugOverride(newValue == Self.off ? nil : newValue)
                Task { await env.entitlements.refresh() }
            }

            NavigationLink("Design system gallery") {
                DesignSystemGallery()
            }
        } header: {
            Text("Developer")
        } footer: {
            Text("Tier override takes effect on the next entitlement refresh.")
        }
    }
}
#endif

// MARK: - FlowLayout

/// A minimal wrapping (flow) layout for the project-kind chips — chips vary in
/// width, which an adaptive grid can't lay out cleanly.
fileprivate struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                maxRowWidth = max(maxRowWidth, x - spacing)
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        maxRowWidth = max(maxRowWidth, x - spacing)
        return CGSize(width: min(maxWidth, maxRowWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

#if DEBUG
#Preview("Settings") {
    let env = AppEnvironment.preview()
    let profile = UserProfile()
    profile.projectKinds = ["Home improvement", "Gardening"]
    env.modelContainer.mainContext.insert(profile)
    return SettingsRootView()
        .environment(env)
        .modelContainer(env.modelContainer)
}
#endif
