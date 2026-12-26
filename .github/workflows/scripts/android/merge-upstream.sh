#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 2 ]; then
	echo "Syntax: $0 <version | newest> <info-directory>"
	exit 1
fi

VERSION="$1"
INFO="$2"
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
URL="${UPSTREAM_URL:-https://github.com/ARMSX2/ARMSX2.git}"
MASTER=refs/remotes/upstream/master
KEEP_WORKFLOWS=(
	".github/workflows/libretro_android.yml"
	".github/workflows/sync-upstream.yml"
)

fail() {
	echo "::error title=$1::$2"
	exit 1
}

changes() {
	git log --no-merges --abbrev=7 --format='- %h %s' "$@" | { grep -vE '^- [0-9a-f]+ (Android|iOS|tvOS|macOS|Windows|Qt|SDL|Tests?|Catalog|Merge)\b' || true; }
}

mkdir -p "$INFO"
git fetch --quiet "$URL" "+refs/heads/master:$MASTER" "+refs/tags/*:refs/tags/*"
BASE=$(git merge-base HEAD "$MASTER")

case "$VERSION" in
newest | "")
	WANTED=$MASTER
	;;
*)
	WANTED=$VERSION
	;;
esac

COMMIT=$(git rev-parse --verify --quiet "$WANTED^{commit}") || fail "Unknown version" "ARMSX2 has no version '$VERSION'."
git merge-base --is-ancestor "$COMMIT" "$MASTER" || fail "Unknown version" "'$VERSION' is not on the main branch of ARMSX2."
SHORT=$(git rev-parse --short=10 "$COMMIT")
DATE=$(git show -s --format=%cI "$COMMIT")

if [ "$COMMIT" = "$BASE" ] || git merge-base --is-ancestor "$COMMIT" HEAD; then
	echo "::notice title=ARMSX2::$SHORT is already in master."
	{
		echo "SYNC_STATUS=up_to_date"
		echo "UPSTREAM_SHA=$COMMIT"
		echo "UPSTREAM_SHORT=$SHORT"
		echo "UPSTREAM_DATE=${DATE%%T*}"
	} > "$INFO/status.env"
	exit 0
fi

export GIT_AUTHOR_NAME="github-actions[bot]"
export GIT_AUTHOR_EMAIL="41898282+github-actions[bot]@users.noreply.github.com"
export GIT_AUTHOR_DATE="$DATE"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME"
export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
export GIT_COMMITTER_DATE="$DATE"

git merge --no-ff --no-commit "$COMMIT" || true
git rev-parse --verify --quiet MERGE_HEAD > /dev/null || fail "Sync stopped" "ARMSX2 $SHORT could not be merged."

while IFS= read -r wf; do
	[ -n "$wf" ] || continue
	keep=false
	for allowed in "${KEEP_WORKFLOWS[@]}"; do
		if [ "$wf" = "$allowed" ]; then
			keep=true
			break
		fi
	done
	if [ "$keep" = false ]; then
		git rm -q -f -- "$wf"
	fi
done < <(git ls-files -- '.github/workflows/*.yml' '.github/workflows/*.yaml' | sort -u)

FILES=$(git diff --name-only --diff-filter=U | paste -sd ' ' -)
[ -z "$FILES" ] || fail "Sync stopped" "ARMSX2 $SHORT conflicts with our fork in: $FILES."

bash "$SCRIPT_DIR/verify-fork-guards.sh"

git commit -q -m "Merge ARMSX2 $SHORT"

changes "$COMMIT" --not "$BASE" > "$INFO/changes.txt"
{
	echo "Syncs upstream ARMSX2/ARMSX2 commit https://github.com/ARMSX2/ARMSX2/commit/$COMMIT (${DATE%%T*}) into \`master\`."
	echo
	echo "## Upstream changes"
	echo
	head -n 40 "$INFO/changes.txt"
	COUNT=$(wc -l < "$INFO/changes.txt")
	[ "$COUNT" -gt 0 ] || echo "No non-filtered commit lines."
	[ "$COUNT" -le 40 ] || echo "- and $((COUNT - 40)) more"
	echo
	echo "---"
	echo "All fork guards passed. Merging this PR will trigger a test artifact build on \`master\` (it will **not** overwrite \`android-latest\` until you run a manual release dispatch)."
} > "$INFO/pr-body.md"
rm "$INFO/changes.txt"

{
	echo "SYNC_STATUS=merged"
	echo "UPSTREAM_SHA=$COMMIT"
	echo "UPSTREAM_SHORT=$SHORT"
	echo "UPSTREAM_DATE=${DATE%%T*}"
} > "$INFO/status.env"
cat "$INFO/pr-body.md"
