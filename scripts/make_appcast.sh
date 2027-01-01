#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(cat "$ROOT/VERSION")"
TOOLS="${SPARKLE_BIN:-$ROOT/.build/artifacts/sparkle/Sparkle/bin}"
ZIP="ClipPin-$VERSION-macOS-universal.zip"
RELEASE="https://github.com/Jafekin/ClipPin/releases/download/v$VERSION/"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Use only the current release. generate_appcast otherwise also processes and
# moves unrelated archives sitting in dist/.
(cd "$ROOT/dist" && shasum -a 256 -c "$ZIP.sha256")
cp "$ROOT/dist/$ZIP" "$WORK/"
if [[ -f "$ROOT/docs/releases/v$VERSION.md" ]]; then
    cp "$ROOT/docs/releases/v$VERSION.md" "$WORK/${ZIP%.zip}.md"
fi

# The private key stays off the command line and out of the staging directory.
key="${CLIPPIN_SPARKLE_KEY:-}"
unset CLIPPIN_SPARKLE_KEY
run_tool() {
    local tool="$1"
    shift
    if [[ -n "$key" ]]; then
        printf '%s\n' "$key" | "$TOOLS/$tool" --ed-key-file - "$@"
    else
        "$TOOLS/$tool" --account com.jafekin.ClipPin "$@"
    fi
}
# Installed copies check updates with the public key built into the app. Stop if this key does not
# match it. sign_update --verify would not notice, because it checks with the same private key.
public_key="$(plutil -extract SUPublicEDKey raw "$ROOT/dist/ClipPin.app/Contents/Info.plist")"
swift "$ROOT/scripts/verify_update_signature.swift" \
    "$public_key" "$(run_tool sign_update -p "$ROOT/dist/$ZIP")" "$ROOT/dist/$ZIP"
run_tool generate_appcast --download-url-prefix "$RELEASE" --maximum-deltas 0 --embed-release-notes "$WORK"
feed="$WORK/appcast.xml"
run_tool sign_update --verify "$feed"
read_field() {
    xmllint --nonet --xpath "string(/rss/channel/item/$1)" "$feed"
}
test "$(read_field '*[local-name()="version"]')" = "$VERSION"
test "$(read_field 'enclosure/@url')" = "$RELEASE$ZIP"
signature="$(read_field 'enclosure/@*[local-name()="edSignature"]')"
test -n "$signature"
run_tool sign_update --verify "$ROOT/dist/$ZIP" "$signature"
mv "$feed" "$ROOT/dist/appcast.xml"
echo "==> Verified the signed feed and $ZIP"
