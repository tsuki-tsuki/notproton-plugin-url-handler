# Standalone URL Handler Manager

## Intent and agreed scope

Provide one standalone macOS app that manages custom URL schemes, their target
NotProton Steam games/shortcuts and prefixes, and installation of the native URL
handler and NotProton plugin. JSON remains an internal persistence format; normal
setup and maintenance require no file editing or terminal commands.

The user chose NotProton Steam games and non-Steam shortcuts first. Arbitrary
Wine prefixes outside Steam are outside this version. Stock NotProton >=1.3.0,
Rosetta and FEX remain supported. Existing working route files and callback
behavior must survive the migration.

## Recommended approach and alternatives

Recommendation (implementation choice): add a native SwiftUI manager app in the
existing URL-handler repository, bundling the tested universal listener and
bootstrap dylib as resources. Keep the minimal callback receiver separate from
the manager, so URLs do not open a settings window or require the manager to run.
Reuse the existing native bridge and its Launch Services operations.

An AppKit-only manager would also work but adds manual UI plumbing without a
benefit for this small settings app. An embedded web UI would add a runtime and
packaging work to a native Swift project. Neither changes the needed Steam and
Launch Services integration. No changes to NotProton itself are planned.

## User workflow

1. Open NotProton URL Manager.app. It reads existing routes and shows whether its
   bundled plugin/handler are installed, need updating, or need repair.
2. Add a route: enter a custom scheme (for example dmmgameplayer), choose a
   discovered Steam game or shortcut by name, choose its discovered prefix if
   more than one exists, and choose whether Steam should launch it on demand.
   AppIDs and launch IDs are derived, with no numeric entry required normally.
3. Save/Apply validates the desired routes, installs or updates bundled files if
   needed, registers the native handler, and persists the desired configuration.
   macOS may require approval to change a default handler. Conflicts with another
   application are displayed before attempting a user-requested takeover.
4. The app explains the remaining Steam step: restart Steam after plugin changes
   and enable macOS URL Handler in the target's Compatibility page. It does not
   silently edit Steam's live configuration. It distinguishes installed from
   session-ready; a listener's presence is not proof that Windows login succeeded.
5. Select an existing route to edit/delete it. Save/Apply handles changes to URL
   registration. Removing the last route unregisters the callback app but leaves
   plugin binaries available for future setup. Explicit Uninstall unregisters the
   callback app and removes only this product's installed plugin/handler files.

Proposed layout: route list on the left; selected route's scheme, target, prefix
and launch-on-demand controls on the right; installation/status area and Apply,
Refresh and Uninstall actions. No menu-bar resident process is needed.

## Target discovery and prefix selection

Read Steam's libraryfolders.vdf, library app manifests and each account's binary
shortcuts.vdf; enumerate existing compatdata/<appid>/pfx directories. Read
NotProton's launcher metadata as a name fallback for existing prefixes. Discover
all existing prefixes across mounted Steam libraries. Missing/offline volumes
and unreadable files are reported without deleting saved routes.

List named games/shortcuts even when their prefix is not initialized, but disable
saving a new mapping until a prefix exists and explain that the game must be run
once. Existing unavailable targets remain visible with their saved identity and
can be removed or retargeted. Distinguish duplicate prefixes by library path.
Do not scan unrelated folders recursively or parse callback URLs for discovery.

Use the compatibility AppID for listener routing. Derive the Steam launch ID as
AppID for Steam games and (UInt64(AppID) << 32) | 0x02000000 for non-Steam shortcuts,
consistent with current NotProton. Preserve imported explicit launch IDs unless
the user selects a different target.

New manager-created routes store the canonical selected prefix path alongside
appID, launchID and launchOnDemand. Extend the bridge route model with an optional
prefix field: older routes lacking it retain AppID-only resolution; the UI asks
for a prefix choice on editing ambiguous targets. Listener registrations include
canonical prefix metadata, with compatibility reading for old plain socket-path
registrations. A prefix-specific route never falls back to another prefix with
the same AppID. Relocated prefixes are shown as missing until explicitly retargeted.

## Installation and configuration ownership

Bundle signed arm64/x86_64 listener and bootstrap payloads plus the stock plugin
descriptor in the manager's Resources. Installation requires no compiler or
administrator access and uses the current user's NotProton support directory.
The manager imports the installed routes.json automatically and never replaces
it with an example. No download, self-update service, Wine registry editing or
Windows application installation is included.

Keep the existing installation locations:
- plugins/40-url-handler.conf
- plugins/url-bridge/url-handler and url-handler.dylib
- plugins/url-bridge/NotProton URL Handler.app
- plugins/url-bridge/routes.json and existing listener state

Use one shared route validation and registration implementation for GUI and CLI,
with a registry lock to reject concurrent writers. Apply validates the entire
proposal before modifying installed data; stage binaries/configuration and keep
recoverable backups until success. On failure, preserve the last valid route
file and show an actionable error. Launch Services changes may need retry or
repair after partial registration; do not report success until required scheme
associations point at the installed callback app. Do not overwrite another app's
association without an explicit takeover action and macOS's approval flow.

Plugin payload installation/upgrade does not change unrelated plugins. Keep the
plugin descriptor generic rather than overwriting local route data with a set of
hardcoded AppIDs. Actual accepted callbacks are restricted by configured routes
and the per-game Steam toggle. Existing local descriptor customizations should
be detected and backed up before replacement, with the effect shown in the UI.

The manager can close after Apply. The installed receiver and injected listener
continue operating independently. Closing the manager never ends Wine sessions.
Uninstall does not kill Wine; if listeners are active, explain that the affected
sessions should be closed before completing removal. No automatic native app
installation or default-handler changes occur merely by launching the manager.

## Implementation boundaries

Use native SwiftUI on macOS >=14, consistent with the existing bridge minimum.
Keep discovery, route persistence/validation, installation, and the UI as separate
units so core logic can be tested without driving the GUI. Reuse or adapt the
existing NotProton source's read-only discovery patterns, with bounded parsing
and explicit malformed-file handling. Do not import NotProton's entire app as a
dependency. Package a universal .app in the release ZIP; keep the CLI installer
available for existing users.

Builder choices: exact Swift file boundaries, labels, spacing, sensible window
size, error presentation and internal process/IPC transport for bridge commands.
Use asynchronous operations so Steam scanning, signing and registration never
block UI input. Log operational errors without callback URLs, query tokens or
credentials. No arbitrary “test URL” button that could execute a real Windows
application; initial diagnostics check configuration, registration and listener
state.

## Validation and delivery

Tests cover library/shortcut discovery (including malformed data, escaped paths,
duplicate names, multiple accounts and offline libraries), numeric ID mapping,
legacy route import, canonical prefix selection, duplicate/conflicting schemes,
blocked system schemes, install/update/removal and failed-apply recovery.
Retain current injection, listener lifetime, callback preservation and Launch
Services tests. Add regression coverage for two prefixes sharing one AppID and
legacy listener registration compatibility.

Build both architectures, verify code signatures and bundled payloads, and
visually inspect the manager's empty, configured, missing-prefix and error states.
Exercise the GUI with fixture data and temporary support paths before touching
real registrations. Deliver a locally built app and ZIP plus setup instructions.
Do not install over the live URL bridge or change production handler defaults
without a user request to do so. Report any untested live Steam cold-launch or
real Windows authentication behavior separately from GUI/package verification.
