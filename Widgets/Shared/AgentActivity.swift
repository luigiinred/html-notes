#if os(iOS)
import ActivityKit
import Foundation

struct AgentActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var step: String
        var steps: Int
        var started: Date
        var finished: Date?
    }

    var request: String
    var engine: String
}
#endif
