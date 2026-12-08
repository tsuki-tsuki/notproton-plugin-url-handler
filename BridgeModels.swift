import Foundation

struct Route: Codable, Equatable, Sendable {
    let appID: String
    let launchID: String
    let launchOnDemand: Bool
    var prefix: String? = nil
}

struct SessionRegistration: Codable, Sendable {
    let socket: String
    let prefix: String
}
