import Foundation
import Darwin

struct ManagerBackend: Sendable {
    typealias Runner = @Sendable (URL, [String], [String:String]) throws -> String
    let support: URL
    let payload: URL
    let run: Runner
    var root: URL { support.appendingPathComponent("plugins/url-bridge") }
    var descriptor: URL { support.appendingPathComponent("plugins/40-url-handler.conf") }
    private var fm: FileManager { .default }
    init(support: URL, payload: URL, run: @escaping Runner = { try ManagerBackend.execute($0, $1, $2) }) {
        self.support=support;self.payload=payload;self.run=run
    }
    static func execute(_ executable:URL,_ arguments:[String],_ environment:[String:String]) throws -> String {
        let process=Process(), output=Pipe(), errors=Pipe()
        process.executableURL=executable;process.arguments=arguments;process.environment=environment
        process.standardInput=FileHandle.nullDevice;process.standardOutput=output;process.standardError=errors
        try process.run()
        // Commands produce only short operational output, never callback URLs.
        let data=output.fileHandleForReading.readDataToEndOfFile()
        let errorData=errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus==0 else {
            let message=String(data:errorData,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines)
            throw RouteConfigurationError(message:message?.isEmpty == false ? message! : "The URL handler operation failed.")
        }
        return String(data:data,encoding:.utf8) ?? ""
    }
    private var environment: [String:String] {
        var result=ProcessInfo.processInfo.environment.filter { key,_ in
            !key.hasPrefix("DYLD_") && !key.hasPrefix("NOTPROTON_PLUGIN_") && !key.hasPrefix("STEAM_DYLD_")
        }
        result["NP_URL_ROOT"]=root.path
        return result
    }
    func loadRoutes() throws -> [String:Route] {
        let file=root.appendingPathComponent("routes.json")
        guard fm.fileExists(atPath:file.path) else { return [:] }
        return try RouteConfiguration.decode(Data(contentsOf:file))
    }
    private func scopedDescriptor(_ routes:[String:Route]) throws -> Data? {
        let appIDs=Set(routes.values.map(\.appID)).sorted { UInt32($0)! < UInt32($1)! }
        guard !appIDs.isEmpty else {return nil}
        guard appIDs.count<=16 else {
            throw RouteConfigurationError(message:"NotProton supports up to 16 selected games in this plugin’s AppID filter.")
        }
        let template=try String(contentsOf:payload.appendingPathComponent("url-handler.conf"),encoding:.utf8)
        let content=template.split(separator:"\n",omittingEmptySubsequences:false).filter { line in
            line.split(separator:"=",maxSplits:1).first?.trimmingCharacters(in:.whitespaces) != "apps"
        }.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
        return Data((content+"\n"+appIDs.map{"apps = \($0)"}.joined(separator:"\n")+"\n").utf8)
    }
    private func writeDescriptor(_ data:Data?) throws {
        guard let data else {
            if fm.fileExists(atPath:descriptor.path){try fm.removeItem(at:descriptor)}
            return
        }
        let proposal=root.appendingPathComponent(".descriptor-"+UUID().uuidString)
        defer{try? fm.removeItem(at:proposal)}
        try data.write(to:proposal,options:.atomic)
        try installFile(proposal,descriptor,mode:0o600)
    }
    private func liveSessions() -> [URL] {
        let entries=(try? fm.contentsOfDirectory(at:root.appendingPathComponent("sessions"),includingPropertiesForKeys:nil)) ?? []
        return entries.filter { file in
            let parts=file.lastPathComponent.split(separator:".")
            guard parts.count==2,UInt32(parts[0]) != nil,let pid=Int32(parts[1]),pid>1 else{return false}
            return kill(pid,0)==0
        }
    }
    func snapshot() throws -> ManagerSnapshot {
        let routes=try loadRoutes()
        let expectedDescriptor:Data?
        var configurationWarning:String?
        do {expectedDescriptor=try scopedDescriptor(routes)}
        catch {expectedDescriptor=nil;configurationWarning=error.localizedDescription}
        let actualDescriptor=try? Data(contentsOf:descriptor)
        let installed=[root.appendingPathComponent("url-handler"),root.appendingPathComponent("url-handler.dylib")].allSatisfy {fm.fileExists(atPath:$0.path)} && (routes.isEmpty || actualDescriptor != nil)
        var needsRepair = !installed || configurationWarning != nil
        for (source,destination) in [("url-handler",root.appendingPathComponent("url-handler")),("url-handler.dylib",root.appendingPathComponent("url-handler.dylib"))] {
            if (try? Data(contentsOf:payload.appendingPathComponent(source))) != (try? Data(contentsOf:destination)) {needsRepair=true}
        }
        if actualDescriptor != expectedDescriptor {needsRepair=true}
        var associations:[String:String]=[:]
        let expected=root.appendingPathComponent("NotProton URL Handler.app").resolvingSymlinksInPath().path
        for scheme in routes.keys.sorted() {
            if let output=try? run(payload.appendingPathComponent("url-handler"),["--default-handler",scheme+":registration-check"],environment) {
                let value=output.trimmingCharacters(in:.whitespacesAndNewlines)
                associations[scheme]=value==expected ? "Registered" : value=="no default handler" ? "Not registered" : "Handled by another app"
                if value != expected {needsRepair=true}
            } else {associations[scheme]="Registration unknown";needsRepair=true}
        }
        let customized = configurationWarning == nil && fm.fileExists(atPath:descriptor.path) &&
            actualDescriptor != expectedDescriptor
        return ManagerSnapshot(routes:routes,installed:installed,needsRepair:needsRepair,activeSessions:liveSessions().count,associations:associations,
                               descriptorCustomized:customized,backupDirectory:support.appendingPathComponent("backups/url-handler-manager").path,configurationWarning:configurationWarning)
    }
    private func locked<T>(_ action:(String) throws -> T) throws -> T {
        try fm.createDirectory(at:support,withIntermediateDirectories:true)
        let fd=open(support.appendingPathComponent(".url-manager-lock").path,O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0o600)
        guard fd>=0 else {throw RouteConfigurationError(message:"Cannot open URL manager installation lock.")}
        defer{close(fd)}
        guard flock(fd,LOCK_EX|LOCK_NB)==0 else {throw RouteConfigurationError(message:"Another URL manager operation is in progress.")}
        try checkDestination()
        try fm.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let registry=root.appendingPathComponent(".registry-lock")
        let registryFD=open(registry.path,O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0o600)
        guard registryFD>=0 else {throw RouteConfigurationError(message:"Cannot open the URL route registry lock.")}
        defer {close(registryFD)}
        guard flock(registryFD,LOCK_EX|LOCK_NB)==0 else {throw RouteConfigurationError(message:"Another route configuration operation is in progress.")}
        let lease="\(getpid()):\(UUID().uuidString)"
        let bytes=Data(lease.utf8)
        guard ftruncate(registryFD,0)==0,bytes.withUnsafeBytes({write(registryFD,$0.baseAddress,bytes.count)})==bytes.count else {
            throw RouteConfigurationError(message:"Cannot establish the route configuration transaction.")
        }
        defer {_ = ftruncate(registryFD,0)}
        return try action(lease)
    }
    private func checkDestination() throws {
        for url in [support,support.appendingPathComponent("plugins"),root,descriptor] {
            if (try? url.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink)==true {
                throw RouteConfigurationError(message:"The URL handler install location is a symbolic link. Choose a normal NotProton support folder.")
            }
        }
    }
    private func backup() throws -> URL {
        let destination=support.appendingPathComponent("backups/url-handler-manager/"+UUID().uuidString)
        try fm.createDirectory(at:destination,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        // Preserve owned configuration/payloads without replacing live session lock inodes.
        for name in ["url-handler","url-handler.dylib","routes.json","pending-routes.json","sync-failed","NotProton URL Handler.app"] {
            let source=root.appendingPathComponent(name)
            if fm.fileExists(atPath:source.path) {try fm.copyItem(at:source,to:destination.appendingPathComponent(name))}
        }
        if fm.fileExists(atPath:descriptor.path) {try fm.copyItem(at:descriptor,to:destination.appendingPathComponent("40-url-handler.conf"))}
        return destination
    }
    private func installFile(_ source:URL,_ destination:URL,mode:Int) throws {
        try fm.createDirectory(at:destination.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let stage=destination.deletingLastPathComponent().appendingPathComponent(".install-"+UUID().uuidString)
        defer {try? fm.removeItem(at:stage)}
        try fm.copyItem(at:source,to:stage)
        try fm.setAttributes([.posixPermissions:mode],ofItemAtPath:stage.path)
        guard rename(stage.path,destination.path)==0 else {throw RouteConfigurationError(message:"Could not replace an installed URL handler file.")}
    }
    private func restore(_ backup:URL) {
        for name in ["url-handler","url-handler.dylib","routes.json","pending-routes.json","sync-failed"] {
            let saved=backup.appendingPathComponent(name),destination=root.appendingPathComponent(name)
            if fm.fileExists(atPath:saved.path) {try? installFile(saved,destination,mode:0o700)}
            else {try? fm.removeItem(at:destination)}
        }
        let saved=backup.appendingPathComponent("40-url-handler.conf")
        if fm.fileExists(atPath:saved.path) {try? installFile(saved,descriptor,mode:0o600)}
        else {try? fm.removeItem(at:descriptor)}
    }
    func apply(_ routes:[String:Route],allowTakeover:Bool=false) throws {
        try RouteConfiguration.validate(routes)
        let expectedDescriptor=try scopedDescriptor(routes)
        let original = routes.isEmpty ? ((try? loadRoutes()) ?? [:]) : try loadRoutes()
        for (scheme,route) in routes where route != original[scheme] {
            if let prefix=route.prefix {
                var directory:ObjCBool=false
                guard fm.fileExists(atPath:prefix,isDirectory:&directory),directory.boolValue else {
                    throw RouteConfigurationError(message:"The selected prefix is unavailable. Run the game once or reconnect its library.")
                }
            }
        }
        try locked { lease in
            var transactionEnvironment=environment
            transactionEnvironment["NP_URL_REGISTRY_LEASE"]=lease
            try checkDestination()
            for name in ["url-handler","url-handler.dylib"] {
                _ = try run(URL(fileURLWithPath:"/usr/bin/codesign"),["--verify","--strict",payload.appendingPathComponent(name).path],environment)
            }
            let saved=try backup()
            do {
                try installFile(payload.appendingPathComponent("url-handler"),root.appendingPathComponent("url-handler"),mode:0o700)
                try installFile(payload.appendingPathComponent("url-handler.dylib"),root.appendingPathComponent("url-handler.dylib"),mode:0o700)
                try writeDescriptor(expectedDescriptor)
                let proposal=root.appendingPathComponent(".proposal-"+UUID().uuidString+".json")
                defer{try? fm.removeItem(at:proposal)}
                try RouteConfiguration.encode(routes).write(to:proposal,options:.atomic)
                var arguments=["--apply-config",proposal.path]
                if allowTakeover {arguments.append("--takeover")}
                _ = try run(root.appendingPathComponent("url-handler"),arguments,transactionEnvironment)
            } catch {
                restore(saved)
                throw error
            }
        }
    }
    func repair() throws {try apply(loadRoutes())}
    func reset() throws {try apply([:])}
    func uninstall() throws {
        try locked { lease in
            var transactionEnvironment=environment
            transactionEnvironment["NP_URL_REGISTRY_LEASE"]=lease
            try checkDestination()
            guard liveSessions().isEmpty else {throw RouteConfigurationError(message:"Close the Wine sessions using this handler before uninstalling.")}
            _ = try backup()
            if fm.fileExists(atPath:root.appendingPathComponent("NotProton URL Handler.app").path) {
                _ = try run(payload.appendingPathComponent("url-handler"),["--unregister"],transactionEnvironment)
            }
            if fm.fileExists(atPath:descriptor.path){try fm.removeItem(at:descriptor)}
            if fm.fileExists(atPath:root.path){try fm.removeItem(at:root)}
        }
    }
}
