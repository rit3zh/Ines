#!/bin/zsh
# Builds Inès, packs it into a DMG and (with --publish) puts it on GitHub Releases.
#
#   Tools/release/release.sh                 build build/release/Ines.dmg at the project's version
#   Tools/release/release.sh 1.1             same, stamped as version 1.1
#   Tools/release/release.sh 1.1 --publish   also tag v1.1 and create the GitHub release
#
# Release notes come from Tools/release/notes/<version>.md (GitHub's generated notes if missing).
#
# Notarization runs on its own once both exist:
#   - a "Developer ID Application" certificate in the keychain
#   - a notarytool profile:  xcrun notarytool store-credentials ines-notary
# Without them the app keeps its Apple Development signature and is not notarized.
set -euo pipefail

here=${0:A:h}
root=${here:h:h}
cd "$root"

version=""
publish=false
for arg in "$@"; do
	case $arg in
		--publish) publish=true ;;
		-h|--help) sed -n '2,14p' "$0" | cut -c3-; exit 0 ;;
		-*) print -u2 "Unknown option: $arg"; exit 64 ;;
		*) version=$arg ;;
	esac
done

step() { print -P "\n%F{magenta}▸%f %B$1%b" }
fail() { print -P "%F{red}✗%f $1" >&2; exit 1 }

project=( In*s.xcodeproj(N) )
(( ${#project} == 1 )) || fail "Could not find the Xcode project."
project=$project[1]
# The scheme's è may be composed differently from what we'd type, so take it from Xcode.
scheme=$(xcodebuild -list -json -project "$project" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["project"]["schemes"][0])')
[[ -n $version ]] || version=$(/usr/bin/grep -m1 -o '"MARKETING_VERSION": "[^"]*"' "$project/project.xcproj" | cut -d'"' -f4)
[[ $version =~ '^[0-9]+(\.[0-9]+){1,2}$' ]] || fail "Version '$version' should look like 1.0 or 1.0.1."
build_number=$(git rev-list --count HEAD)
tag="v$version"
notes="$here/notes/$version.md"

out="$root/build/release"
archive="$out/Ines.xcarchive"
dmg="$out/Ines.dmg"
notary_profile=${NOTARY_PROFILE:-ines-notary}

if $publish; then
	step "Checking the repo"
	command -v gh >/dev/null || fail "Install the GitHub CLI: brew install gh"
	gh auth status >/dev/null 2>&1 || fail "Sign in first: gh auth login"
	[[ -z $(git status --porcelain -- Sources Config "$project") ]] || fail "Sources, Config or the project have uncommitted changes. Commit them so the release matches its tag."
	git fetch -q origin
	[[ $(git rev-parse HEAD) == $(git rev-parse '@{u}') ]] || fail "HEAD isn't the same as its upstream. Push (or pull) first."
	gh release view "$tag" >/dev/null 2>&1 && fail "Release $tag already exists."
fi

developer_id=$(security find-identity -v -p codesigning | /usr/bin/grep -m1 -o '"Developer ID Application: [^"]*"' | tr -d '"' || true)
notarize=false
if [[ -n $developer_id ]] && xcrun notarytool history --keychain-profile "$notary_profile" >/dev/null 2>&1; then
	notarize=true
fi

step "Building $scheme $version ($build_number)"
rm -rf "$out"
mkdir -p "$out"
xcodebuild archive \
	-project "$project" -scheme "$scheme" -configuration Release \
	-destination "generic/platform=macOS" -archivePath "$archive" \
	MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build_number" \
	> "$out/build.log" 2>&1 || { /usr/bin/grep -E 'error:' "$out/build.log" | head -20; fail "Build failed. Full log: $out/build.log"; }

app=( "$archive"/Products/Applications/*.app(N) )
(( ${#app} == 1 )) || fail "The archive has no app in it."
app=$app[1]

if $notarize; then
	step "Signing with $developer_id"
	cat > "$out/export.plist" <<-EOF
		<?xml version="1.0" encoding="UTF-8"?>
		<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
		<plist version="1.0"><dict>
			<key>method</key><string>developer-id</string>
			<key>signingStyle</key><string>automatic</string>
		</dict></plist>
	EOF
	xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/export" -exportOptionsPlist "$out/export.plist" -quiet
	app=( "$out"/export/*.app )
	app=$app[1]
fi
codesign --verify --deep --strict "$app" || fail "The app's signature doesn't verify."
print "  $(codesign -dvv "$app" 2>&1 | /usr/bin/grep -m1 '^Authority=')"

step "Making the disk image"
venv="$root/build/.dmgbuild"
if [[ ! -x $venv/bin/dmgbuild ]]; then
	/usr/bin/python3 -m venv "$venv"
	"$venv/bin/pip" install -q --disable-pip-version-check "dmgbuild==1.6.5"
fi
stage="$out/stage/${app:t}"
mkdir -p "${stage:h}"
ditto "$app" "$stage"
xattr -cr "$stage"
"$venv/bin/dmgbuild" -s "$here/dmg-settings.py" \
	-D app="$stage" -D background="$here/background.tiff" \
	"Inès" "$dmg" > "$out/dmg.log" 2>&1 || { tail -20 "$out/dmg.log"; fail "dmgbuild failed."; }

# Check the app as users will get it. Shells launched from a downloaded app (an editor, an
# agent) tag every file they write with com.apple.provenance, which breaks a strict check.
mnt=$(mktemp -d)
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mnt" "$dmg"
dmg_ok=true
codesign --verify --deep --strict "$mnt"/*.app 2>/dev/null || dmg_ok=false
hdiutil detach -quiet "$mnt"
$dmg_ok || fail "The app in the DMG fails a strict signature check (stray file attributes). Run this script from Terminal.app."

if $notarize; then
	step "Notarizing (a few minutes)"
	codesign --sign "$developer_id" --timestamp "$dmg"
	xcrun notarytool submit "$dmg" --keychain-profile "$notary_profile" --wait
	xcrun stapler staple "$dmg"
	spctl --assess --type open --context context:primary-signature -v "$dmg"
fi

sha=$(shasum -a 256 "$dmg" | cut -d' ' -f1)
print -P "\n%F{green}✓%f $dmg  ($(du -h "$dmg" | cut -f1 | tr -d ' '))\n  sha256 $sha"
$notarize || print -P "  %F{yellow}Not notarized:%f first launch needs System Settings › Privacy & Security › Open Anyway."

if $publish; then
	step "Publishing $tag"
	note_args=(--generate-notes)
	[[ -f $notes ]] && note_args=(--notes-file "$notes")
	gh release create "$tag" "$dmg" --target "$(git rev-parse HEAD)" --title "Inès $version" "${note_args[@]}"
fi
