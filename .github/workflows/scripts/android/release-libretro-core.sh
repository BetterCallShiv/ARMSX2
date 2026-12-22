#!/usr/bin/env bash
set -euo pipefail

ASSET=armsx2_libretro_android-arm64-v8a.zip
LATEST=android-latest
PREVIOUS=android-previous
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fail() {
	echo "::error title=$1::$2"
	exit 1
}

has() {
	grep -qxF "$1" "$WORK/tags"
}

fetch() {
	mkdir -p "$WORK/$1"
	gh release download "$1" --pattern "$ASSET" --dir "$WORK/$1"
	gh release view "$1" --json body --jq .body | tr -d '\r' > "$WORK/$1/notes.md"
}

sources() {
	grep -oE 'https://github.com/[^ ]+/commit/[0-9a-f]{40}' "$1/notes.md" || true
}

put() {
	local tag="$1" title="$2" source="$3" kind="$4"
	unzip -tq "$source/$ASSET" > /dev/null || fail "Release stopped" "$ASSET is damaged."
	[ "$(unzip -Z1 "$source/$ASSET" | grep -c '\.so$')" -eq 1 ] || fail "Release stopped" "There is no core in $ASSET."
	if has "$tag"; then
		gh release upload "$tag" "$source/$ASSET" --clobber
		gh release edit "$tag" --title "$title" --notes-file "$source/notes.md"
	else
		gh release create "$tag" "$source/$ASSET" --target master --title "$title" --notes-file "$source/notes.md" "$kind"
	fi
	echo "::notice title=$title::$(sha256sum "$source/$ASSET" | cut -d' ' -f1)"
}

gh release list --limit 100 --json tagName --jq '.[].tagName' > "$WORK/tags"

case "${1:-}" in
publish)
	if has "$LATEST"; then
		fetch "$LATEST"
		if [ "$(sources "$2")" != "$(sources "$WORK/$LATEST")" ]; then
			put "$PREVIOUS" "Previous core" "$WORK/$LATEST" --prerelease
		fi
	fi
	put "$LATEST" "PS2 core for AlphaLemuroid" "$2" --latest
	;;
restore)
	has "$PREVIOUS" || fail "Nothing to restore" "There is no previous core."
	fetch "$PREVIOUS"
	put "$LATEST" "PS2 core for AlphaLemuroid" "$WORK/$PREVIOUS" --latest
	;;
*)
	echo "Syntax: $0 publish <directory> | restore"
	exit 1
	;;
esac
