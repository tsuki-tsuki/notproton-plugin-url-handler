import Foundation

/// Read-only discovery restricted to Steam's declared libraries and account shortcuts.
enum SteamDiscovery {
    private struct Known { var name: String; var shortcut: Bool }
    static func discover(steam: URL, notproton: URL) -> DiscoveryResult {
        let fm = FileManager.default
        var warnings: [String] = [], libraries = [steam.standardizedFileURL.resolvingSymlinksInPath()]
        func read(_ url: URL) -> Data? {
            do { return try Data(contentsOf: url) }
            catch { warnings.append("Cannot read \(url.path): \(error.localizedDescription)"); return nil }
        }
        let folders = steam.appendingPathComponent("steamapps/libraryfolders.vdf")
        if let data = read(folders) {
            do {
                let tree = try TextKV.parse(String(decoding: data, as: UTF8.self))
                if case let .object(entries)? = tree["libraryfolders"] {
                    for (key, value) in entries where UInt32(key) != nil {
                        let path: String?
                        switch value { case .string(let s): path = s; case .object(let o): path = o["path"]?.string }
                        if let path, !path.isEmpty {
                            let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
                            if !libraries.contains(url) { libraries.append(url) }
                        }
                    }
                }
            } catch { warnings.append("Malformed libraryfolders.vdf: \(error)") }
        }
        var shortcuts: [String: Known] = [:]
        let userdata = steam.appendingPathComponent("userdata")
        if fm.fileExists(atPath: userdata.path) {
            do {
                for account in try fm.contentsOfDirectory(at: userdata, includingPropertiesForKeys: nil) {
                    let file = account.appendingPathComponent("config/shortcuts.vdf")
                    guard fm.fileExists(atPath: file.path), let data = read(file) else { continue }
                    do {
                        let tree = try BinaryKV.parse(data)
                        if case let .object(entries)? = tree["shortcuts"] {
                            for value in entries.values {
                                guard case let .object(item) = value, let raw = item["appid"]?.string,
                                      let id = canonical(raw), let name = item["AppName"]?.string ?? item["appname"]?.string, !name.isEmpty else { continue }
                                shortcuts[id] = Known(name: name, shortcut: true)
                            }
                        }
                    } catch { warnings.append("Malformed shortcuts file \(file.path): \(error)") }
                }
            } catch { warnings.append("Cannot read Steam accounts: \(error.localizedDescription)") }
        }
        var targets: [GameTarget] = [], seenShortcut = Set<String>()
        for library in libraries {
            let apps = library.appendingPathComponent("steamapps")
            let files: [URL]
            do { files = try fm.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil) }
            catch { warnings.append("Library unavailable or unreadable: \(library.path): \(error.localizedDescription)"); continue }
            var known = shortcuts
            for file in files where file.lastPathComponent.hasPrefix("appmanifest_") && file.pathExtension == "acf" {
                guard let data = read(file) else { continue }
                do {
                    let tree = try TextKV.parse(String(decoding: data, as: UTF8.self))
                    guard case let .object(item)? = tree["AppState"], let raw = item["appid"]?.string,
                          let id = canonical(raw), let name = item["name"]?.string, !name.isEmpty else {
                        warnings.append("Malformed app manifest: \(file.path)"); continue
                    }
                    known[id] = Known(name: name, shortcut: false)
                } catch { warnings.append("Malformed app manifest \(file.path): \(error)") }
            }
            var initialized = Set<String>()
            let compat = apps.appendingPathComponent("compatdata")
            if fm.fileExists(atPath: compat.path) {
                do {
                    for folder in try fm.contentsOfDirectory(at: compat, includingPropertiesForKeys: nil) {
                        guard let id = canonical(folder.lastPathComponent) else { continue }
                        let prefix = folder.appendingPathComponent("pfx")
                        var directory: ObjCBool = false
                        guard fm.fileExists(atPath: prefix.path, isDirectory: &directory), directory.boolValue else { continue }
                        let info = known[id] ?? Known(name: launcherName(id, notproton: notproton) ?? "Steam App \(id)", shortcut: UInt32(id)! >= 0x80000000)
                        targets.append(target(id, info, prefix.standardizedFileURL.resolvingSymlinksInPath().path, library.path))
                        initialized.insert(id); if info.shortcut { seenShortcut.insert(id) }
                    }
                } catch { warnings.append("Cannot read prefixes in \(compat.path): \(error.localizedDescription)") }
            }
            for (id, info) in known where !initialized.contains(id) && !info.shortcut {
                targets.append(target(id, info, nil, library.path))
            }
        }
        for (id, info) in shortcuts where !seenShortcut.contains(id) { targets.append(target(id, info, nil, steam.path)) }
        let initializedIDs = Set(targets.filter { $0.prefix != nil }.map(\.appID))
        targets.removeAll { $0.prefix == nil && initializedIDs.contains($0.appID) }
        return DiscoveryResult(targets: targets.sorted { ($0.name, $0.appID, $0.library) < ($1.name, $1.appID, $1.library) }, warnings: warnings)
    }
    private static func canonical(_ value: String) -> String? {
        guard !value.isEmpty, value.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), let id = UInt32(value), id != 0 else { return nil }; return String(id)
    }
    private static func target(_ id: String, _ info: Known, _ prefix: String?, _ library: String) -> GameTarget {
        GameTarget(appID: id, launchID: info.shortcut ? String((UInt64(id)! << 32) | 0x02000000) : id, name: info.name, prefix: prefix, library: library)
    }
    private static func launcherName(_ id: String, notproton: URL) -> String? {
        let folder = notproton.appendingPathComponent("launchers/\(id)")
        for app in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where app.pathExtension == "app" {
            if let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")), let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], let name = (info["CFBundleDisplayName"] ?? info["CFBundleName"]) as? String, !name.isEmpty { return name }
        }
        return nil
    }
}

