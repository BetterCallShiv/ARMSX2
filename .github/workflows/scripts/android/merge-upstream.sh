#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 2 ]; then
	echo "Syntax: $0 <upstream-version-or-empty> <info-directory>"
	exit 1
fi

VERSION="$1"
INFO="$2"
URL="${UPSTREAM_URL:-https://github.com/ARMSX2/ARMSX2.git}"
MASTER=refs/remotes/upstream/master

fail() {
	echo "::error title=$1::$2"
	exit 1
}

mkdir -p "$INFO"
git tag --list 'android-*' | xargs -r git tag --delete > /dev/null
git fetch --quiet "$URL" "+refs/heads/master:$MASTER" "+refs/tags/*:refs/tags/*"
COMMIT=$(git rev-parse --verify --quiet "${VERSION:-$MASTER}^{commit}") || fail "Unknown version" "ARMSX2 has no version '$VERSION'."
git merge-base --is-ancestor "$COMMIT" "$MASTER" || fail "Unknown version" "'$VERSION' is not on the main branch of ARMSX2."

OURS=$(git rev-parse HEAD)
BASE=$(git merge-base HEAD "$MASTER")
SHORT=$(git rev-parse --short=10 "$COMMIT")
DATE=$(git show -s --format=%cI "$COMMIT")

if [ "$COMMIT" = "$BASE" ]; then
	echo "::notice title=No update::ARMSX2 $SHORT is already in our branch."
elif git merge-base --is-ancestor "$COMMIT" HEAD; then
	fail "Version too old" "Our branch is already newer than ARMSX2 $SHORT."
else
	export GIT_AUTHOR_NAME="github-actions[bot]" GIT_AUTHOR_EMAIL="41898282+github-actions[bot]@users.noreply.github.com" GIT_AUTHOR_DATE="$DATE"
	export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL" GIT_COMMITTER_DATE="$DATE"
	if ! git merge --no-ff -m "Merge ARMSX2 $SHORT" "$COMMIT"; then
		FILES=$(git diff --name-only --diff-filter=U | paste -sd ' ' -)
		fail "Update stopped" "ARMSX2 $SHORT and our changes do not fit together in: ${FILES:-unknown}. Nothing was published."
	fi
fi

MAIN=pcsx2-libretro/Main.cpp
for LINE in "NotifyFrontend(FRAME_EVENT_VSYNC);" "NotifyFrontend(FRAME_EVENT_RESET);" "	AnnounceMemoryMap();"; do
	[ "$(grep -cF "$LINE" "$MAIN")" -eq 1 ] || fail "Our changes are incomplete" "'${LINE#	}' is not there exactly once in $MAIN."
done
awk '/^void VMManager::Internal::PollInputOnCPUThread\(/{inside=1} inside && /Host::PumpMessagesOnCPUThread\(\);/{found=1} inside && /^}/{exit} END{exit !found}' pcsx2/VMManager.cpp &&
	grep -qF "VMManager::Internal::PollInputOnCPUThread();" pcsx2/Counters.cpp ||
	fail "ARMSX2 has changed" "The console no longer calls PumpMessagesOnCPUThread at every vsync, achievements would not work."

git diff --binary "$COMMIT" HEAD > "$INFO/changes.patch"
{
	echo "ARMSX2 core for AlphaLemuroid (Android, arm64-v8a)"
	echo
	echo "- ARMSX2: https://github.com/ARMSX2/ARMSX2/commit/$COMMIT (${DATE%%T*})"
	echo "- Our changes: https://github.com/${GITHUB_REPOSITORY:-BetterCallShiv/ARMSX2}/commit/$OURS (also in the zip as changes.patch)"
	echo
	echo "New in the libretro part of ARMSX2 since our branch:"
	echo
	NEWS=$(git log --no-merges --format='- %h %s' "$BASE..$COMMIT" -- pcsx2-libretro)
	echo "${NEWS:-- nothing}"
} > "$INFO/notes.md"
cat "$INFO/notes.md"
