#!/usr/bin/env bash
set -euo pipefail

ASSET=armsx2_libretro_android-arm64-v8a.zip
BRANCH=master
TEST=android-test
LATEST=android-latest
PREVIOUS=android-previous
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fail() {
	echo "::error title=$1::$2"
	exit 1
}

fetch() {
	mkdir -p "$WORK/$1"
	gh release download "$1" --pattern "$ASSET" --dir "$WORK/$1"
	gh release view "$1" --json body --jq .body > "$WORK/$1/notes.md"
}

put() {
	local tag="$1" title="$2" source="$3" kind="$4"
	unzip -tq "$source/$ASSET" > /dev/null || fail "Release stopped" "$ASSET is damaged."
	[ "$(unzip -Z1 "$source/$ASSET" | grep -c '\.so$')" -eq 1 ] || fail "Release stopped" "There is no core in $ASSET."
	if grep -qxF "$tag" "$WORK/tags"; then
		gh release upload "$tag" "$source/$ASSET" --clobber
		gh release edit "$tag" --title "$title" --notes-file "$source/notes.md"
	else
		gh release create "$tag" "$source/$ASSET" --target "$BRANCH" --title "$title" --notes-file "$source/notes.md" "$kind"
	fi
	echo "::notice title=$title::$(sha256sum "$source/$ASSET" | cut -d' ' -f1)"
}

has() {
	grep -qxF "$1" "$WORK/tags"
}

gh release list --limit 100 --json tagName --jq '.[].tagName' > "$WORK/tags"

case "${1:-}" in
test)
	put "$TEST" "Test core" "$2" --prerelease
	;;
publish)
	has "$TEST" || fail "Nothing to publish" "Build a test core first."
	fetch "$TEST"
	if has "$LATEST"; then
		fetch "$LATEST"
		if cmp -s "$WORK/$TEST/$ASSET" "$WORK/$LATEST/$ASSET"; then
			echo "::notice title=Nothing to do::The test core is already published."
			exit 0
		fi
		put "$PREVIOUS" "Previous core" "$WORK/$LATEST" --prerelease
	fi
	put "$LATEST" "ARMSX2 core for Android" "$WORK/$TEST" --latest
	;;
restore)
	has "$PREVIOUS" || fail "Nothing to restore" "There is no previous core."
	fetch "$PREVIOUS"
	put "$LATEST" "ARMSX2 core for Android" "$WORK/$PREVIOUS" --latest
	;;
*)
	echo "Syntax: $0 test <directory> | publish | restore"
	exit 1
	;;
esac
