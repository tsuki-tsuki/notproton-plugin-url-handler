import AppKit
import Darwin
import CoreServices
import CryptoKit

enum BridgeError: String, Error {
    case invalidConfig = "The route configuration is invalid."
    case unknownScheme = "This URL scheme has no configured route."
    case noSession = "No matching Wine session is ready."
    case multipleSessions = "More than one matching Wine session is running."
    case conflictingScheme = "A URL scheme is already assigned to another game or application."
    case registration = "macOS did not select the URL handler for a configured scheme."
    case transport = "Could not communicate with the Wine session."
    case delivery = "The session could not start the Windows URL handler."
}

let fm = FileManager.default
let env = ProcessInfo.processInfo.environment
let root = URL(fileURLWithPath: env["NP_URL_ROOT"] ??
    (Bundle.main.bundleURL.pathExtension == "app"
        ? Bundle.main.bundleURL.deletingLastPathComponent()
        : fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/notproton/plugins/url-bridge")).path)
let sessions = root.appendingPathComponent("sessions")
let maximumURLBytes = 16_384

func routes() throws -> [String: Route] {
    let data = try Data(contentsOf: root.appendingPathComponent("routes.json"))
    return try RouteConfiguration.decode(data)
}

func route(for value: String) throws -> Route {
    guard value.utf8.count <= maximumURLBytes,
          !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
          let url = URLComponents(string: value), let scheme = url.scheme?.lowercased(),
          let route = try routes()[scheme] else { throw BridgeError.unknownScheme }
    return route
}

func withAddress<T>(_ path: String, _ operation: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
    var address = sockaddr_un()
    let bytes = path.utf8CString
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw BridgeError.transport }
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) }) }
    let length = socklen_t(address.sun_len)
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { operation($0, length) }
    }
}

func configure(_ fd: Int32) {
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    var enabled: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
}

func sendAll(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { bytes in
        var offset = 0
        while offset < bytes.count {
            let count = send(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return false }
            offset += count
        }
        return true
    }
}

func readURL(_ fd: Int32) throws -> String {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while data.count <= maximumURLBytes {
        let count = recv(fd, &buffer, buffer.count, 0)
        if count == 0, let value = String(data: data, encoding: .utf8) { return value }
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { break }
        data.append(contentsOf: buffer.prefix(count))
    }
    throw BridgeError.transport
}

func sessionSocket(_ route: Route) throws -> String? {
    let files = (try? fm.contentsOfDirectory(at: sessions, includingPropertiesForKeys: nil)) ?? []
    let paths = files.compactMap { file -> String? in
        let name = file.lastPathComponent.split(separator: ".", omittingEmptySubsequences: false)
        guard name.count == 2, name[0] == route.appID, let pid = Int32(name[1]), pid > 1,
              kill(pid, 0) == 0, let path = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        if let record = try? JSONDecoder().decode(SessionRegistration.self, from: Data(path.utf8)) {
            if let prefix = route.prefix,
               RouteConfiguration.canonicalPrefix(prefix) != record.prefix { return nil }
            return record.socket
        }
        // Legacy registrations carry only a socket path, so cannot prove an exact prefix.
        return route.prefix == nil ? path : nil
    }
    guard paths.count < 2 else { throw BridgeError.multipleSessions }
    return paths.first
}

func deliver(_ value: String, allowLaunch: Bool) throws {
    let route = try route(for: value)
    var launched = false
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(45))
    repeat {
        if let path = try sessionSocket(route) {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw BridgeError.transport }
            defer { close(fd) }
            configure(fd)
            if try withAddress(path, { connect(fd, $0, $1) }) == 0 {
                guard sendAll(fd, Data(value.utf8)), shutdown(fd, SHUT_WR) == 0 else { throw BridgeError.transport }
                var ack: UInt8 = 0
                guard recv(fd, &ack, 1, 0) == 1 else { throw BridgeError.transport }
                guard ack == 1 else { throw BridgeError.delivery }
                return
            }
        }
        guard allowLaunch, route.launchOnDemand else { break }
        if !launched {
            guard NSWorkspace.shared.open(URL(string: "steam://rungameid/\(route.launchID)")!) else {
                throw BridgeError.noSession
            }
            launched = true
        }
        Thread.sleep(forTimeInterval: 0.25)
    } while clock.now < deadline
    throw BridgeError.noSession
}

