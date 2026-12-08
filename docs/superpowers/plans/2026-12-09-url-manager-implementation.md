# Standalone URL Manager Implementation Plan

Goal: implement the approved native manager design including automatic NotProton Steam game/prefix discovery, route editing, payload install/repair, reset and uninstall. Spec: ../specs/2026-12-09-url-handler-manager-design.md; user approved implementation and clarified reset/uninstall keep prefixes intact.

Architecture: separate SwiftUI manager and headless universal bridge share BridgeModels.swift. Manager calls bridge commands with staged configuration, not shell interpolation. Explicit canonical prefixes are stored in new routes; old routes and socket registrations remain readable. No NotProton source changes or live installation.

Global constraints: macOS >=14, stock NotProton >=1.3.0, both native slices, no arbitrary non-Steam Wine prefixes, no user JSON editing in normal UI. Preserve existing working bridge changes.

Interfaces: GameTarget(appID, launchID, name, prefix?, library) and DiscoveryResult(targets,warnings). SteamDiscovery.discover(steam:URL,notproton:URL)->DiscoveryResult. Route(appID,launchID,launchOnDemand,prefix? default nil). ManagerBackend(support:URL,payload:URL), loadRoutes() throws, snapshot() throws -> ManagerSnapshot, apply(_: [String:Route],allowTakeover:Bool=false) throws, repair() throws, reset() throws, uninstall() throws. Backend synchronous work must run off main thread. Snapshot fields: routes, installed, needsRepair, activeSessions, associations[scheme:status].

- [x] Discovery: fixture tests RED→GREEN for VDF/shortcuts/manifests/prefixes, IDs, malformed inputs and offline libraries. Independent task owns Manager/Discovery.swift and tests/discovery.swift only.
- [x] Bridge prefix resolution and transactional configuration CLI: regressions for two prefixes sharing AppID, old socket registrations, config validation and failed apply; implement shared models and CLI management commands, retain full URL behavior.
- [x] Manager backend: staged bundled install/repair, configuration apply, backups, reset and uninstall; integration tests with temporary support dir and unique schemes, no production effects.
- [x] SwiftUI app: route editor, discovery selection, status, confirmations, takeover action, off-main operations. Independent task owns Manager/ManagerApp.swift only, using published interfaces.
- [x] Universal app packaging and existing CLI ZIP; tests, signatures, bundled resources, UI visual verification with fixtures, independent whole-change review.

Review focus: unavailable/duplicate prefixes, wrong-prefix routing, failed registration recovery, default-handler takeover consent, reset/uninstall must not delete game prefixes, manager must not block UI or change production on launch.

## Verification and decisions

- Discovery fixture suite passed: text/binary VDF, escaped paths, multiple accounts, duplicate names/prefixes, uninitialized targets, offline libraries and malformed files. A read-only live check found 25 targets and 16 initialized prefixes, including this machine's DMM, Azur Promilia JP, Blue Archive JP and Stella Sora targets.
- Prefix routing regression failed with two AppID-identical sessions before implementation and passed after exact-prefix session metadata. Legacy plain registrations remain supported for legacy AppID-only routes; prefix-specific routes never fall back to them.
- Backend fixture tests passed for install, failed apply recovery, corrupted-config reset, backups, descriptor customization detection, shared registry-lock contention and prefix-safe uninstall.
- Route editing regressions cover binding old routes to the selected prefix, preserving explicit launch IDs, rejecting ambiguous legacy edits, and equivalent /tmp versus /private/tmp paths. The alias issue was also observed during visual QA and fixed.
- Native macOS integration passed using unique throwaway URL schemes and temporary support directories: install, association conflict refusal, explicit takeover, repair, active-session uninstall refusal, reset and uninstall. Existing bridge/URL/injection/lifecycle suites passed; late loader fixtures used actual NotProton npload source for both slices.
- Independent whole-change review identified shared-lock transaction scope, legacy prefix binding and customized-descriptor disclosure issues. Each was fixed and regression-tested RED→GREEN. Manager transactions now hold the same registry lock as CLI writers; only the direct bridge command child receives a matching per-transaction lease.
- Universal arm64/x86_64 app, headless bridge and bootstrap were built and code-signature checked. Release archive payloads were compared with the signed app.
- Visually inspected configured, empty, missing-prefix and malformed-config states using isolated fixtures. The CUA tool failed to attach (expired continuation); targeted native window captures were used instead. No production handler registration, route changes or plugin installation occurred. Fixture app instances were closed afterward.

Remaining limits: no live Steam cold launch or real Windows authentication was exercised. The per-game plugin toggle remains a Steam Compatibility setting, as designed. Existing Wine sessions should be relaunched after installing/updating the bridge. Ad-hoc signing is local build signing; Developer ID notarization is outside this task.
