#!/bin/sh
set -eu
root=$(mktemp -d /tmp/npurltest.XXXXXX)
helper=
trap '[ -z "$helper" ] || kill "$helper" 2>/dev/null || :; rm -rf "$root"' EXIT
export NP_URL_ROOT="$root"
bin="$PWD/build/url-handler"
test -x "$bin" || { echo 'Missing URL handler executable'; exit 1; }
mkdir -p "$root/42/pfx"
cat > "$root/routes.json" <<'JSON'
{"example-login":{"appID":"42","launchID":"123","launchOnDemand":false,"host":"old-host","path":"/old-path","requiredQueryParameter":"old-param","windowsExecutable":"old.exe"}}
JSON
cat > "$root/wine" <<'LOADER'
#!/bin/sh
printf '%s\n' "$WINEPREFIX" "$@" > "$NP_URL_ROOT/delivered"
LOADER
chmod +x "$root/wine"
if "$bin" --deliver 'unknown:callback'; then exit 1; fi
if "$bin" --deliver 'example-login:callback'; then exit 1; fi
"$bin" "$$" "$root/wine" "$root/42/pfx" &
helper=$!
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  if [ -f "$root/sessions/42.$helper" ]; then break; fi
  sleep 0.2
done
"$bin" --deliver 'EXAMPLE-LOGIN://login/path?a=b%26c'
for attempt in 1 2 3 4 5; do
  if [ -f "$root/delivered" ]; then break; fi
  sleep 0.2
done
printf '%s\n' "$root/42/pfx" start.exe 'EXAMPLE-LOGIN://login/path?a=b%26c' | cmp - "$root/delivered"
kill "$helper"
wait "$helper"
test ! -e "$root/sessions/42.$helper"
helper=
echo 'Warm callback and helper cleanup passed'
