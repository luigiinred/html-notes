#if os(iOS)
import ActivityKit
import SwiftUI
import WidgetKit

struct AgentActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentActivityAttributes.self) { context in
            AgentActivityLockScreen(context: context)
                .activityBackgroundTint(nil)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    AgentActivityIcon(done: context.state.finished != nil)
                        .font(.title2)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    AgentElapsed(state: context.state)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.request)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.step)
                            .font(.callout)
                            .lineLimit(2)
                        Text(context.state.finished == nil ? "\(context.attributes.engine) · \(context.state.steps) steps" : "Finished · \(context.state.steps) steps")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                AgentActivityIcon(done: context.state.finished != nil)
            } compactTrailing: {
                AgentElapsed(state: context.state)
                    .font(.caption2.monospacedDigit())
                    .frame(maxWidth: 44)
            } minimal: {
                AgentActivityIcon(done: context.state.finished != nil)
            }
            .keylineTint(.purple)
        }
    }
}

private struct AgentActivityLockScreen: View {
    let context: ActivityViewContext<AgentActivityAttributes>

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AgentActivityIcon(done: context.state.finished != nil)
                .font(.title2)
            VStack(alignment: .leading, spacing: 4) {
                Text(context.attributes.request)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(context.state.step)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            AgentElapsed(state: context.state)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }
}

private struct AgentActivityIcon: View {
    let done: Bool

    var body: some View {
        Image(systemName: done ? "checkmark.circle.fill" : "sparkles")
            .foregroundStyle(done ? .green : .purple)
    }
}

private struct AgentElapsed: View {
    let state: AgentActivityAttributes.ContentState

    var body: some View {
        if let finished = state.finished {
            Text(Duration.seconds(finished.timeIntervalSince(state.started)), format: .units(allowed: [.minutes, .seconds], width: .narrow))
        } else {
            Text(timerInterval: state.started...Date.distantFuture, countsDown: false)
                .multilineTextAlignment(.trailing)
        }
    }
}
#endif
