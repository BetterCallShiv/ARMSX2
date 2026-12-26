#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 3 ]; then
	echo "Syntax: $0 <build-directory> <dependency-prefix> <output-directory>"
	exit 1
fi

SOURCE=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)
SOURCE="${ARMSX2_SOURCE:-$SOURCE}"
BUILD="$1"
DEPS=$(realpath "$2")
OUTPUT="$3"
TOOLS="$ANDROID_NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"

cmake -S "$SOURCE" -B "$BUILD" \
	-DCMAKE_BUILD_TYPE=Release \
	-DCMAKE_PREFIX_PATH="$DEPS" \
	-DCMAKE_FIND_ROOT_PATH="$DEPS" \
	-DENABLE_LIBRETRO=ON \
	-DENABLE_QT_UI=OFF \
	-DENABLE_SDL_FRONTEND=OFF \
	-DENABLE_GSRUNNER=OFF \
	-DENABLE_TESTS=OFF \
	-DENABLE_RECOMPILER_TEST_HOOKS=OFF \
	-DENABLE_SETCAP=OFF \
	-DUSE_BACKTRACE=OFF \
	-DX11_API=OFF \
	-DWAYLAND_API=OFF \
	-DDISABLE_ADVANCE_SIMD=TRUE \
	-DCMAKE_DISABLE_PRECOMPILE_HEADERS=ON \
	-DANDROID_PLATFORM="android-$ANDROID_API" \
	-DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK/build/cmake/android.toolchain.cmake" \
	-DANDROID_STL=c++_static \
	-DANDROID_ABI="$ANDROID_ABI"
if ! cmake --build "$BUILD" --target armsx2_libretro --config Release -- -j "$(nproc)" 2>&1 | tee "$BUILD.log"; then
	grep -m 5 -E "error:|Error [0-9]" "$BUILD.log" | sed "s/^/::error title=Build failed::/"
	exit 1
fi

CORE=$(find "$BUILD" -name armsx2_libretro.so -type f | head -1)
test -n "$CORE"
mkdir -p "$OUTPUT/symbols"
cp "$CORE" "$OUTPUT/symbols/armsx2_libretro_android.so"
cp "$CORE" "$OUTPUT/armsx2_libretro_android.so"
"$TOOLS/llvm-strip" "$OUTPUT/armsx2_libretro_android.so"

EXPORTS=$("$TOOLS/llvm-nm" -D --defined-only "$OUTPUT/armsx2_libretro_android.so" | awk '{print $3}' | grep -c '^retro_' || true)
if [ "$EXPORTS" -lt 25 ]; then
	echo "::error title=Exports missing::only $EXPORTS retro functions found"
	exit 1
fi
if ! "$TOOLS/llvm-nm" -D --defined-only "$OUTPUT/armsx2_libretro_android.so" | awk '{print $3}' | grep -x retro_armsx2_set_frame_callback > /dev/null; then
	echo "::error title=Exports missing::no frame callback"
	exit 1
fi

LOAD_OUTPUT=$("$TOOLS/llvm-readelf" -lW "$OUTPUT/armsx2_libretro_android.so")
echo "$LOAD_OUTPUT" | grep '^  LOAD '
LOAD_COUNT=0
while read -r align; do
	[ -n "$align" ] || continue
	LOAD_COUNT=$((LOAD_COUNT + 1))
	if (( align < 0x4000 )); then
		echo "::error title=Page alignment::LOAD segment alignment below 16 KB ($align)"
		exit 1
	fi
done < <(echo "$LOAD_OUTPUT" | awk '$1 == "LOAD" { print $NF }')
if [ "$LOAD_COUNT" -eq 0 ]; then
	echo "::error title=Page alignment::No LOAD segments found in core binary"
	exit 1
fi

"$TOOLS/llvm-readelf" -d "$OUTPUT/armsx2_libretro_android.so" | grep NEEDED
git -C "$SOURCE" rev-parse HEAD > "$OUTPUT/commit.txt"
(cd "$OUTPUT" && sha256sum armsx2_libretro_android.so > sha256.txt)
SIZE=$(stat -c %s "$OUTPUT/armsx2_libretro_android.so")
echo "::notice title=$(basename "$OUTPUT")::commit $(cat "$OUTPUT/commit.txt"), $SIZE bytes, sha256 $(cut -d' ' -f1 "$OUTPUT/sha256.txt")"
