#!/usr/bin/env bash
set -euo pipefail

ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)}"

fail() {
	echo "::error title=$1::$2"
	exit 1
}

MAIN="$ROOT/pcsx2-libretro/Main.cpp"
for LINE in \
	"NotifyFrontend(FRAME_EVENT_VSYNC);" \
	"NotifyFrontend(FRAME_EVENT_RESET);" \
	"	AnnounceMemoryMap();" \
	"s_unload_requested.load(std::memory_order_acquire)" \
	"VKLibretro::SetFrontendGetInstanceProcAddr(get_instance_proc_addr);"; do
	[ "$(grep -cF "$LINE" "$MAIN")" -eq 1 ] || fail "Our changes are incomplete" "'${LINE#	}' is not there exactly once in pcsx2-libretro/Main.cpp."
done

[ "$(grep -cF "void SetFrontendGetInstanceProcAddr(" "$ROOT/pcsx2/GS/Renderers/Vulkan/VKLibretro.cpp")" -eq 1 ] ||
	fail "Our changes are incomplete" "SetFrontendGetInstanceProcAddr is missing in VKLibretro.cpp."
[ "$(grep -cF "VKLibretro::InstallWraps();" "$ROOT/pcsx2/GS/Renderers/Vulkan/GSDeviceVK.cpp")" -eq 1 ] ||
	fail "Our changes are incomplete" "VKLibretro::InstallWraps() guard is missing in GSDeviceVK.cpp."

awk '/^void VMManager::Internal::PollInputOnCPUThread\(/{inside=1} inside && /Host::PumpMessagesOnCPUThread\(\);/{found=1} inside && /^}/{exit} END{exit !found}' "$ROOT/pcsx2/VMManager.cpp" &&
	grep -qF "VMManager::Internal::PollInputOnCPUThread();" "$ROOT/pcsx2/Counters.cpp" ||
	fail "ARMSX2 has changed" "The console no longer calls PumpMessagesOnCPUThread at every vsync, achievements would not work."

echo "::notice title=Fork guards::All fork guards passed."
