#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 2 ]; then
	echo "Syntax: $0 <version | newest | same> <info-directory>"
	exit 1
fi

VERSION="$1"
INFO="$2"
URL="${UPSTREAM_URL:-https://github.com/ARMSX2/ARMSX2.git}"
FORK="${GITHUB_REPOSITORY:-BetterCallShiv/ARMSX2}"
WORKFLOW=.github/workflows/libretro_android.yml
MASTER=refs/remotes/upstream/master
CODE=(pcsx2-libretro pcsx2 common 3rdparty cmake bin/resources bin/resources-overlay)

fail() {
	echo "::error title=$1::$2"
	exit 1
}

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
git tag --list 'android-*' | xargs -r git tag --delete > /dev/null
git fetch --quiet "$URL" "+refs/heads/master:$MASTER" "+refs/tags/*:refs/tags/*"
OURS=$(git rev-parse HEAD)
BASE=$(git merge-base HEAD "$MASTER")

case "$VERSION" in
newest | "")
	WANTED=$MASTER
	;;
same)
	WANTED=$(commit_in "${RELEASE_NOTES:-/dev/null}" ARMSX2/ARMSX2)
	if ! known "$WANTED" || git merge-base --is-ancestor "$WANTED" "$BASE"; then
		WANTED=$BASE
	fi
	;;
*)
	WANTED=$VERSION
	;;
esac
COMMIT=$(git rev-parse --verify --quiet "$WANTED^{commit}") || fail "Unknown version" "ARMSX2 has no version '$VERSION'."
git merge-base --is-ancestor "$COMMIT" "$MASTER" || fail "Unknown version" "'$VERSION' is not on the main branch of ARMSX2."
SHORT=$(git rev-parse --short=10 "$COMMIT")
DATE=$(git show -s --format=%cI "$COMMIT")

if [ "$COMMIT" = "$BASE" ]; then
	echo "::notice title=ARMSX2::$SHORT is already in our branch."
elif git merge-base --is-ancestor "$COMMIT" HEAD; then
	fail "Version too old" "Our branch is already newer than ARMSX2 $SHORT."
else
	export GIT_AUTHOR_NAME="github-actions[bot]" GIT_AUTHOR_EMAIL="41898282+github-actions[bot]@users.noreply.github.com" GIT_AUTHOR_DATE="$DATE"
	export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL" GIT_COMMITTER_DATE="$DATE"
	git merge --no-ff --no-commit "$COMMIT" || true
	git rev-parse --verify --quiet MERGE_HEAD > /dev/null || fail "Update stopped" "ARMSX2 $SHORT could not be merged."
	git ls-files -- '.github/workflows/*.yml' '.github/workflows/*.yaml' | sort -u | { grep -vxF "$WORKFLOW" || true; } | xargs -r -d '\n' git rm -q -f --
	FILES=$(git diff --name-only --diff-filter=U | paste -sd ' ' -)
	[ -z "$FILES" ] || fail "Update stopped" "ARMSX2 $SHORT and our changes do not fit together in: $FILES. Nothing was published."
	git commit -q -m "Merge ARMSX2 $SHORT"
fi

MAIN=pcsx2-libretro/Main.cpp
for LINE in \
	"NotifyFrontend(FRAME_EVENT_VSYNC);" \
	"NotifyFrontend(FRAME_EVENT_RESET);" \
	"	AnnounceMemoryMap();" \
	"s_unload_requested.load(std::memory_order_acquire)" \
	"VKLibretro::SetFrontendGetInstanceProcAddr(get_instance_proc_addr);"; do
	[ "$(grep -cF "$LINE" "$MAIN")" -eq 1 ] || fail "Our changes are incomplete" "'${LINE#	}' is not there exactly once in $MAIN."
done
[ "$(grep -cF "void SetFrontendGetInstanceProcAddr(" pcsx2/GS/Renderers/Vulkan/VKLibretro.cpp)" -eq 1 ] ||
	fail "Our changes are incomplete" "SetFrontendGetInstanceProcAddr is missing in VKLibretro.cpp."
[ "$(grep -cF "VKLibretro::InstallWraps();" pcsx2/GS/Renderers/Vulkan/GSDeviceVK.cpp)" -eq 1 ] ||
	fail "Our changes are incomplete" "VKLibretro::InstallWraps() guard is missing in GSDeviceVK.cpp."
awk '/^void VMManager::Internal::PollInputOnCPUThread\(/{inside=1} inside && /Host::PumpMessagesOnCPUThread\(\);/{found=1} inside && /^}/{exit} END{exit !found}' pcsx2/VMManager.cpp &&
	grep -qF "VMManager::Internal::PollInputOnCPUThread();" pcsx2/Counters.cpp ||
	fail "ARMSX2 has changed" "The console no longer calls PumpMessagesOnCPUThread at every vsync, achievements would not work."

git diff --binary "$COMMIT" HEAD > "$INFO/changes.patch"

OLD_COMMIT=$(commit_in "${SHIPPED:-/dev/null}" ARMSX2/ARMSX2)
OLD_OURS=$(commit_in "${SHIPPED:-/dev/null}" "$FORK")
known "$OLD_OURS" && NEW_OURS=(HEAD --not "$COMMIT" "$OLD_OURS") || NEW_OURS=(HEAD --not "$COMMIT")
known "$OLD_COMMIT" && NEW_THEIRS=("$COMMIT" --not "$OLD_COMMIT") || NEW_THEIRS=(--max-count=60 "$COMMIT")
{
	changes "${NEW_OURS[@]}" -- "${CODE[@]}"
	changes "${NEW_THEIRS[@]}" -- pcsx2-libretro
	changes "${NEW_THEIRS[@]}" -- "${CODE[@]}"
} | awk '!seen[$0]++' > "$INFO/changes.txt"

{
	echo "PS2 core for AlphaLemuroid (Android, arm64-v8a)"
	echo
	echo "- ARMSX2: https://github.com/ARMSX2/ARMSX2/commit/$COMMIT (${DATE%%T*})"
	echo "- Our changes: https://github.com/$FORK/commit/$OURS (also in the zip as changes.patch)"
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
