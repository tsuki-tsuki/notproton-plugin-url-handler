#!/bin/sh
set -eu
if [ "$#" -ne 1 ]; then
  echo "Usage: $0 routes.json" >&2
  exit 2
fi
source_routes=$1
case "$source_routes" in /*) ;; *) source_routes="$PWD/$source_routes";; esac
cd "$(dirname "$0")"
if [ -f Makefile ]; then
  make build
else
  test -x build/url-handler && test -f build/url-handler.dylib
fi
support="${NOTPROTON_SUPPORT_DIR:-$HOME/Library/Application Support/notproton}"
install_root="$support/plugins/url-bridge"
app="$install_root/NotProton URL Handler.app"
stage=$(mktemp -d /tmp/npurl-install.XXXXXX)
trap 'rm -rf "$stage"' EXIT
umask 077
cp "$source_routes" "$stage/routes.json"
NP_URL_ROOT="$stage" build/url-handler --write-routes "$stage/routes.json"
mkdir -p "$stage/app/Contents/MacOS"
NP_URL_ROOT="$stage" build/url-handler --write-plist "$stage/app/Contents/Info.plist"
cp build/url-handler "$stage/app/Contents/MacOS/url-handler"
codesign --force --sign - "$stage/app"
mkdir -p "$app/Contents/MacOS"
install -m 600 "$stage/app/Contents/Info.plist" "$app/Contents/Info.plist"
install -m 700 "$stage/app/Contents/MacOS/url-handler" "$app/Contents/MacOS/url-handler"
if [ -d "$stage/app/Contents/_CodeSignature" ]; then
  mkdir -p "$app/Contents/_CodeSignature"
  install -m 600 "$stage/app/Contents/_CodeSignature/CodeResources" "$app/Contents/_CodeSignature/CodeResources"
fi
codesign --verify "$app"
install -m 600 "$stage/routes.json" "$install_root/routes.json"
install -m 700 build/url-handler "$install_root/url-handler"
install -m 700 build/url-handler.dylib "$install_root/url-handler.dylib"
install -m 600 url-handler.conf "$support/plugins/40-url-handler.conf"
NP_URL_ROOT="$install_root" build/url-handler --register "$app"
echo "Installed $app"
