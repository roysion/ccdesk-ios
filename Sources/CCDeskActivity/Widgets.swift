import ActivityKit
import SwiftUI
import WidgetKit

struct RunActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunActivityAttributes.self) { context in
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "terminal.fill")
                    .foregroundStyle(context.state.waiting ? .orange : .green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(context.state.status)
                        .font(.caption)
                    if !context.state.detail.isEmpty {
                        Text(context.state.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .padding(12)
            .activityBackgroundTint(Color.black.opacity(0.55))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: context.state.waiting ? "hand.raised.fill" : "terminal.fill")
                        .foregroundStyle(context.state.waiting ? .orange : .green)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.waiting ? "等你处理" : "运行中")
                        .font(.caption2)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.title).font(.caption.weight(.medium)).lineLimit(1)
                        if !context.state.detail.isEmpty {
                            Text(context.state.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: "terminal.fill")
                    .foregroundStyle(context.state.waiting ? .orange : .green)
            } compactTrailing: {
                Text(context.state.waiting ? "!" : "…")
                    .font(.caption2)
            } minimal: {
                Image(systemName: context.state.waiting ? "hand.raised.fill" : "terminal.fill")
            }
            .keylineTint(context.state.waiting ? .orange : .green)
        }
    }
}

@main
struct CcdtWidgets: WidgetBundle {
    var body: some Widget {
        RunActivityWidget()
    }
}
