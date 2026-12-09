import SwiftUI

@main
struct URLManagerApp: App {
    var body: some Scene {
        WindowGroup("NotProton URL Manager") { ManagerView() }
            .defaultSize(width: 960, height: 670)
    }
}

@MainActor
private struct ManagerView: View {
    private let support: URL
    private let steam: URL
    private let payload: URL
    @State private var snapshot: ManagerSnapshot?
    @State private var targets: [GameTarget] = []
    @State private var warnings: [String] = []
    @State private var routes: [String: Route] = [:]
    @State private var selected: String?
    @State private var scheme = ""
    @State private var targetID = ""
    @State private var coldLaunch = false
    @State private var busy = false
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmation: Action?
    private enum Action: String, Identifiable {
        case reset, uninstall, takeover
        var id: String { rawValue }
    }

    init() {
        let env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser
        support = env["NP_URL_MANAGER_SUPPORT"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent("Library/Application Support/notproton")
        steam = env["NP_URL_MANAGER_STEAM"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent("Library/Application Support/Steam")
        payload = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("Payload")
    }

    private var changed: Bool { loaded && snapshot.map { routes != $0.routes } == true }
    private var chosen: GameTarget? { targets.first { $0.id == targetID } }
    private func matching(_ route: Route) -> GameTarget? {
        RouteEditing.matching(route, targets: targets)
    }
    private var original: Route? { selected.flatMap { routes[$0] } }
    private var sameTarget: Bool {
        guard let original else { return false }
        return targetID == (matching(original)?.id ?? "")
    }
    private var editorValid: Bool {
        guard !scheme.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if targetID.isEmpty, original?.prefix != nil { return true }
        guard let prefix = chosen?.prefix else { return false }
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: prefix, isDirectory: &directory) && directory.boolValue
    }

    var body: some View {
        VStack(spacing: 0) {
            status.padding(20)
            Divider()
            HSplitView {
                routeList
                editor.padding(20).frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text("After installation or target changes: restart Steam to refresh plugin visibility, then enable macOS URL Handler in each target’s Compatibility page. The manager can close; callbacks work independently.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Refresh") { refresh() }
                    Button("Install / Repair") { perform { try $0.repair() } }
                    Menu("More") {
                        Button("Take over route associations…") { confirmation = .takeover }
                        Divider()
                        Button("Reset all routes…", role: .destructive) { confirmation = .reset }
                        Button("Uninstall…", role: .destructive) { confirmation = .uninstall }
                    }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    Text(changed ? "Unapplied changes" : "Up to date").font(.caption).foregroundStyle(.secondary)
                    Button("Apply changes") { let proposal = routes; perform { try $0.apply(proposal) } }
                        .buttonStyle(.borderedProminent).disabled(!changed)
                }
            }.padding(20)
        }
        .disabled(busy || !loaded)
        .overlay { if !loaded && busy { ProgressView("Reading configuration…") } }
        .task { if !loaded { refresh() } }
        .onChange(of: selected) { _, value in loadEditor(value) }
        .alert("Unable to complete operation", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        .confirmationDialog(confirmationTitle, isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), titleVisibility: .visible) {
            if let action = confirmation {
                Button(action == .takeover ? "Take over associations" : action == .reset ? "Reset all routes" : "Uninstall", role: action == .takeover ? nil : .destructive) {
                    confirmation = nil
                    let proposal = routes
                    switch action {
                    case .takeover: perform { try $0.apply(proposal, allowTakeover: true) }
                    case .reset: perform { try $0.reset() }
                    case .uninstall: perform { try $0.uninstall() }
                    }
                }
            }
            Button("Cancel", role: .cancel) { confirmation = nil }
        } message: { Text(confirmationMessage) }
        .frame(minWidth: 840, minHeight: 590)
    }

