# NotProton URL Handler

A standalone NotProton session-helper plugin that routes macOS custom URLs to the Wine session for a Steam game or shortcut. It needs a NotProton build with [session-helper support](https://github.com/NotProtonNot/NotProton/pull/300).

## Install from NotProton

Run `make bundle` and select `build/URL Handler.npplugin` using **Install Plugin Bundle** on NotProton’s Plugins page. In Steam, open the target shortcut’s **Properties → Compatibility**, enable **macOS URL Handler**, and enter the schemes under **Configure…**. Click **Sync now** when the banner appears, or restart Steam to sync pending changes. Disabling the last enabled route unregisters the bridge at the next sync. Removing the plugin from NotProton unregisters it immediately.

For DMM, enter `dmmgameplayer` on the DMM Game Player shortcut. The plugin uses DMM’s executable and validates the callback shape automatically.

## Manual setup

1. Copy `routes.dmm.example.json` to `routes.json` and replace the route IDs with those for your shortcut. The example uses the IDs from the development machine. Use a lower-case scheme without the colon.
2. Run `./install.sh routes.json` from your macOS login session. It builds the native bridge, installs it under `~/Library/Application Support/notproton/plugins/url-bridge/`, and registers the configured schemes with Launch Services. macOS may ask you to approve a change of default handler. Re-run the installer to change which schemes the app declares.
3. Enable **macOS URL Handler** in the target shortcut’s Steam Compatibility page, then launch the shortcut. For DMM, enable it on the DMM Game Player shortcut and log in through DMM as usual.

Each route has an `appID` matching the NotProton compatibility app ID and a `launchID` used in Steam’s `steam://rungameid/…` URL. Non-Steam shortcuts can have distinct IDs. Set `launchOnDemand` to `true` to let the bridge request that Steam start the shortcut and wait up to 45 seconds for its helper. The plugin must already be enabled on that shortcut.

By default, Wine's `start.exe` dispatches to the Windows protocol handler installed in the prefix. Set `windowsExecutable` when an app expects the callback URL directly as an argument. The DMM example uses that path and also checks the callback’s host, path, and presence of its query parameter.

The session helper serves a private Unix socket until the launcher exits or stops it. The macOS app opens on demand and exits after handing off the URL. A handoff acknowledges that the Wine process was started. Authentication is handled by the Windows app. Callback contents are kept out of bridge logs and route files.

## Verification

Run `make test` from the repo on macOS. It uses a fake Wine loader and a temporary socket to check URL delivery, scheme filtering, and session cleanup. Run `sh test-sync-launch-services.sh` to exercise registration, scheme changes and unregistration. Run `sh test-launch-services.sh` after building to exercise an actual macOS URL-open event in your login session. It registers and removes a unique test scheme and uses the same fake loader.

## Uninstall

Unregister `NotProton URL Handler.app` from Launch Services using `lsregister -u` with its installed path, then remove the `40-url-handler.conf` descriptor and the `url-bridge` folder. The old DMM bridge can be registered again from its original location if needed.
