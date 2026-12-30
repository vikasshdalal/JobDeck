import ActivityKit
import SwiftUI
import WidgetKit

@main struct PocketLive: Widget {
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