func runHandler(value: String, loader: String, prefix: String) throws {
    let process = Process()
    let arguments = ["start.exe", value]
    if loader.contains("/x86_64-unix/") {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/arch")
        process.arguments = ["-x86_64", loader] + arguments
    } else {
        process.executableURL = URL(fileURLWithPath: loader)
        process.arguments = arguments
    }
    var childEnv = env.filter { key, _ in
        !key.hasPrefix("DYLD_") && !key.hasPrefix("STEAM_DYLD_") &&
        !key.hasPrefix("NOTPROTON_PLUGIN_") && !key.hasPrefix("NOTPROTON_OVERLAY_") &&
        !["NP_URL_PLUGIN", "NOTPROTON_GAME_LOADER", "NOTPROTON_FEATURE_DYLIBS", "WINEDLLPATH"].contains(key)
    }
    childEnv["WINEPREFIX"] = prefix
    childEnv["WINELOADER"] = loader
    process.environment = childEnv
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
}

func serve(parent: Int32, loader: String, prefix: String) throws {
    let prefixURL = URL(fileURLWithPath: prefix)
    let appID = [env["STEAM_COMPAT_APP_ID"], env["SteamAppId"], prefixURL.deletingLastPathComponent().lastPathComponent]
        .compactMap { $0 }.first(where: { candidate in UInt32(candidate).map { $0 > 0 && String($0) == candidate } ?? false })
    guard let appID, parent > 1, fm.isExecutableFile(atPath: loader),
          try routes().values.contains(where: { $0.appID == appID }) else { return }
    guard kill(parent, 0) == 0, prefix.hasPrefix("/"), loader.hasPrefix("/") else { return }
    umask(0o077)
    try fm.createDirectory(at: sessions, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let identity = URL(fileURLWithPath: prefix).resolvingSymlinksInPath().standardizedFileURL.path
    let digest = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    let leases = sessions.appendingPathComponent("leases/\(appID)-\(digest)")
    try fm.createDirectory(at: leases, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let gate = open(leases.appendingPathComponent(".gate").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard gate >= 0 else { throw BridgeError.transport }
    defer { close(gate) }
    guard flock(gate, LOCK_EX) == 0 else { throw BridgeError.transport }
    // The gate serializes attachment against the last listener's final cleanup.
    try Data().write(to: leases.appendingPathComponent(String(parent)), options: .atomic)
    let owner = open(leases.appendingPathComponent(".owner").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard owner >= 0 else { throw BridgeError.transport }
    defer { close(owner) }
    if flock(owner, LOCK_EX | LOCK_NB) != 0 {
        guard errno == EWOULDBLOCK else { throw BridgeError.transport }
        return // Existing listener now owns this process's lease.
    }
    var template = Array("/tmp/npurl.XXXXXX".utf8CString)
    guard let directory = mkdtemp(&template) else { throw BridgeError.transport }
    let temporary = String(cString: directory)
    defer { try? fm.removeItem(atPath: temporary) }
    let path = temporary + "/socket"
    let server = socket(AF_UNIX, SOCK_STREAM, 0)
    guard server >= 0 else { throw BridgeError.transport }
    defer { close(server) }
    configure(server)
    guard try withAddress(path, { bind(server, $0, $1) }) == 0, listen(server, 4) == 0 else {
        throw BridgeError.transport
    }
    signal(SIGTERM, SIG_IGN)
    let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
    let stopped = DispatchSemaphore(value: 0)
    termination.setEventHandler { stopped.signal() }
    termination.resume()
    defer { termination.cancel() }

    let registration = sessions.appendingPathComponent("\(appID).\(getpid())")
    try JSONEncoder().encode(SessionRegistration(socket: path, prefix: identity)).write(to: registration, options: .atomic)
    defer { _ = flock(gate, LOCK_EX); try? fm.removeItem(at: registration) }

    guard flock(gate, LOCK_UN) == 0 else { throw BridgeError.transport }
    while stopped.wait(timeout: .now()) == .timedOut {
        guard flock(gate, LOCK_EX) == 0 else { throw BridgeError.transport }
        var living = false
        for file in try fm.contentsOfDirectory(at: leases, includingPropertiesForKeys: nil) {
            guard let pid = Int32(file.lastPathComponent), pid > 1 else { continue }
            if kill(pid, 0) == 0 { living = true }
            else { try? fm.removeItem(at: file) }
        }
        // Keep the gate locked while defers remove registration and release ownership.
        // A simultaneous attachment then starts a new listener instead of being lost.
        if !living { break }
        guard flock(gate, LOCK_UN) == 0 else { throw BridgeError.transport }
        var ready = pollfd(fd: server, events: Int16(POLLIN), revents: 0)
        let result = poll(&ready, 1, 500)
        if result == 0 || (result < 0 && errno == EINTR) { continue }
        guard result > 0, ready.revents == Int16(POLLIN) else { break }
        let fd = accept(server, nil, nil)
        if fd < 0 { break }
        configure(fd)
        do {
            let value = try readURL(fd)
            let route = try route(for: value)
            guard route.appID == appID, route.prefix.map({ RouteConfiguration.canonicalPrefix($0) == identity }) ?? true else { throw BridgeError.delivery }
            try runHandler(value: value, loader: loader, prefix: prefix)
            _ = sendAll(fd, Data([1]))
        } catch {
            _ = sendAll(fd, Data([0]))
        }
        close(fd)
    }
}

final class BridgeApp: NSObject, NSApplicationDelegate {
    var pending = 0
    let deliveryQueue = DispatchQueue(label: "notproton.url-handler.delivery")
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
            if pending == 0 { NSApp.terminate(nil) }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            pending += 1
            deliveryQueue.async { [self] in
                var message: String?
                do { try deliver(url.absoluteString, allowLaunch: true) }
                catch { message = (error as? BridgeError)?.rawValue ?? BridgeError.invalidConfig.rawValue }
                DispatchQueue.main.async { [self, message] in
                    if let message {
                        let alert = NSAlert()
                        alert.messageText = "NotProton URL Handler"
                        alert.informativeText = message
                        NSApp.activate(ignoringOtherApps: true)
                        let timer = Timer(timeInterval: 5, repeats: false) { _ in NSApp.stopModal() }
                        RunLoop.main.add(timer, forMode: .modalPanel)
                        alert.runModal()
                        timer.invalidate()
                        alert.window.orderOut(nil)
                    }
                    pending -= 1
                    if pending == 0 { NSApp.terminate(nil) }
                }
            }
        }
    }
}

func writePlist(_ schemes: [String], to destination: URL) throws {
    let info: [String: Any] = [
        "CFBundleIdentifier": "local.notproton.plugin.url-handler",
        "CFBundleExecutable": "url-handler",
        "CFBundleName": "NotProton URL Handler",
        "CFBundlePackageType": "APPL",
        "CFBundleVersion": "1",
        "LSUIElement": true,
        "CFBundleURLTypes": [
            ["CFBundleURLName": "NotProton plugin callbacks", "CFBundleTypeRole": "Viewer",
             "CFBundleURLSchemes": schemes]
        ]
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    try data.write(to: destination, options: .atomic)
}

func register(_ bundle: URL, schemes: [String]) throws {
    guard LSRegisterURL(bundle as CFURL, true) == noErr else { throw BridgeError.registration }
    for scheme in schemes {
        let probe = URL(string: scheme + ":registration-check")!
        if NSWorkspace.shared.urlForApplication(toOpen: probe)?.resolvingSymlinksInPath().path == bundle.path {
            continue
        }
        var success: Bool?
        NSWorkspace.shared.setDefaultApplication(at: bundle, toOpenURLsWithScheme: scheme) { error in
            DispatchQueue.main.async { success = error == nil }
        }
        let deadline = Date().addingTimeInterval(60)
        while success == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        guard success == true,
              NSWorkspace.shared.urlForApplication(toOpen: probe)?.resolvingSymlinksInPath().path == bundle.path
        else { throw BridgeError.registration }
    }
}

let registry = root.appendingPathComponent("routes.json")
let pendingRegistry = root.appendingPathComponent("pending-routes.json")
let bridge = root.appendingPathComponent("NotProton URL Handler.app").resolvingSymlinksInPath()
let bridgeBinary = bridge.appendingPathComponent("Contents/MacOS/url-handler")
let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

func withRegistryLock(_ operation: () throws -> Void) throws {
    let lock = open(root.appendingPathComponent(".registry-lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard lock >= 0 else { throw BridgeError.registration }
    defer { close(lock) }
    // Manager holds this same lock across backup, payload installation and rollback.
    // Only its direct command child may use the private transaction lease.
    let lease = env["NP_URL_REGISTRY_LEASE"]
    let owner = lease?.split(separator: ":").first.flatMap { Int32($0) }
    let inherited = owner == getppid() && lease != nil &&
        (try? String(contentsOf: root.appendingPathComponent(".registry-lock"), encoding: .utf8)) == lease
    guard inherited || flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw BridgeError.registration }
    try operation()
}

func readRegistry(_ file: URL) throws -> [String: Route] {
    guard fm.fileExists(atPath: file.path) else { return [:] }
    return try RouteConfiguration.decode(Data(contentsOf: file))
}

func encodeRegistry(_ routes: [String: Route]) throws -> Data {
    return try RouteConfiguration.encode(routes)
}

func isPending() -> Bool {
    fm.fileExists(atPath: pendingRegistry.path)
}

func saveRoute(id: String, value: String) throws {
    let settings = value.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
    guard let app = UInt32(id), app > 0, String(app) == id, settings.count >= 2,
          ["0", "1"].contains(settings[0]), ["0", "1"].contains(settings[1]) else {
        throw BridgeError.invalidConfig
    }
    let rawSchemes = settings.count == 3 ? String(settings[2]) : ""
    let schemes = Set(rawSchemes.lowercased().split(whereSeparator: { $0 == "," || $0.isWhitespace }))
    guard schemes.count <= 32, schemes.allSatisfy({
        $0.range(of: #"^[a-z][a-z0-9+.-]{0,62}$"#, options: .regularExpression) != nil &&
        !["http", "https", "file", "steam"].contains($0)
    }) else { throw BridgeError.invalidConfig }
    let original = try readRegistry(registry)
    var desired = try isPending() ? readRegistry(pendingRegistry) : original
    desired = desired.filter { $0.value.appID != id }
    if settings[0] == "1" {
        let launchID = app >= 0x8000_0000 ? (UInt64(app) << 32) | 0x0200_0000 : UInt64(app)
        for scheme in schemes.map(String.init) {
            guard desired[scheme] == nil else { throw BridgeError.conflictingScheme }
            desired[scheme] = Route(
                appID: id, launchID: String(launchID), launchOnDemand: settings[1] == "1", prefix: original[scheme]?.appID == id ? original[scheme]?.prefix : nil
            )
        }
    }
    let data = try encodeRegistry(desired)
    let applied = try encodeRegistry(original)
    let registryData = try? Data(contentsOf: registry)
    let registryIsCurrent = registryData == nil || registryData == applied
    if data == applied, registryIsCurrent, !fm.fileExists(atPath: root.appendingPathComponent("sync-failed").path) {
        if isPending() { try fm.removeItem(at: pendingRegistry) }
    } else {
        try data.write(to: pendingRegistry, options: .atomic)
    }
}

func runTool(_ command: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: command)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw BridgeError.registration }
}

func declaredSchemes() -> [String] {
    let info = bridge.appendingPathComponent("Contents/Info.plist")
    guard let data = try? Data(contentsOf: info),
          let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          let types = plist["CFBundleURLTypes"] as? [[String: Any]] else { return [] }
    return types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
}

func unregisterBridge() throws {
    guard fm.fileExists(atPath: bridge.path) else { return }
    let schemes = declaredSchemes()
    let bridgeSelected = { (scheme: String) in
        NSWorkspace.shared.urlForApplication(toOpen: URL(string: scheme + ":registration-check")!)?
            .resolvingSymlinksInPath().path == bridge.path
    }
    do {
        try runTool(lsregister, ["-u", bridge.path])
    } catch {
        if schemes.contains(where: bridgeSelected) { throw error }
    }
}

func syncRoutes(allowTakeover: Bool = false) throws {
    guard isPending() else { return }
    let desired = try readRegistry(pendingRegistry)
    let applied = (try? readRegistry(registry)) ?? [:]
    let schemes = desired.keys.sorted()
    if !allowTakeover {
        for scheme in schemes {
            if let existing = NSWorkspace.shared.urlForApplication(toOpen: URL(string: scheme + ":registration-check")!),
               existing.resolvingSymlinksInPath().path != bridge.path { throw BridgeError.conflictingScheme }
        }
    }
    if schemes.isEmpty {
        try unregisterBridge()
        if fm.fileExists(atPath: bridge.path) { try fm.removeItem(at: bridge) }
    } else if Set(schemes) != Set(applied.keys) || Set(schemes) != Set(declaredSchemes()) || !fm.fileExists(atPath: bridgeBinary.path) || (try? Data(contentsOf: root.appendingPathComponent("url-handler"))) != (try? Data(contentsOf: bridgeBinary)) {
        let stage = root.appendingPathComponent(".bridge-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: stage) }
        let app = stage.appendingPathComponent(bridge.lastPathComponent, isDirectory: true)
        let binary = app.appendingPathComponent("Contents/MacOS/url-handler")
        try fm.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        let installed = root.appendingPathComponent("url-handler")
        try fm.copyItem(at: fm.fileExists(atPath: installed.path) ? installed : bridgeBinary, to: binary)
        try writePlist(schemes, to: app.appendingPathComponent("Contents/Info.plist"))
        try runTool("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        if fm.fileExists(atPath: bridge.path) {
            try unregisterBridge()
            _ = try fm.replaceItemAt(bridge, withItemAt: app)
        } else {
            try fm.moveItem(at: app, to: bridge)
        }
        try register(bridge, schemes: schemes)
    } else {
        try register(bridge, schemes: schemes)
    }
    try encodeRegistry(desired).write(to: registry, options: .atomic)
    try fm.removeItem(at: pendingRegistry)
}


func applyConfiguration(_ desired: [String: Route], allowTakeover: Bool) throws {
    try RouteConfiguration.validate(desired)
    if !allowTakeover {
        for scheme in desired.keys {
            if let existing = NSWorkspace.shared.urlForApplication(toOpen: URL(string: scheme + ":registration-check")!),
               existing.resolvingSymlinksInPath().path != bridge.path { throw BridgeError.conflictingScheme }
        }
    }
    let oldRegistry = try? Data(contentsOf: registry)
    let oldPending = try? Data(contentsOf: pendingRegistry)
    let backup = root.appendingPathComponent(".apply-backup-" + UUID().uuidString)
    let hadApp = fm.fileExists(atPath: bridge.path)
    if hadApp { try fm.copyItem(at: bridge, to: backup) }
    defer { try? fm.removeItem(at: backup) }
    do {
        try encodeRegistry(desired).write(to: pendingRegistry, options: .atomic)
        try syncRoutes(allowTakeover: allowTakeover)
        try? fm.removeItem(at: root.appendingPathComponent("sync-failed"))
    } catch {
        // Retain the last valid configuration even when macOS registration fails.
        if let oldRegistry { try? oldRegistry.write(to: registry, options: .atomic) }
        else { try? fm.removeItem(at: registry) }
        if let oldPending { try? oldPending.write(to: pendingRegistry, options: .atomic) }
        else { try? fm.removeItem(at: pendingRegistry) }
        try? unregisterBridge()
        try? fm.removeItem(at: bridge)
        if hadApp {
            try? fm.copyItem(at: backup, to: bridge)
            _ = LSRegisterURL(bridge as CFURL, true)
        }
        try? Data("1".utf8).write(to: root.appendingPathComponent("sync-failed"), options: .atomic)
        throw error
    }
}


do {
    let args = CommandLine.arguments
    if args.count == 4, let parent = Int32(args[1]) {
        try serve(parent: parent, loader: args[2], prefix: args[3])
    } else if args.count == 3, args[1] == "--deliver" {
        try deliver(args[2], allowLaunch: false)
    } else if (args.count == 3 || args.count == 4), args[1] == "--apply-config" {
        guard args.count == 3 || args[3] == "--takeover" else { throw BridgeError.invalidConfig }
        let desired = try RouteConfiguration.decode(Data(contentsOf: URL(fileURLWithPath: args[2])))
        try withRegistryLock { try applyConfiguration(desired, allowTakeover: args.count == 4) }
    } else if args.count == 3, args[1] == "--write-routes" {
        try encodeRegistry(routes()).write(to: URL(fileURLWithPath: args[2]), options: .atomic)
    } else if args.count == 3, args[1] == "--write-plist" {
        try writePlist(routes().keys.sorted(), to: URL(fileURLWithPath: args[2]))
    } else if args.count == 3, args[1] == "--register" {
        try register(URL(fileURLWithPath: args[2], isDirectory: true).resolvingSymlinksInPath(), schemes: routes().keys.sorted())
    } else if args.count == 4, args[1] == "--save-route" {
        try withRegistryLock { try saveRoute(id: args[2], value: args[3]) }
    } else if args.count == 2, args[1] == "--pending" {
        exit(isPending() ? 0 : 1)
    } else if args.count == 2, args[1] == "--sync" {
        try withRegistryLock {
            let failure = root.appendingPathComponent("sync-failed")
            do {
                try syncRoutes()
                if fm.fileExists(atPath: failure.path) { try fm.removeItem(at: failure) }
            } catch {
                try? Data("1".utf8).write(to: failure, options: .atomic)
                throw error
            }
        }
    } else if args.count == 2, args[1] == "--unregister" {
        try withRegistryLock { try unregisterBridge() }
    } else if args.count == 3, args[1] == "--default-handler", let url = URL(string: args[2]) {
        print(NSWorkspace.shared.urlForApplication(toOpen: url)?.path ?? "no default handler")
    } else if args.count == 1 {
        let app = NSApplication.shared
        let delegate = BridgeApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    } else {
        exit(2)
    }
} catch {
    fputs(((error as? BridgeError)?.rawValue ?? BridgeError.invalidConfig.rawValue) + "\n", stderr)
    exit(1)
}
