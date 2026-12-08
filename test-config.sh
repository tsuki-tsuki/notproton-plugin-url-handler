#!/bin/sh
set -eu
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export NP_URL_ROOT="$root"
bin="$PWD/build/url-handler"
mkdir -p "$root"
"$bin" --save-route 42 '1 1 alpha,beta'
"$bin" --save-route 43 '1 0 gamma'
"$bin" --pending
if "$bin" --save-route 44 '1 0 BETA'; then exit 1; fi
"$bin" --save-route 42 '0 1 alpha,beta'
"$bin" --save-route 44 '1 0 beta'
"$bin" --save-route 43 '0 0 gamma'
"$bin" --save-route 44 '0 0 beta'
"$bin" --sync
if "$bin" --pending; then exit 1; fi
test ! -e "$root/routes.json"
dmm_id=2360381757
"$bin" --save-route "$dmm_id" '1 0 dmmgameplayer'
expected='{"dmmgameplayer":{"appID":"2360381757","launchID":"10137762452423573504","launchOnDemand":false}}'
test "$(cat "$root/pending-routes.json")" = "$expected" || {
  echo 'Expected only generic route fields for dmmgameplayer'
  exit 1
}
echo 'Per-game routing, conflicts, and empty registry passed'