private indirect enum KV { case string(String), object([String: KV]); var string: String? { if case let .string(s) = self { return s }; return nil } }
private enum ParseFailure: Error { case malformed }
private enum TextKV {
    static func parse(_ text: String) throws -> [String: KV] {
        let chars = Array(text); var i = 0
        func token() throws -> String? {
            while i < chars.count {
                if chars[i].isWhitespace { i += 1; continue }
                if chars[i] == "/", i + 1 < chars.count, chars[i+1] == "/" { while i < chars.count && chars[i] != "\n" { i += 1 }; continue }; break
            }
            guard i < chars.count else { return nil }
            let c = chars[i]; i += 1
            if c == "{" || c == "}" { return String(c) }
            var s = ""
            if c == "\"" {
                while i < chars.count { let c = chars[i]; i += 1; if c == "\"" { return s }; if c == "\\" { guard i < chars.count else { throw ParseFailure.malformed }; s.append(chars[i]); i += 1 } else { s.append(c) } }
                throw ParseFailure.malformed
            }
            s.append(c); while i < chars.count && !chars[i].isWhitespace && chars[i] != "{" && chars[i] != "}" { s.append(chars[i]); i += 1 }; return s
        }
        func object(_ depth: Int, nested: Bool) throws -> [String: KV] {
            guard depth < 32 else { throw ParseFailure.malformed }; var values: [String: KV] = [:]
            while let key = try token() {
                if key == "}" { if nested { return values }; throw ParseFailure.malformed }
                guard key != "{", let value = try token(), value != "}" else { throw ParseFailure.malformed }
                values[key] = value == "{" ? .object(try object(depth + 1, nested: true)) : .string(value)
            }
            if nested { throw ParseFailure.malformed }; return values
        }
        guard chars.count <= 16 * 1024 * 1024 else { throw ParseFailure.malformed }; return try object(0, nested: false)
    }
}
private enum BinaryKV {
    static func parse(_ data: Data) throws -> [String: KV] {
        guard data.count <= 16 * 1024 * 1024 else { throw ParseFailure.malformed }; let bytes = Array(data); var i = 0
        func take(_ n: Int) throws -> [UInt8] { guard n >= 0, n <= bytes.count - i else { throw ParseFailure.malformed }; defer { i += n }; return Array(bytes[i..<i+n]) }
        func string() throws -> String { let start = i; while i < bytes.count && bytes[i] != 0 { i += 1 }; guard i < bytes.count, let s = String(bytes: bytes[start..<i], encoding: .utf8) else { throw ParseFailure.malformed }; i += 1; return s }
        func object(_ depth: Int, nested: Bool) throws -> [String: KV] {
            guard depth < 32 else { throw ParseFailure.malformed }; var values: [String: KV] = [:]
            while i < bytes.count {
                let type = try take(1)[0]
                if type == 8 || type == 11 { return values }
                let key = try string()
                switch type {
                case 0: values[key] = .object(try object(depth + 1, nested: true))
                case 1: values[key] = .string(try string())
                case 2: let b = try take(4); values[key] = .string(String(b.enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << ($1.offset * 8) }))
                case 3, 4, 6: _ = try take(4)
                case 5: let b = try take(2); let count = Int(b[0]) | Int(b[1]) << 8; _ = try take(count * 2)
                case 7, 10: _ = try take(8)
                case 9: _ = try take(1)
                default: throw ParseFailure.malformed
                }
            }
            if nested { throw ParseFailure.malformed }; return values
        }
        let result = try object(0, nested: false); guard i == bytes.count else { throw ParseFailure.malformed }; return result
    }
}
