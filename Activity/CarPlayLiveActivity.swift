import ActivityKit
import SwiftUI
import WidgetKit

@main
struct CarPlayActivityBundle: WidgetBundle {
    var body: some Widget { CarPlayLiveActivity() }
}

struct CarPlayLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CarPlayActivityAttributes.self) { context in
            HStack(spacing: 14) {
                Image(systemName: "display").font(.title).foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 5) {
                    Text("ford carplay").font(.headline)
                    Text(context.state.phase).font(.subheadline)
                    Text(context.state.instrument + " · " + context.state.music).font(.caption).foregroundStyle(.secondary)
                    Text(context.state.bluetooth).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(context.attributes.startedAt, style: .timer).font(.caption.monospacedDigit())
            }
            .padding(16)
            .activityBackgroundTint(Color(red: 0.05, green: 0.1, blue: 0.15))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("ford carplay", systemImage: "display").font(.headline).foregroundStyle(.cyan)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.startedAt, style: .timer).font(.caption.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.phase).font(.subheadline)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 5) {
                        Text(context.state.instrument + " · " + context.state.music).font(.caption)
                        Text(context.state.bluetooth).font(.caption2).foregroundStyle(.secondary)
                    }.padding(.top, 5)
                }
            } compactLeading: {
                Image(systemName: "display").foregroundStyle(.cyan)
            } compactTrailing: {
                Text("投屏").font(.caption2)
            } minimal: {
                Image(systemName: "display").foregroundStyle(.cyan)
            }
            .keylineTint(.cyan)
            .widgetURL(URL(string: "instrumentcast://session"))
        }
    }
}