    private var routeList: some View {
                VStack(alignment: .leading, spacing: 12) {
                    Text("URL routes").font(.headline)
                    List(selection: $selected) {
                        ForEach(routes.keys.sorted(), id: \.self) { key in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(key + "://").font(.headline)
                                if let route = routes[key] {
                                    Text(matching(route)?.name ?? "Saved target · AppID \(route.appID)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, 4).tag(key)
                        }
                    }.overlay { if routes.isEmpty { ContentUnavailableView("No URL routes", systemImage: "link", description: Text("Add a scheme to deliver callbacks to a Steam game.")) } }
                    HStack {
                        Button("Add route", systemImage: "plus") { selected = nil; clearEditor() }
                        Button("Delete", systemImage: "minus") {
                            if let selected { routes.removeValue(forKey: selected) }
                            selected = nil; clearEditor()
                        }.disabled(selected == nil)
                    }
                }.padding(20).frame(minWidth: 260, idealWidth: 300)
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("NotProton URL Manager", systemImage: "link.circle.fill").font(.title2.bold())
                Spacer()
                Text(snapshot?.installed == true ? (snapshot?.needsRepair == true ? "Repair needed" : "Installed") : "Not installed")
                    .foregroundStyle(snapshot?.needsRepair == true ? .orange : .secondary)
            }
            Text("Active listener sessions: \(snapshot?.activeSessions ?? 0). Enable the Steam plugin for session readiness; listener presence does not confirm Windows sign-in.")
                .font(.callout).foregroundStyle(.secondary)
            if let warning = snapshot?.configurationWarning {
                Text(warning + " Remove or retarget routes before applying changes.")
                    .font(.callout).foregroundStyle(.orange)
            }
            if snapshot?.descriptorCustomized == true {
                Text("The installed plugin descriptor differs from this version. Apply or Repair replaces its settings (including AppID filters) and saves a backup in \(snapshot?.backupDirectory ?? "").")
                    .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }
            if !warnings.isEmpty {
                DisclosureGroup("Discovery notices (\(warnings.count))") {
                    ScrollView { VStack(alignment: .leading) { ForEach(warnings, id: \.self) { Text($0).font(.caption).textSelection(.enabled) } } }.frame(maxHeight: 90)
                }
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(selected == nil ? "Add a route" : "Edit route").font(.title3.bold())
            TextField("Scheme, for example dmmgameplayer", text: $scheme)
            Picker("Steam target / prefix", selection: $targetID) {
                Text(original == nil ? "Choose a game or shortcut" : "Keep saved target").tag("")
                ForEach(targets) { target in
                    Text("\(target.name) — \(target.prefix == nil ? "run once to create prefix" : target.library)").tag(target.id)
                }
            }
            if let route = original, matching(route) == nil {
                Label("Saved target unavailable or ambiguous. Its identity is preserved until you choose a different target.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Exact prefix").font(.caption.bold())
                Text(chosen?.prefix ?? (sameTarget ? original?.prefix : nil) ?? (sameTarget ? "Legacy AppID-based resolution" : "No initialized prefix — run this game once in NotProton, then Refresh."))
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
            Toggle("Launch through Steam when no listener is running", isOn: $coldLaunch)
            if let selected { Text("Registration: \(snapshot?.associations[selected] ?? "Not registered")").font(.callout).textSelection(.enabled) }
            Button(selected == nil ? "Add to draft" : "Update draft") { saveEditor() }.disabled(!editorValid)
            Text("Draft edits take effect after Apply changes. Another app’s default association requires the separate Take over associations action in More.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
    }

    private var confirmationTitle: String {
        switch confirmation { case .takeover: "Replace other applications’ URL associations?"; case .reset: "Remove all configured routes?"; case .uninstall: "Uninstall URL handler?"; case nil: "Confirm" }
    }
    private var confirmationMessage: String {
        switch confirmation {
        case .takeover: "Applies the current draft and explicitly requests macOS to use this handler for its schemes. This may replace another app’s default and require macOS approval."
        case .reset: "All saved and draft routes will be removed. Game prefixes are kept."
        case .uninstall: "Removes this product’s plugin and handler files, leaving game prefixes intact. Close affected Wine sessions first (\(snapshot?.activeSessions ?? 0) active listeners)."
        case nil: ""
        }
    }
    private func clearEditor() { scheme = ""; targetID = ""; coldLaunch = false }
    private func loadEditor(_ key: String?) {
        guard let key, let route = routes[key] else { clearEditor(); return }
        scheme = key; targetID = matching(route)?.id ?? ""; coldLaunch = route.launchOnDemand
    }
    private func saveEditor() {
        let key = scheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard key == selected || routes[key] == nil else { error = "A route for \(key) already exists."; return }
        guard let value = RouteEditing.resolve(original:original,target:chosen,launchOnDemand:coldLaunch) else { return }
        do { try RouteConfiguration.validate([key: value]) }
        catch { self.error = error.localizedDescription; return }
        if let selected { routes.removeValue(forKey: selected) }
        routes[key] = value; selected = key
    }
    private func refresh() { perform(nil) }
    private func perform(_ operation: (@Sendable (ManagerBackend) throws -> Void)?) {
        busy = true
        let support = support, steam = steam, payload = payload
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    let backend = ManagerBackend(support: support, payload: payload)
                    try operation?(backend)
                    return (try backend.snapshot(), SteamDiscovery.discover(steam: steam, notproton: support))
                }.value
                let keepDraft = operation == nil && loaded && changed
                snapshot = result.0; targets = result.1.targets; warnings = result.1.warnings
                if !keepDraft { routes = result.0.routes }
                if !loaded { selected = routes.keys.sorted().first }
                loaded = true; loadEditor(selected)
            } catch { self.error = error.localizedDescription; loaded = true }
            busy = false
        }
    }
}
