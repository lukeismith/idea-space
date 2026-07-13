import SwiftUI
import SwiftData
import UserNotifications
import IdeaSpaceCore

/// First-run flow: a welcome, the four-question personalization survey
/// (charter §4), an optional notification pre-permission page, and a sign-off.
/// Answers are written to the singleton `UserProfile`, which conditions every
/// later AI interaction (charter §9). Calm and skippable — finishable in under
/// a minute.
public struct OnboardingRootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppEnvironment.self) private var environment
    @Query private var profiles: [UserProfile]

    public var onComplete: () -> Void

    @State private var index = 0
    @State private var projectKinds: Set<String> = []
    @State private var structure: StructureAppetite = .balanced
    @State private var tone: Tone = .coach
    @State private var notificationAppetite: NotificationAppetite = .none
    @State private var notificationHour = 9
    @State private var notificationsAuthorized = false
    @State private var isRequestingAuth = false

    public init(onComplete: @escaping () -> Void) {
        self.onComplete = onComplete
    }

    private enum Step: Hashable {
        case welcome, projectKinds, structure, tone, notifications, notificationPermission, finish
    }

    private var steps: [Step] {
        var steps: [Step] = [.welcome, .projectKinds, .structure, .tone, .notifications]
        if notificationAppetite == .daily { steps.append(.notificationPermission) }
        steps.append(.finish)
        return steps
    }

    private var currentStep: Step { steps[min(index, steps.count - 1)] }

    public var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                page
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.top, Theme.Spacing.l)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
                    .id(currentStep)
            }
            footer
        }
        .background(Theme.background)
        .animation(.easeInOut(duration: 0.25), value: index)
        // Pre-create the singleton so the app's completion handler updates this
        // row in place rather than inserting a second, empty profile.
        .task {
            if profiles.isEmpty {
                modelContext.insert(UserProfile())
                try? modelContext.save()
            }
        }
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack {
            if index > 0 {
                Button {
                    index = max(0, index - 1)
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.secondaryText)
                }
                .accessibilityLabel("Back")
            }

            Spacer()
            ProgressDots(count: steps.count, current: index)
            Spacer()

            if currentStep != .finish {
                Button("Skip", action: finish)
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                // Keep the dots centered on the final page.
                Color.clear.frame(width: 36, height: 1)
            }
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.m)
        .frame(minHeight: 44)
    }

    private var footer: some View {
        VStack(spacing: Theme.Spacing.s) {
            if currentStep == .notificationPermission {
                Button("Not now") { advance() }
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            Button(action: primaryAction) {
                Group {
                    if isRequestingAuth {
                        ProgressView().tint(.white)
                    } else {
                        Text(primaryTitle).font(Theme.Font.headline)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.s)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .disabled(isRequestingAuth)
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.s)
        .padding(.bottom, Theme.Spacing.m)
        .background(.bar)
    }

    private var primaryTitle: String {
        switch currentStep {
        case .notificationPermission: "Allow notifications"
        case .finish: "Get started"
        default: "Continue"
        }
    }

    private func primaryAction() {
        switch currentStep {
        case .notificationPermission:
            requestNotificationsThenAdvance()
        case .finish:
            finish()
        default:
            advance()
        }
    }

    private func advance() {
        if currentStep == .finish {
            finish()
        } else {
            index = min(index + 1, steps.count - 1)
        }
    }

    // MARK: Pages

    @ViewBuilder private var page: some View {
        switch currentStep {
        case .welcome: WelcomePage()
        case .projectKinds:
            SurveyPage(title: "What do you make?", subtitle: "Pick any that fit — it tunes the plans and examples you'll see.") {
                ChipCloud(options: OnboardingCopy.projectKinds, selection: projectKinds) { toggleKind($0) }
            }
        case .structure:
            SurveyPage(title: "How much structure helps?", subtitle: "Plans can be lean or thorough. You can change this later.") {
                VStack(spacing: Theme.Spacing.s) {
                    ForEach(StructureAppetite.allCases, id: \.self) { option in
                        ChoiceCard(
                            title: OnboardingCopy.structureTitle(option),
                            subtitle: OnboardingCopy.structureBlurb(option),
                            isSelected: structure == option
                        ) { structure = option }
                    }
                }
            }
        case .tone:
            SurveyPage(title: "What voice keeps you going?", subtitle: "Your plans and reminders will sound like this.") {
                VStack(spacing: Theme.Spacing.s) {
                    ForEach(Tone.allCases, id: \.self) { option in
                        ChoiceCard(
                            title: option.displayName,
                            subtitle: OnboardingCopy.toneSample(option),
                            isSelected: tone == option
                        ) { tone = option }
                    }
                }
            }
        case .notifications:
            SurveyPage(title: "A daily nudge?", subtitle: "One quiet reminder with your next action — nothing else.") {
                VStack(spacing: Theme.Spacing.s) {
                    ChoiceCard(title: "Just one a day", subtitle: "A single next-action reminder, at a time you choose.", isSelected: notificationAppetite == .daily) {
                        notificationAppetite = .daily
                    }
                    ChoiceCard(title: "No reminders", subtitle: "I'll open the app on my own.", isSelected: notificationAppetite == .none) {
                        notificationAppetite = .none
                    }
                    if notificationAppetite == .daily {
                        HourPickerRow(hour: $notificationHour)
                            .padding(.top, Theme.Spacing.xs)
                    }
                }
            }
        case .notificationPermission: NotificationPermissionPage(hour: notificationHour)
        case .finish: FinishPage()
        }
    }

    // MARK: Actions

    private func toggleKind(_ kind: String) {
        if projectKinds.contains(kind) { projectKinds.remove(kind) } else { projectKinds.insert(kind) }
    }

    private func requestNotificationsThenAdvance() {
        isRequestingAuth = true
        Task {
            let center = UNUserNotificationCenter.current()
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            notificationsAuthorized = granted
            isRequestingAuth = false
            advance()
        }
    }

    private func finish() {
        let profile = profiles.first ?? {
            let created = UserProfile()
            modelContext.insert(created)
            return created
        }()
        profile.projectKinds = OnboardingCopy.projectKinds.filter { projectKinds.contains($0) }
        profile.structureAppetite = structure
        profile.tone = tone
        profile.notificationAppetite = notificationAppetite
        profile.notificationHour = notificationHour
        profile.notificationsAuthorized = notificationsAuthorized
        profile.onboardingComplete = true
        try? modelContext.save()

        // The shell reschedules on the next foreground transition only; without
        // this, a first-day opt-in gets no reminder until the second launch.
        NotificationScheduler.reschedule(context: modelContext)
        environment.analytics.track(.trialStarted())
        onComplete()
    }
}

// MARK: - Pages

private struct WelcomePage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Image(systemName: "lightbulb.max")
                    .font(.system(size: 40, weight: .regular))
                    .foregroundStyle(Theme.accent)
                Text("Ideas are easy.\nThis is for everything after.")
                    .font(Theme.Font.screenTitle)
                    .foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Capture every spark the moment it strikes, then turn the ones that matter into plans you actually finish.")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                ValueBullet(icon: "square.and.pencil", text: "Capture anywhere — text, voice, or a photo.")
                ValueBullet(icon: "list.bullet.rectangle", text: "Plans that fit the project — a quick checklist or full milestones.")
                ValueBullet(icon: "sun.max", text: "One next action every day, so momentum never stalls.")
            }
            .padding(.top, Theme.Spacing.s)
        }
    }
}

