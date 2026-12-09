# NotProton URL Handler

Routes macOS custom URLs to a running Windows application under **NotProton
1.3.0 or newer**, on Rosetta or FEX CrossOver runners. The application must
register its URL protocol inside the Wine prefix. The full URL is passed as
one argument to Wine's `start.exe`; the bridge does not interpret login tokens.

The plugin uses the released `inject = 1` dylib interface. No custom NotProton
build, session-helper extension, Steam Configure dialog or `.npplugin` installer
is required. macOS 14 or newer is required by the native bridge.

## Use the standalone manager

Download `NotProton-URL-Manager-0.1.0.dmg`, open it, and drag
**NotProton URL Manager.app** to Applications. Open the installed app. It bundles the signed universal
bridge and plugin; no compiler, terminal commands or JSON editing are needed.

1. Choose **Add route**, enter a scheme such as `dmmgameplayer`, select the
   discovered game/shortcut and its exact prefix, and choose launch-on-demand.
2. Select **Add to draft**, then **Apply changes**. This installs the plugin and
   registers the native callback handler. macOS may request approval.
3. Restart Steam after plugin installation and relaunch affected Wine sessions, then enable **macOS URL Handler** in
   the target's Compatibility page. The manager can close afterward.

The app discovers mounted Steam libraries, manifests, non-Steam shortcuts and
existing NotProton prefixes automatically. Run a target once if it has no prefix.
Unavailable libraries and saved missing targets remain visible. Existing
`routes.json` is imported automatically; editing a legacy AppID-only route binds
it to the selected exact prefix while preserving its existing launch ID.

**Install / Repair** reinstalls the bundled payload and re-registers existing
routes. **More → Reset all routes** unregisters the handler and clears mappings,
keeping plugin binaries. **More → Uninstall** unregisters and removes this
product's plugin/handler files; active listener sessions must be closed first.
Neither action deletes a game prefix or Windows application. Reset/uninstall
ask for confirmation. Recoverable backups are retained under
`notproton/backups/url-handler-manager/`.

If another app owns a scheme, normal Apply refuses to take it over. Use
**More → Take over route associations** only when intentionally switching its
macOS default. Customized installed descriptors are detected; the app explains
that Apply/Repair replaces their settings and retains a backup.

Steam games and shortcuts are supported in this version; arbitrary Wine prefixes
outside Steam are not. An application's Windows protocol handler must already
be installed in the selected prefix. For DMM use `dmmgameplayer`. Scheme matching
routes the full URL, not individual hosts or paths.

Set launch-on-demand to request a Steam launch when no listener is ready. The
receiver waits up to 45 seconds. This does not automate Windows login. Leave it
off when the target application should already be running before a callback.

### Optional command-line installation

For advanced source-based use, `make cli-release` builds an optional
`notproton-plugin-url-handler.zip` containing the standalone installer.
It is not a public release asset; the DMG app installs everything itself. Extract it, copy `routes.example.json` to
`routes.json`, and run `./install.sh routes.json` from its `url-handler` directory.
Set `appID` to the compatibility/prefix ID and `launchID` to the Steam rungameid;
these can differ for non-Steam shortcuts. An optional absolute `prefix` selects
one exact prefix; omitting it preserves legacy AppID-only routing. Do not run the
legacy installer concurrently with the manager. Reserved schemes `http`, `https`,
`file` and `steam` are rejected.

## Change routes from the command line

The installed listener also supports per-AppID changes. This example enables
one scheme with launch-on-demand off, then applies pending changes:

```sh
bridge="$HOME/Library/Application Support/notproton/plugins/url-bridge/url-handler"
"$bridge" --save-route 2360381757 '1 0 dmmgameplayer'
"$bridge" --sync
```

The two flags are enable/disable and launch-on-demand. For example,
`'1 1 dmmgameplayer'` enables cold launch; `'0 0 dmmgameplayer'` removes the route.
`--save-route` derives a Steam launch ID from the numeric compatibility ID.
Use JSON and the installer if your shortcut needs an explicit launch ID.
`--sync` refuses to replace another app's existing scheme handler; use the
installer and approve the macOS handler change when intentionally switching.
Removing the last route and syncing unregisters the native app.

Disabling the Steam toggle prevents attachment on the next launch; it does not
remove the macOS protocol registration. Remove the route or uninstall the bridge
if you no longer want it to handle that scheme.

## Session lifecycle

The injected bootstrap attaches every Wine process to one listener per AppID
and prefix. Duplicate process attachments share the listener. It survives a
launcher exiting while another attached game/helper remains, then removes its
socket registration after the last process exits. Manager routes select an exact canonical prefix, including when multiple
prefixes share one AppID. Legacy routes without a prefix reject ambiguous
sessions. Old plain socket registrations still work for AppID-only routes. A lingering Wine background process can keep a listener alive.

Callbacks launch the original runner loader in the original prefix with plugin
and overlay injection state removed. Acknowledgment means that the Wine process
was started, not that the Windows app completed authentication. Callback contents
are kept out of bridge logs and route files.

## Build and verify

On macOS with Xcode Command Line Tools and Python 3:

```sh
make test
make release
```

The public release is `dist/NotProton-URL-Manager-<version>.dmg` with the
self-contained native app and an Applications shortcut. No separate plugin ZIP
is needed. `make app-zip` remains available as a developer convenience.
`make manager` builds just the manager app and its bundled payload.
`make test-manager` runs discovery, route editor and backend fixture tests.

The DMG is written to `dist/`. `make bundle` is an alias for `make release`;
old `.npplugin` build artifacts are obsolete.

The tests use temporary prefixes, fake Wine loaders and private sockets. They
cover URL preservation, scheme validation, route conflicts, shared ownership,
shutdown, both bootstrap slices, dyld startup injection and late `dlopen`.
To run the latter through NotProton's actual FEX loader source:

```sh
NP_URL_TEST_NPLOAD_SOURCE=/path/to/NotProton/plugin-host/npload.c make test
```

Run `make test-manager-macos` to test manager installation, registration conflicts,
explicit takeover, repair, reset and uninstall against a unique temporary scheme.
Run `sh test-sync-launch-services.sh` to test registration changes with unique
throwaway schemes. Run `sh test-launch-services.sh` for an actual macOS URL-open
event in your login session. These tests register and clean up only their own
schemes. They do not test a live Steam cold launch or a real Windows login.

## Uninstall

Run the installed `url-handler --unregister`, then remove
`plugins/40-url-handler.conf` and `plugins/url-bridge/` from NotProton's support
directory. Removing only the descriptor in NotProton does not unregister the
macOS app. Choose another default handler in macOS if needed.

## Release automation

`VERSION` contains the current M.m.p version. Push the matching `vM.m.p` tag to
run GitHub Actions: the workflow tests the bridge/manager, builds and verifies
the universal app and DMG, then publishes the DMG as a GitHub Release. Notes are
generated from commits since the previous stable version tag and augmented by
GitHub's generated notes and changelog link. The initial release covers the
repository's initial history. The app is ad-hoc signed, not Developer ID notarized.

Commit version/code changes first, create the tag on that commit, push the
commit, then push the tag. Never move an existing published version tag.
