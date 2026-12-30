import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct PocketLive: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: PocketActivity.self) { context in
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Label("JOBDECK", systemImage: "waveform.path.ecg").tracking(2).foregroundStyle(Color.cyan)
          Spacer()
          if context.isStale { Text("STALE").foregroundStyle(Color.orange) }
          Text(context.state.date, style: .time)
        }.font(.caption.bold())
        HStack {
          ForEach(context.state.values) { value in
            VStack(alignment: .leading, spacing: 5) {
              Text(value.title.uppercased()).font(.caption2).foregroundStyle(.secondary)
              Text(value.reading).font(.title2.monospacedDigit().bold()).lineLimit(1)
                .minimumScaleFactor(0.5)
            }.frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }.foregroundStyle(.white).padding().activityBackgroundTint(
        Color(red: 0.02, green: 0.07, blue: 0.12)
      )
      .activitySystemActionForegroundColor(.cyan)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Label("Jobdeck", systemImage: "waveform.path.ecg").foregroundStyle(.cyan)
        }
        DynamicIslandExpandedRegion(.trailing) { Text(context.state.date, style: .time) }
        DynamicIslandExpandedRegion(.bottom) {
          HStack {
            if context.isStale { Text("Stale").foregroundStyle(.orange) }
            ForEach(context.state.values) { v in
              VStack {
                Text(v.title).font(.caption)
                Text(v.reading).bold()
              }.frame(maxWidth: .infinity)
            }
          }
        }
      } compactLeading: {
        Text(context.isStale ? "Old" : context.state.values.first?.title ?? "JD").font(.caption)
          .foregroundStyle(.cyan)
      } compactTrailing: {
        Text(context.state.values.first?.reading ?? "—").font(.caption.monospacedDigit())
      } minimal: {
        Image(systemName: context.isStale ? "clock" : "waveform.path.ecg").foregroundStyle(.cyan)
      }
    }
  }
}

struct SwitchPanel: AppIntent {
  static var title: LocalizedStringResource = "Switch Jobdeck metrics"
  func perform() async throws -> some IntentResult {
    let settings = UserDefaults.standard
    settings.set(!settings.bool(forKey: "resources"), forKey: "resources")
    WidgetCenter.shared.reloadTimelines(ofKind: "JobdeckCounts")
    return .result()
  }
}
struct CountsEntry: TimelineEntry {
  let date: Date
  let counts: PocketCounts?
  var resources = false
}
struct CountsProvider: TimelineProvider {
  func placeholder(in context: Context) -> CountsEntry {
    CountsEntry(
      date: .now,
      counts: PocketCounts(date: .now, priority: 2, issues: 0, pending: 1, cpu: 24, memory: 51))
  }
  func current() -> CountsEntry {
    CountsEntry(
      date: .now, counts: PocketCounts.read(),
      resources: UserDefaults.standard.bool(forKey: "resources"))
  }
  func getSnapshot(in context: Context, completion: @escaping (CountsEntry) -> Void) {
    completion(context.isPreview ? placeholder(in: context) : current())
  }
  func getTimeline(in context: Context, completion: @escaping (Timeline<CountsEntry>) -> Void) {
    let first = current()
    var entries = [first]
    if let row = first.counts {
      entries.append(CountsEntry(date: row.date.addingTimeInterval(601), counts: nil))
    }
    completion(Timeline(entries: entries, policy: .after(Date().addingTimeInterval(900))))
  }
}
struct CountsWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "JobdeckCounts", provider: CountsProvider()) { entry in
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Label("JOBDECK", systemImage: "waveform.path.ecg").font(.caption.bold()).foregroundStyle(
            .cyan)
          Spacer()
          Button(intent: SwitchPanel()) { Image(systemName: "arrow.triangle.swap") }
            .accessibilityLabel("Switch data")
        }
        if let v = entry.counts, !v.expired {
          HStack {
            if entry.resources {
              metric("CPU %", v.cpu)
              metric("RAM %", v.memory)
            } else {
              metric("Priorities", v.priority)
              metric("Issues", v.issues)
              metric("Approvals", v.pending)
            }
          }.privacySensitive()
          Text(v.date, style: .relative).font(.caption2)
        } else {
          Text("Open Pocket to share a fresh snapshot.").font(.callout)
        }
      }.containerBackground(Color(red: 0.02, green: 0.07, blue: 0.12), for: .widget)
        .foregroundStyle(.white)
    }.configurationDisplayName("Jobdeck priorities").description(
      "Switch between approvals and Mac resources."
    ).supportedFamilies([.systemMedium])
  }
  func metric(_ title: String, _ number: Int?) -> some View {
    VStack(alignment: .leading) {
      Text(title).font(.caption2)
      Text(number.map(String.init) ?? "—").font(.title2.bold().monospacedDigit())
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}
@main struct PocketWidgets: WidgetBundle {
  var body: some Widget {
    CountsWidget()
    PocketLive()
  }
}
