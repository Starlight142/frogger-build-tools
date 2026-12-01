#!/usr/bin/env bash
# Build Evolution X / LineageOS 23.2 for frogger in a clean environment.
# Usage: [LINEAGE_TOP=/path/to/lineage-23.2] [BUILD_VARIANT=userdebug] ./build_frogger.sh [make target] [jobs]
# A clean env avoids shell profile wrappers (for example a grep alias) that break envsetup.sh/lunch.
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
  echo "Error: do not run build_frogger.sh as root / with sudo." >&2
  echo "       Run as your normal user; the script calls sudo internally only for CPU/VM tuning." >&2
  exit 1
fi

TOP="${LINEAGE_TOP:-/run/media/zhuu/SSD500Gb/lineage-23.2}"
if [ ! -d "$TOP/build" ]; then
  echo "Error: build tree not found at $TOP (set LINEAGE_TOP)" >&2
  exit 1
fi

if [ -n "${1:-}" ]; then
  TARGET="$1"
else
  TARGET="bacon"
  for candidate in evolution derp rising infinity axion matrixx yaap bacon; do
    if ls "$TOP"/vendor/*/build/tasks/"${candidate}.mk" >/dev/null 2>&1; then
      TARGET="$candidate"
      break
    fi
  done
fi

NPROC="$(nproc)"
MEM_GB="$(awk '/MemTotal:/ {printf "%d", $2/1024/1024}' /proc/meminfo)"
if [ -n "${2:-}" ]; then
  JOBS="$2"
elif [ "$MEM_GB" -le 32 ] && [ "$NPROC" -gt 10 ]; then
  # Leave 2 threads of headroom on <=32 GiB RAM hosts to reduce OOM/swap pressure.
  JOBS=$((NPROC - 2))
else
  JOBS="$NPROC"
fi

VARIANT="${BUILD_VARIANT:-userdebug}"
CCACHE_DIR="${CCACHE_DIR:-$HOME/.ccache}"
LOG="$TOP/../frogger-build-$(date +%Y%m%d-%H%M).log"

# Warn early if RAM + swap is tight for Android 16 Soong bootstrap (~27 GiB peak).
SWAP_GB="$(awk '/SwapTotal:/ {printf "%d", $2/1024/1024}' /proc/meminfo)"
if [ $((MEM_GB + SWAP_GB)) -lt 45 ]; then
  echo "WARNING: Total RAM+swap is ~$((MEM_GB + SWAP_GB)) GiB; Android 16 Soong can OOM without >=32 GiB swap." >&2
  echo "         Run: $(dirname "$0")/optimize_build_env.sh --create-swapfile 32" >&2
fi

TUNED_SYSTEM=0
ORIG_GOV=""
ORIG_SWAPPINESS=""
ORIG_VFS_PRESSURE=""
ORIG_DIRTY_BG=""
ORIG_DIRTY=""

apply_build_tuning() {
  [ "${SKIP_SYSTEM_TUNE:-0}" = "1" ] && return 0
  if [ ! -t 0 ] && ! sudo -n true 2>/dev/null; then
    echo "Note: non-interactive shell without passwordless sudo; skipping CPU/VM tuning."
    echo "      Run interactively or run optimize_build_env.sh --tune-system first."
    return 0
  fi

  ORIG_GOV="$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || true)"
  ORIG_SWAPPINESS="$(cat /proc/sys/vm/swappiness)"
  ORIG_VFS_PRESSURE="$(cat /proc/sys/vm/vfs_cache_pressure)"
  ORIG_DIRTY_BG="$(cat /proc/sys/vm/dirty_background_ratio)"
  ORIG_DIRTY="$(cat /proc/sys/vm/dirty_ratio)"

  echo "Applying build-time CPU (performance) & VM cache tuning (sudo)..."
  if sudo bash -c '
    sysctl -w vm.swappiness=100 vm.vfs_cache_pressure=50 vm.dirty_background_ratio=10 vm.dirty_ratio=30 >/dev/null
    for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
      [ -w "$g" ] && echo performance > "$g"
    done
  '; then
    TUNED_SYSTEM=1
    echo "System tuned: governor=performance, vm.swappiness=100, vm.vfs_cache_pressure=50, dirty=10/30"
  else
    echo "Warning: skipped CPU/VM tuning (sudo cancelled or failed)." >&2
  fi
}

restore_build_tuning() {
  [ "$TUNED_SYSTEM" -eq 1 ] || return 0
  echo ""
  echo "Restoring previous CPU governor (${ORIG_GOV:-powersave}) & VM settings..."
  if sudo -n bash -c "
    sysctl -w vm.swappiness=${ORIG_SWAPPINESS} vm.vfs_cache_pressure=${ORIG_VFS_PRESSURE} vm.dirty_background_ratio=${ORIG_DIRTY_BG} vm.dirty_ratio=${ORIG_DIRTY} >/dev/null
    for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
      [ -w \"\$g\" ] && echo '${ORIG_GOV:-powersave}' > \"\$g\"
    done
  " 2>/dev/null; then
    echo "Restored CPU governor and VM settings."
  else
    echo "Note: sudo session expired during build. Restore manually with:"
    echo "  $(dirname "$0")/optimize_build_env.sh --restore-system"
  fi
}

trap restore_build_tuning EXIT
apply_build_tuning

env -i HOME="$HOME" USER="$USER" TERM=dumb LANG=C.UTF-8 \
  PATH=/usr/local/bin:/usr/bin:/bin \
  USE_CCACHE="${USE_CCACHE:-1}" \
  CCACHE_EXEC="${CCACHE_EXEC:-/usr/bin/ccache}" \
  CCACHE_DIR="$CCACHE_DIR" \
  CCACHE_COMPRESS="${CCACHE_COMPRESS:-1}" \
  USE_THINLTO_CACHE="${USE_THINLTO_CACHE:-true}" \
  SKIP_ABI_CHECKS="${SKIP_ABI_CHECKS:-true}" \
  bash --noprofile --norc -c '
    set -o pipefail
    TOP="$1"; TARGET="$2"; JOBS="$3"; VARIANT="$4"; LOG="$5"; PREFIX="$6"
    cd "$TOP" || exit 1
    source build/envsetup.sh >/dev/null
    if [ -n "$PREFIX" ] && [ "$PREFIX" != "lineage" ]; then
      REL=""
      for rf in vendor/*/vars/aosp_target_release; do
        [ -f "$rf" ] && source "$rf" && REL="${aosp_target_release:-}" && break
      done
      if [ -n "$REL" ]; then
        lunch "${PREFIX}_frogger-${REL}-${VARIANT}" || exit 1
      else
        lunch "${PREFIX}_frogger-${VARIANT}" || exit 1
      fi
    elif declare -F breakfast >/dev/null 2>&1; then
      breakfast frogger "$VARIANT" || exit 1
    else
      lunch "lineage_frogger-${VARIANT}" || exit 1
    fi
    echo "=== Build Configuration ==="
    echo "Tree:       $TOP"
    echo "Product:    ${PREFIX:-lineage}_frogger"
    echo "Target:     $TARGET ($VARIANT)"
    echo "Jobs:       $JOBS"
    echo "CCACHE_DIR: $CCACHE_DIR"
    KEYS_MK="$(ls vendor/*-priv/keys/keys.mk 2>/dev/null | head -n 1 || true)"
    if [ -n "$KEYS_MK" ]; then
      echo "Signing:    $KEYS_MK (private release keys)"
    else
      echo "Signing:    WARNING - private keys not found, using test-keys"
    fi
    echo "Log:        $LOG"
    echo "==========================="
    m "$TARGET" -j"$JOBS" 2>&1 | tee "$LOG"
  ' -- "$TOP" "$TARGET" "$JOBS" "$VARIANT" "$LOG" "${PRODUCT_PREFIX:-}"
