import WidgetKit
import SwiftUI
import IdeaSpaceCore

// Thin WidgetKit shell (design §4). All data assembly lives in
// IdeaSpaceCore.WidgetSnapshotProvider; this file is timeline glue + views.
// Static configuration only — no AppIntent configuration.

@main
struct IdeaSpaceWidgetBundle: WidgetBundle {
    var body: some Widget {
        NextActionWidget()
    }
}

struct NextActionEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot

    /// Gallery/preview sample — no store access.
    static let sample = NextActionEntry(
        date: .now,
        snapshot: WidgetSnapshot(streak: 3, items: [
            WidgetActionItem(actionTitle: "Buy post mix", projectTitle: "Fix the fence"),
            WidgetActionItem(actionTitle: "Sand the rails", projectTitle: "Deck refresh"),
            WidgetActionItem(actionTitle: "Prime the frames", projectTitle: "Paint the hallway"),
        ])
    )
}

struct NextActionProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextActionEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (NextActionEntry) -> Void) {
        completion(context.isPreview ? .sample : Self.currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextActionEntry>) -> Void) {
        let entry = Self.currentEntry()
        // Hourly refresh is plenty; the app also calls
        // WidgetCenter.reloadAllTimelines() on relevant writes.
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: .now)
            ?? Date.now.addingTimeInterval(3600)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private static func currentEntry() -> NextActionEntry {
        guard let container = try? Persistence.modelContainer() else {
            return NextActionEntry(date: .now, snapshot: WidgetSnapshotProvider.empty)
        }
        return NextActionEntry(date: .now, snapshot: WidgetSnapshotProvider.snapshot(container: container))
    }
}

struct NextActionWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextActionWidget", provider: NextActionProvider()) { entry in
            NextActionWidgetView(entry: entry)
        }
        .configurationDisplayName("Next Action")
        .description("Your next step, one glance away.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Views

struct NextActionWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NextActionEntry

    var body: some View {
        content
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(URL(string: "ideaspace://today"))
    }

    @ViewBuilder private var content: some View {
        if entry.snapshot.hasContent {
            switch family {
            case .systemMedium: MediumContent(snapshot: entry.snapshot)
            default: SmallContent(snapshot: entry.snapshot)
            }
        } else {
            EmptyContent()
        }
    }
}

private struct SmallContent: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StreakBadge(streak: snapshot.streak)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Spacer(minLength: 0)
            if let top = snapshot.topItem {
                Text(top.actionTitle)
                    .font(.headline)
                    .lineLimit(2)
                Text(top.projectTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct MediumContent: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Today").font(.headline)
                Spacer()
                StreakBadge(streak: snapshot.streak)
            }
            ForEach(Array(snapshot.items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.actionTitle)
                        .font(.subheadline)
                        .lineLimit(1)
                    Text(item.projectTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Link(destination: URL(string: "ideaspace://capture")!) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.tint)
                }
            }
        }
    }
}

private struct EmptyContent: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Capture your first idea")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct StreakBadge: View {
    let streak: Int

    var body: some View {
        if streak > 0 {
            Label("\(streak)", systemImage: "flame.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
        }
    }
}
