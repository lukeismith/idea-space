import WidgetKit
import SwiftUI

// Wave D replaces this with the shared-store next-action widget + capture
// deep link. This stub keeps the target compiling from day one.

@main
struct IdeaSpaceWidgetBundle: WidgetBundle {
    var body: some Widget {
        NextActionWidget()
    }
}

struct NextActionEntry: TimelineEntry {
    let date: Date
    let title: String
}

struct NextActionProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextActionEntry {
        NextActionEntry(date: .now, title: "Open idea-space")
    }
    func getSnapshot(in context: Context, completion: @escaping (NextActionEntry) -> Void) {
        completion(placeholder(in: context))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<NextActionEntry>) -> Void) {
        completion(Timeline(entries: [placeholder(in: context)], policy: .never))
    }
}

struct NextActionWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextActionWidget", provider: NextActionProvider()) { entry in
            Text(entry.title)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Next Action")
        .description("Your next step, one glance away.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
