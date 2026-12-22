#!/bin/bash
# Build a local, ad-hoc signed app. No Developer ID, notarization or publication.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    printf '%s\n' 'Usage: bash Scripts/package.sh [--skip-build --binary PATH] [--output-dir DIR] [--app-only]'
}

out="$PWD/dist"
binary=""
build=1
image=1
while (( $# )); do
    case "$1" in
        --skip-build) build=0 ;;
        --binary) binary="${2:?Missing executable path}"; shift ;;
        --output-dir) out="${2:?Missing destination}"; shift ;;
        --app-only) image=0 ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
    shift
done
if [[ "$build" == 0 && -z "$binary" ]] || [[ "$build" == 1 && -n "$binary" ]]; then
    usage >&2
    exit 2
fi
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
app="$out/ClaudeDeck.app"
dmg="$out/ClaudeDeck.dmg"
if [[ -e "$app" || -L "$app" || ( "$image" == 1 && ( -e "$dmg" || -L "$dmg" ) ) ]]; then
    printf 'Output exists. Choose a fresh --output-dir in place of %s\n' "$out" >&2
    exit 1
fi
if (( build )); then
    /usr/bin/swift build -c release --product ClaudeDeck
    binary="$(/usr/bin/swift build -c release --show-bin-path)/ClaudeDeck"
fi
if [[ ! -f "$binary" || ! -x "$binary" ]]; then
    printf 'Executable unavailable at %s\n' "$binary" >&2
    exit 1
fi

stage=$(mktemp -d "$out/.package.XXXXXXXX")
mounted=""
cleanup_package() {
    if [[ -n "$mounted" ]]; then
        /usr/bin/hdiutil detach "$mounted" || return 1
    fi
    rm -rf "$stage"
}
trap cleanup_package EXIT
bundle="$stage/payload/ClaudeDeck.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$binary" "$bundle/Contents/MacOS/ClaudeDeck"
cp Resources/Info.plist "$bundle/Contents/Info.plist"
/usr/bin/plutil -lint "$bundle/Contents/Info.plist"
/usr/bin/swift -module-cache-path "$PWD/.build/package-modules" Scripts/MakeIcon.swift "$bundle/Contents/Resources/AppIcon.icns"
/usr/bin/codesign --force --sign - --timestamp=none "$bundle"
/usr/bin/codesign --verify --strict --verbose=2 "$bundle"

if (( image )); then
    # makehybrid can add FinderInfo to the signed icon and invalidate the app inside the DMG.
    ln -s /Applications "$stage/payload/Applications"
    /usr/bin/hdiutil create -fs HFS+ -volname ClaudeDeck -srcfolder "$stage/payload" -format UDZO "$stage/ClaudeDeck.dmg"
    /usr/bin/hdiutil verify "$stage/ClaudeDeck.dmg"
    mkdir "$stage/check"
    /usr/bin/hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$stage/check" "$stage/ClaudeDeck.dmg"
    mounted="$stage/check"
    /usr/bin/codesign --verify --deep --strict --verbose=2 "$mounted/ClaudeDeck.app"
    /usr/bin/cmp "$bundle/Contents/MacOS/ClaudeDeck" "$mounted/ClaudeDeck.app/Contents/MacOS/ClaudeDeck"
    [[ "$(readlink "$mounted/Applications")" == /Applications ]]
    /usr/bin/hdiutil detach "$mounted"
    mounted=""
    mv -n "$stage/ClaudeDeck.dmg" "$dmg"
    printf 'Disk image: %s\n' "$dmg"
fi
mv -n "$bundle" "$app"
printf 'App: %s\n' "$app"
