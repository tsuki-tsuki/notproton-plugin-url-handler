import Foundation

struct GameTarget: Identifiable, Hashable, Sendable {
    let appID: String
    let launchID: String
    let name: String
    let prefix: String?
    let library: String
    var id: String { appID + "#" + (prefix ?? library) }
}
struct DiscoveryResult: Sendable {
    var targets: [GameTarget]
    var warnings: [String]
}
struct ManagerSnapshot: Sendable {
    var routes: [String: Route]
    var installed: Bool
    var needsRepair: Bool
    var activeSessions: Int
    var associations: [String: String]
    var descriptorCustomized: Bool = false
    var backupDirectory: String = ""
    var configurationWarning: String? = nil
}
