#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
	echo "Syntax: $0 <info-directory> [sha256-file]"
	exit 1
fi

INFO="$1"
SHA_FILE="${2:-}"
URL="${UPSTREAM_URL:-https://github.com/ARMSX2/ARMSX2.git}"
FORK="${GITHUB_REPOSITORY:-BetterCallShiv/ARMSX2}"
MASTER=refs/remotes/upstream/master
CODE=(pcsx2-libretro pcsx2 common 3rdparty cmake bin/resources bin/resources-overlay)

commit_in() {
	{ grep -oiE "$2/commit/[0-9a-f]{40}" "$1" 2> /dev/null || true; } | head -n 1 | grep -oE '[0-9a-f]{40}$' || true
}

known() {
	[ -n "$1" ] && git cat-file -e "$1^{commit}" 2> /dev/null
}

changes() {
	git log --no-merges --abbrev=7 --format='- %h %s' "$@" | { grep -vE '^- [0-9a-f]+ (Android|iOS|tvOS|macOS|Windows|Qt|SDL|Tests?|Catalog|Merge)\b' || true; }
}

mkdir -p "$INFO"
OURS=$(git rev-parse HEAD)
BASE=""
DATE=""

if git fetch --quiet "$URL" "+refs/heads/master:$MASTER" 2> /dev/null; then
	BASE=$(git merge-base HEAD "$MASTER" || true)
fi

if [ -z "$BASE" ]; then
	FALLBACK=$(commit_in "${SHIPPED:-/dev/null}" ARMSX2/ARMSX2)
	if known "$FALLBACK"; then
		BASE="$FALLBACK"
	fi
fi

if [ -n "$BASE" ]; then
	DATE=$(git show -s --format=%cI "$BASE")
	git diff --binary "$BASE" HEAD > "$INFO/changes.patch"
else
	: > "$INFO/changes.patch"
fi

SO_SHA256=""
if [ -n "$SHA_FILE" ] && [ -f "$SHA_FILE" ]; then
	SO_SHA256=$(cut -d' ' -f1 "$SHA_FILE")
fi

OLD_COMMIT=$(commit_in "${SHIPPED:-/dev/null}" ARMSX2/ARMSX2)
OLD_OURS=$(commit_in "${SHIPPED:-/dev/null}" "$FORK")
if [ -n "$BASE" ]; then
	known "$OLD_OURS" && NEW_OURS=(HEAD --not "$BASE" "$OLD_OURS") || NEW_OURS=(HEAD --not "$BASE")
	known "$OLD_COMMIT" && NEW_THEIRS=("$BASE" --not "$OLD_COMMIT") || NEW_THEIRS=(--max-count=60 "$BASE")
	{
		changes "${NEW_OURS[@]}" -- "${CODE[@]}"
		changes "${NEW_THEIRS[@]}" -- pcsx2-libretro
		changes "${NEW_THEIRS[@]}" -- "${CODE[@]}"
	} | awk '!seen[$0]++' > "$INFO/changes.txt"
else
	known "$OLD_OURS" && NEW_OURS=(HEAD --not "$OLD_OURS") || NEW_OURS=(--max-count=60 HEAD)
	changes "${NEW_OURS[@]}" -- "${CODE[@]}" | awk '!seen[$0]++' > "$INFO/changes.txt"
fi

{
	echo "PS2 core for AlphaLemuroid (Android, arm64-v8a)"
	echo
	if [ -n "$BASE" ]; then
		echo "- ARMSX2: https://github.com/ARMSX2/ARMSX2/commit/$BASE (${DATE%%T*})"
	fi
	echo "- Our changes: https://github.com/$FORK/commit/$OURS (also in the zip as changes.patch)"
	if [ -n "$SO_SHA256" ]; then
		echo "- Android .so SHA-256: \`$SO_SHA256\`"
	fi
	echo
	echo "## Changes"
	echo
	head -n 40 "$INFO/changes.txt"
	COUNT=$(wc -l < "$INFO/changes.txt")
	[ "$COUNT" -gt 0 ] || echo "Nothing new in the core."
	[ "$COUNT" -le 40 ] || echo "- and $((COUNT - 40)) more"
} > "$INFO/notes.md"
rm "$INFO/changes.txt"
cat "$INFO/notes.md"
