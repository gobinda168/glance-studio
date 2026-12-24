#!/bin/sh
# Signs an app bundle inside-out, with the first of these that this Mac has:
#   1. a "Developer ID Application" certificate: the one other Macs trust once the app is notarized (scripts/release.sh)
#   2. the self-signed "Glance Local Signing" certificate, which only keeps macOS's grants across rebuilds on this Mac
#   3. ad hoc, with a note
#   scripts/sign-app.sh <App.app>
# With GLANCE_RELEASE=1 only a Developer ID will do. Nested code (Sparkle's XPC services, Autoupdate, Updater.app,
# frameworks, the Dock tile plug-in) is signed first; the app last.
set -eu
identity="Glance Local Signing" # created by: scripts/build.sh signing-identity
app="${1:?usage: scripts/sign-app.sh <App.app>}"
[ -d "$app/Contents" ] || { echo "error: $app is not an app bundle" >&2; exit 1; }

timestamp="--timestamp=none"
id="$(security find-identity -v -p codesigning | awk '/"Developer ID Application: / { print $2; exit }')"
if [ -n "${GLANCE_RELEASE:-}" ]; then
  [ -n "$id" ] || { echo "error: no Developer ID Application certificate (see docs/maintainers.md)" >&2; exit 1; }
  timestamp="--timestamp" # notarization needs Apple's secure timestamp; other builds stay offline
elif [ -n "$id" ]; then
  :
elif security find-certificate -c "$identity" >/dev/null 2>&1; then
  id="$identity"
else
  echo "note: no \"$identity\" certificate, signing ad hoc (run: scripts/build.sh signing-identity)" >&2
  id="-"
fi

# Notarization needs the hardened runtime on every executable.
sign() { codesign --force --sign "$id" --options runtime "$timestamp" "$@"; }

# Deepest first, so a bundle is signed after everything inside it. Sparkle's Autoupdate helper and Glance's `glance` helper are bare executables.
find "$app/Contents" \( -name "*.xpc" -o -name "*.app" -o -name "*.framework" -o -name "*.plugin" -o -name "*.dylib" \
    -o -name Autoupdate -o \( -type f -name glance \) \) \
  -not -path "*/Versions/Current/*" -print \
  | awk '{ print gsub("/", "/") " " $0 }' | sort -rn | cut -d' ' -f2- \
  | while IFS= read -r nested; do
    case "$nested" in
      # Its application-identifier entitlement belongs to Sparkle's own team; Sparkle's docs say to sign without it.
      */Autoupdate) sign "$nested" ;;
      *) sign --preserve-metadata=entitlements "$nested" ;;
    esac
  done
sign --preserve-metadata=entitlements "$app"
codesign --verify --deep --strict "$app"
