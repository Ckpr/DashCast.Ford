#if os(iOS) && !targetEnvironment(macCatalyst)
import ActivityKit
import Foundation

struct CarPlayActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phase: String
        var instrument: String
        var music: String
        var bluetooth: String
    }
    let sessionID: UUID
    let startedAt: Date
}
#endif
