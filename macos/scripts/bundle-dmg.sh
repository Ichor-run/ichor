#!/usr/bin/env bash
# Builds, signs, notarizes and packages Ichor.app. Run it on the signing Mac:
#
#   macos/scripts/bundle-dmg.sh 0.1.0
#
# Results: macos/build/Ichor.dmg and macos/build/ichor.rb (the Homebrew cask).
#
#   ICHOR_HELPERS_DIR  use ichor, ichor-agent and ichor-cli from here instead of building them
#   ICHOR_TEAM_ID      Developer ID team (required for signing)
#   ICHOR_XCODEBUILD   xcodebuild command override (default: xcodebuild)
#   ICHOR_ASC_ENV      optional env file exporting ASC_KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID
#   ICHOR_BUILD        build number (default: commit count)
#   SKIP_NOTARIZE=1    sign and package only
set -euo pipefail

version="${1:-}"
if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "usage: $0 <major.minor.patch>" >&2
    exit 2
fi

macos="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(dirname "$macos")"
out="$macos/build"
team="${ICHOR_TEAM_ID:-}"
number="${ICHOR_BUILD:-$(git -C "$repo" rev-list --count HEAD)}"
xcode_bin="${ICHOR_XCODEBUILD:-xcodebuild}"
app="$out/Ichor.app"
dmg="$out/Ichor.dmg"
helpers="$app/Contents/Helpers"

fail() { echo "error: $*" >&2; exit 1; }

"$macos/scripts/check-swift-loc.sh"
[ -n "$team" ] || fail "set ICHOR_TEAM_ID to your Apple Developer Team ID"
command -v "$xcode_bin" >/dev/null || fail "$xcode_bin is not installed"
command -v xcodegen >/dev/null || fail "xcodegen is not installed"

rm -rf "$out"
mkdir -p "$out/bin" "$out/dmg"

# 1. Blood helpers
if [ -n "${ICHOR_HELPERS_DIR:-}" ]; then
    for name in ichor ichor-agent ichor-cli; do cp "$ICHOR_HELPERS_DIR/$name" "$out/bin/$name"; done
else
    PATH="$HOME/.blood/bin:$PATH"
    command -v blood >/dev/null || fail "blood is not installed (or set ICHOR_HELPERS_DIR)"
    export MACOSX_DEPLOYMENT_TARGET=14.0 BLOOD_CPU=generic
    (
        cd "$repo"
        blood pkg fetch
        blood build ichor.main --release -o "$out/bin/ichor"
        blood build ichor_agent.main --release -o "$out/bin/ichor-agent"
        blood build ichor_cli.main --release -o "$out/bin/ichor-cli"
    )
fi
for name in ichor ichor-agent ichor-cli; do
    file="$out/bin/$name"
    [ "$(lipo -archs "$file")" = arm64 ] || fail "$name is not an arm64 binary"
    if otool -L "$file" | tail -n +2 | grep -vE '^[[:space:]]+(/usr/lib/|/System/Library/)'; then
        fail "$name links the libraries above, which other Macs do not have"
    fi
    minos="$(vtool -show-build "$file" | awk '$1 == "minos" { print $2 }')"
    [ "${minos%%.*}" -le 14 ] || fail "$name needs macOS $minos (build with MACOSX_DEPLOYMENT_TARGET=14.0)"
done

# 2. App, unsigned: the helpers must be inside before the bundle is sealed
(cd "$macos" && xcodegen generate --quiet)
"$xcode_bin" -project "$macos/Ichor.xcodeproj" -scheme Ichor -configuration Release \
    -destination "generic/platform=macOS" -derivedDataPath "$out/derived" -packageAuthorizationProvider netrc \
    MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$number" CODE_SIGNING_ALLOWED=NO -quiet build
ditto "$out/derived/Build/Products/Release/Ichor.app" "$app"
mkdir -p "$helpers"
install -m 755 "$out/bin/ichor" "$out/bin/ichor-agent" "$out/bin/ichor-cli" "$helpers/"
install -m 644 "$repo/LICENSE" "$repo/THIRD-PARTY-NOTICES.md" "$app/Contents/Resources/"

[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = run.ichor.app ] || fail "wrong bundle identifier"
[ -f "$app/Contents/Resources/AppIcon.icns" ] || fail "the app icon is missing"

# 3. Sign from the inside out. Pick by hash: two certificates can share one name.
identity="$(security find-identity -v -p codesigning | awk -v team="($team)" '/Developer ID Application/ && index($0, team) { print $2; exit }')"
[ -n "$identity" ] || fail "no Developer ID Application certificate for team $team"
sign() { codesign --force --timestamp --options runtime --sign "$identity" "$@"; }
for name in ichor ichor-agent ichor-cli; do sign --identifier "run.ichor.helper.$name" "$helpers/$name"; done
sign --entitlements "$macos/IchorApp/Ichor.entitlements" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

# 4. Notarize the app, then the image, so both carry a ticket and open offline
notarize() {
    [ "${SKIP_NOTARIZE:-0}" = 1 ] && return 0
    local reply
    reply="$(
        if [ -n "${ICHOR_ASC_ENV:-}" ] && [ -f "$ICHOR_ASC_ENV" ]; then
            # shellcheck disable=SC1090
            source "$ICHOR_ASC_ENV"
        fi
        : "${ASC_KEY_PATH:?set ASC_KEY_PATH or ICHOR_ASC_ENV}"
        : "${ASC_KEY_ID:?set ASC_KEY_ID or ICHOR_ASC_ENV}"
        : "${ASC_ISSUER_ID:?set ASC_ISSUER_ID or ICHOR_ASC_ENV}"
        xcrun notarytool submit "$1" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" \
            --wait --output-format json
    )"
    [ "$(plutil -extract status raw - <<<"$reply")" = Accepted ] || fail "notarization of $1: $reply"
    xcrun stapler staple "$2"
}
ditto -c -k --keepParent "$app" "$out/Ichor.zip"
notarize "$out/Ichor.zip" "$app"

ditto "$app" "$out/dmg/Ichor.app"
ln -s /Applications "$out/dmg/Applications"
hdiutil create -quiet -volname Ichor -srcfolder "$out/dmg" -fs HFS+ -format UDZO "$dmg"
codesign --force --timestamp --sign "$identity" "$dmg"
notarize "$dmg" "$dmg"
if [ "${SKIP_NOTARIZE:-0}" != 1 ]; then
    spctl --assess --type execute --verbose=2 "$app"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
fi

# 5. Homebrew cask
sha="$(shasum -a 256 "$dmg" | cut -d ' ' -f 1)"
sed -e '/^# Template/d' -e "s/version \"0.0.0\"/version \"$version\"/" -e "s/sha256 \"0*\"/sha256 \"$sha\"/" \
    "$macos/Casks/ichor.rb" > "$out/ichor.rb"

rm -rf "$out/dmg" "$out/derived" "$out/Ichor.zip"
echo "built $dmg ($version build $number, sha256 $sha)"