private struct ValueBullet: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 34, height: 34)
                .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
            Text(text)
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SurveyPage<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Text(title)
                    .font(Theme.Font.title)
                    .foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
        }
    }
}

private struct NotificationPermissionPage: View {
    let hour: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            Image(systemName: "bell.badge")
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Text("One gentle nudge a day")
                    .font(Theme.Font.title)
                    .foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Around \(OnboardingCopy.hourLabel(hour)) we'll send a single reminder with your next action — and nothing else. Turn it off anytime in Settings.")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Tap Allow on the next prompt to switch it on.")
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct FinishPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            Image(systemName: "checkmark.seal")
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(Theme.success)
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Text("You're all set.")
                    .font(Theme.Font.screenTitle)
                    .foregroundStyle(Theme.primaryText)
                Text("Start with your own idea — tap the + button anytime — or browse the Library for a ready-made starter plan.")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                ValueBullet(icon: "plus.circle", text: "Capture an idea — it lands in your Idea Space to triage later.")
                ValueBullet(icon: "books.vertical", text: "Or open the Library and start from a proven plan.")
            }
        }
    }
}

// MARK: - Controls

private struct ProgressDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == current ? Theme.accent : Theme.fill)
                    .frame(width: i == current ? 18 : 6, height: 6)
                    .animation(.easeInOut(duration: 0.2), value: current)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(min(current, count - 1) + 1) of \(count)")
    }
}

