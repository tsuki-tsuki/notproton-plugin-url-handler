#!/bin/sh
set -eu
base="$HOME/Library/Application Support/notproton"
mkdir -p "$base"
root=$(mktemp -d "$base/.npurlsync.XXXXXX")
export NP_URL_ROOT="$root"
tool="$root/url-handler"
app="$root/NotProton URL Handler.app"
scheme="npurlsync-$$"
extra="$scheme-extra"
cleanup() {
  "$tool" --unregister || :
  rm -rf "$root"
}
trap cleanup EXIT
install -m 700 build/url-handler "$tool"
test "$("$tool" --default-handler "$scheme:probe")" = 'no default handler'
"$tool" --save-route 42 "1 0 $scheme"
"$tool" --sync
test "$("$tool" --default-handler "$scheme:probe")" = "$app"
"$tool" --save-route 42 "1 1 $scheme"
cp "$app/Contents/Info.plist" "$root/previous-plist"
"$tool" --sync
cmp "$app/Contents/Info.plist" "$root/previous-plist"
"$tool" --save-route 42 "1 0 $scheme,$extra"
"$tool" --sync
test "$("$tool" --default-handler "$extra:probe")" = "$app"
"$tool" --save-route 42 "1 0 $extra"
"$tool" --sync
test "$("$tool" --default-handler "$scheme:probe")" = 'no default handler'
"$tool" --save-route 42 "0 0 $extra"
"$tool" --sync
test "$("$tool" --default-handler "$extra:probe")" = 'no default handler'
test ! -e "$app"
if "$tool" --pending; then exit 1; fi
"$tool" --save-route 42 "1 0 $scheme"
"$tool" --sync
test "$("$tool" --default-handler "$scheme:probe")" = "$app"
"$tool" --save-route 42 "0 0 $scheme"
"$tool" --sync
echo 'Launch Services add, update, removal and empty registry passed'
