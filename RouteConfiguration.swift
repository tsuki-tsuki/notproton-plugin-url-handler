import Foundation

struct RouteConfigurationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
enum RouteConfiguration {
    static func canonicalPrefix(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }
    static func validate(_ routes: [String: Route]) throws {
        for (scheme, route) in routes {
            guard scheme.range(of: #"^[a-z][a-z0-9+.-]{0,62}$"#, options: .regularExpression) != nil,
                  !["http", "https", "file", "steam"].contains(scheme),
                  UInt32(route.appID).map({ $0 > 0 && String($0) == route.appID }) == true,
                  UInt64(route.launchID).map({ $0 > 0 && String($0) == route.launchID }) == true
            else { throw RouteConfigurationError(message: "Use a custom URL scheme and a valid Steam target.") }
            if let prefix = route.prefix {
                guard prefix.hasPrefix("/"), !prefix.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
                else { throw RouteConfigurationError(message: "Select an absolute Wine prefix path.") }
            }
        }
    }
    static func decode(_ data: Data) throws -> [String: Route] {
        let result = try JSONDecoder().decode([String: Route].self, from: data)
        try validate(result)
        return result
    }
    static func encode(_ routes: [String: Route]) throws -> Data {
        try validate(routes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(routes)
    }
}