private struct ChipCloud: View {
    let options: [String]
    let selection: Set<String>
    let onToggle: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Theme.Spacing.s)], alignment: .leading, spacing: Theme.Spacing.s) {
            ForEach(options, id: \.self) { option in
                SelectChip(label: option, isSelected: selection.contains(option)) { onToggle(option) }
            }
        }
    }
}

private struct SelectChip: View {
    let label: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isSelected ? Theme.accent : Theme.tertiaryText)
                Text(label)
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s)
            .background(isSelected ? Theme.accentSoft : Theme.fill, in: Capsule())
            .overlay(
                Capsule().strokeBorder(isSelected ? Theme.accent.opacity(0.4) : .clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct ChoiceCard: View {
    let title: String
    let subtitle: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Theme.Spacing.m) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isSelected ? Theme.accent : Theme.tertiaryText)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(title)
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .font(Theme.Font.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Theme.accentSoft : Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .strokeBorder(isSelected ? Theme.accent.opacity(0.5) : Theme.separator, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title). \(subtitle)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct HourPickerRow: View {
    @Binding var hour: Int

    var body: some View {
        HStack {
            Text("Reminder time")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.primaryText)
            Spacer()
            Picker("Reminder time", selection: $hour) {
                ForEach(0..<24, id: \.self) { h in
                    Text(OnboardingCopy.hourLabel(h)).tag(h)
                }
            }
            .pickerStyle(.menu)
            .tint(Theme.accent)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: 1)
        )
    }
}

// MARK: - Copy

private enum OnboardingCopy {
    /// Stored verbatim on `UserProfile.projectKinds` — they feed AI prompt tuning.
    static let projectKinds = ProjectKinds.all

    static func structureTitle(_ appetite: StructureAppetite) -> String {
        switch appetite {
        case .light: "Light"
        case .balanced: "Balanced"
        case .detailed: "Detailed"
        }
    }

    static func structureBlurb(_ appetite: StructureAppetite) -> String {
        switch appetite {
        case .light: "Just the essentials — a short checklist to get moving."
        case .balanced: "A clear plan with the key steps grouped sensibly."
        case .detailed: "Every step spelled out, with milestones and effort estimates."
        }
    }

    /// A one-line sample sentence written in each voice.
    static func toneSample(_ tone: Tone) -> String {
        switch tone {
        case .cheerleader: "“Yes! First win of the day — go get it.”"
        case .coach: "“Nice progress. Next up: line up your materials.”"
        case .drillSergeant: "“No excuses. Tape the trim now. Move.”"
        case .justTheFacts: "“Next: cut in the edges. Est. 75 min.”"
        }
    }

    static func hourLabel(_ hour: Int) -> String {
        var comps = DateComponents()
        comps.hour = hour
        let date = Calendar.current.date(from: comps) ?? Date.now
        return date.formatted(.dateTime.hour())
    }
}

#if DEBUG
#Preview("Onboarding") {
    let env = AppEnvironment.preview()
    return OnboardingRootView(onComplete: {})
        .environment(env)
        .modelContainer(env.modelContainer)
}
#endif
