#!/bin/sh
set -eu
root=$(mktemp -d "$HOME/Library/Application Support/notproton/.npurlmac.XXXXXX")
scheme="npurltest-$$"
bin="$PWD/build/url-handler"
installed="$root/Library/Application Support/notproton/plugins/url-bridge"
app="$installed/NotProton URL Handler.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
helper=
cleanup() {
  if [ -n "$helper" ]; then
    kill "$helper" 2>/dev/null || :
    wait "$helper" || :
  fi
  "$lsregister" -u "$app" >/dev/null 2>&1 || :
  rm -rf "$root"
}
trap cleanup EXIT
export NP_URL_ROOT="$installed"
mkdir -p "$root/42/pfx"
printf '{"%s":{"appID":"42","launchID":"123","launchOnDemand":false}}\n' "$scheme" > "$root/routes.json"
cat > "$root/wine" <<'LOADER'
#!/bin/sh
printf '%s\n' "$WINEPREFIX" "$@" > "$NP_URL_ROOT/delivered"
LOADER
chmod +x "$root/wine"
HOME="$root" ./install.sh "$root/routes.json"
"$bin" --default-handler "$scheme:registration-check"
"$bin" --session-helper "$$" "$root/wine" "$root/42/pfx" &
helper=$!
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  if [ -f "$root/sessions/42.$helper" ]; then break; fi
  sleep 0.2
done
callback="$scheme://callback/path?a=b%26c"
/usr/bin/open "$callback"
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  if [ -f "$installed/delivered" ]; then break; fi
  sleep 0.3
done
printf '%s\n' "$root/42/pfx" start.exe "$callback" | cmp - "$installed/delivered"
echo 'macOS Launch Services delivered the custom URL'
