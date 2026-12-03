import Foundation
#if os(iOS)
import ActivityKit
import BackgroundTasks
import UIKit
#endif

/// Shows the running agent in the Dynamic Island and on the Lock Screen.
@MainActor
final class AgentLiveActivity {
    #if os(iOS)
    private var activity: Activity<AgentActivityAttributes>?
    private var state = AgentActivityAttributes.ContentState(step: "", steps: 0, started: .now)
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    #endif

    func start(request: String, engine: String) {
        #if os(iOS)
        finishNow()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Agent") { [weak self] in self?.endBackgroundTask() }
        AgentBackground.submit(title: String(request.prefix(60)))
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        state = .init(step: "Thinking…", steps: 0, started: .now)
        let attributes = AgentActivityAttributes(request: String(request.prefix(120)), engine: engine)
        activity = try? Activity.request(attributes: attributes, content: .init(state: state, staleDate: nil))
        #endif
    }

    func step(_ text: String) {
        #if os(iOS)
        guard let activity, !text.isEmpty else { return }
        AgentBackground.update(text)
        state.step = text
        state.steps += 1
        let content = ActivityContent(state: state, staleDate: nil)
        Task { await activity.update(content) }
        #endif
    }

    func finish(_ summary: String?) {
        #if os(iOS)
        AgentBackground.finish()
        defer { endBackgroundTask() }
        guard let activity else { return }
        state.step = summary.map { String($0.prefix(140)) } ?? "Done"
        state.finished = .now
        let content = ActivityContent(state: state, staleDate: nil)
        self.activity = nil
        Task { await activity.end(content, dismissalPolicy: .after(.now + 8)) }
        #endif
    }

    #if os(iOS)
    private func finishNow() {
        if let activity { Task { await activity.end(nil, dismissalPolicy: .immediate) } }
        activity = nil
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
    #endif
}

#if os(iOS)
/// Lets an agent turn keep running after the app leaves the screen, with the system's progress UI.
@MainActor
enum AgentBackground {
    nonisolated static let identifier = (Bundle.main.bundleIdentifier ?? "com.luigiinred.htmlnotes") + ".agent"
    private static var task: BGContinuedProcessingTask?
    static var onExpire: (() -> Void)?

    nonisolated static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask else { return task.setTaskCompleted(success: false) }
                task.progress.totalUnitCount = 100
                task.expirationHandler = { MainActor.assumeIsolated { onExpire?() } }
                Self.task = task
            }
        }
    }

    static func submit(title: String) {
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: "Thinking…")
        request.strategy = .fail
        try? BGTaskScheduler.shared.submit(request)
    }

    static func update(_ step: String) {
        guard let task else { return }
        task.updateTitle(task.title, subtitle: step)
        task.progress.completedUnitCount = min(task.progress.completedUnitCount + 10, 90)
    }

    static func finish() {
        task?.progress.completedUnitCount = 100
        task?.setTaskCompleted(success: true)
        task = nil
    }
}
#endif
