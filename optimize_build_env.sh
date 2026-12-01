#!/usr/bin/env bash
# Optimize build speed, ccache, and memory settings for Evolution X (Android 16) builds on frogger.
#
# Usage:
#   ./optimize_build_env.sh                      # Safe user-space optimization + diagnostics (no sudo)
#   ./optimize_build_env.sh --tune-system        # Also tune CPU governor & kernel VM sysctls (uses sudo)
#   ./optimize_build_env.sh --restore-system     # Restore default powersave governor & VM sysctls (uses sudo)
#   ./optimize_build_env.sh --create-swapfile 32 # Create & enable a 32G ext4 swapfile on SSD500Gb (uses sudo)
set -euo pipefail

TOP="${LINEAGE_TOP:-/run/media/zhuu/SSD500Gb/lineage-23.2}"
CCACHE_DIR="${CCACHE_DIR:-$HOME/.ccache}"
CCACHE_MAX_SIZE="${CCACHE_MAX_SIZE:-50G}"
SWAPFILE_PATH="${SWAPFILE_PATH:-/run/media/zhuu/SSD500Gb/build-swapfile}"

TUNE_SYSTEM=0
RESTORE_SYSTEM=0
CREATE_SWAP_GB=""

while [ $# -gt 0 ]; do
  case "$1" in
    --tune-system)
      TUNE_SYSTEM=1
      shift
      ;;
    --restore-system)
      RESTORE_SYSTEM=1
      shift
      ;;
    --create-swapfile)
      CREATE_SWAP_GB="${2:-32}"
      shift 2
      ;;
    -h|--help)
      sed -n '2,9p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

echo "=== 1. Optimizing ccache ($CCACHE_DIR) ==="
mkdir -p "$CCACHE_DIR"
cat > "$CCACHE_DIR/ccache.conf" <<EOF
compression = true
compression_level = 1
direct_mode = true
inode_cache = true
max_size = $CCACHE_MAX_SIZE
sloppiness = time_macros,include_file_mtime,file_macro
EOF
CCACHE_DIR="$CCACHE_DIR" ccache -s | sed 's/^/  /'

echo ""
echo "=== 2. Hardware, Memory & Parallelism Recommendation ==="
NPROC="$(nproc)"
MEM_GB="$(awk '/MemTotal:/ {printf "%d", $2/1024/1024}' /proc/meminfo)"
SWAP_GB="$(awk '/SwapTotal:/ {printf "%d", $2/1024/1024}' /proc/meminfo)"
TOTAL_VM_GB=$((MEM_GB + SWAP_GB))

if [ "$MEM_GB" -le 16 ]; then
  REC_JOBS=$(( NPROC > 6 ? 6 : NPROC ))
elif [ "$MEM_GB" -le 32 ] && [ "$NPROC" -gt 10 ]; then
  REC_JOBS=$((NPROC - 2))
else
  REC_JOBS="$NPROC"
fi

echo "  CPU threads:       $NPROC"
echo "  RAM:               ~${MEM_GB} GiB"
echo "  Swap (zram/disk):  ~${SWAP_GB} GiB (total VM: ~${TOTAL_VM_GB} GiB)"
echo "  Recommended -j:    -j${REC_JOBS}"
if [ "$TOTAL_VM_GB" -lt 40 ]; then
  echo "  [!] Tip: Android 16 R8/LTO can peak near 35-40 GiB. If you hit OOM, run:"
  echo "      $0 --create-swapfile 16"
fi

echo ""
echo "=== 3. Storage Space ==="
df -hT "$HOME" "$TOP" | sed 's/^/  /'

echo ""
echo "=== 4. Host Dependencies & Limits ==="
echo "  Open file limit:   $(ulimit -n)"
for bin in ccache openssl python3 java git; do
  if command -v "$bin" >/dev/null 2>&1; then
    echo "  [OK] $bin -> $(command -v "$bin")"
  else
    echo "  [MISSING] $bin"
  fi
done
if ldconfig -p 2>/dev/null | grep -q 'libcrypt\.so\.1'; then
  echo "  [OK] libcrypt.so.1 (libxcrypt-compat)"
else
  echo "  [MISSING] libcrypt.so.1 (install libxcrypt-compat)"
fi

echo ""
echo "=== 5. Evolution X Signing Keys ($TOP/vendor/evolution-priv/keys) ==="
KEYDIR="$TOP/vendor/evolution-priv/keys"
REQUIRED_KEYS=(releasekey platform shared media networkstack sdk_sandbox bluetooth nfc testkey cts_uicc_2021)
MISSING_KEYS=0
for k in "${REQUIRED_KEYS[@]}"; do
  if [ ! -s "$KEYDIR/$k.pk8" ] || [ ! -s "$KEYDIR/$k.x509.pem" ]; then
    echo "  [MISSING] $k (.pk8 / .x509.pem)"
    MISSING_KEYS=$((MISSING_KEYS + 1))
  fi
done
for f in keys.mk BUILD.bazel; do
  if [ ! -s "$KEYDIR/$f" ]; then
    echo "  [MISSING] $f"
    MISSING_KEYS=$((MISSING_KEYS + 1))
  fi
done
if [ "$MISSING_KEYS" -eq 0 ]; then
  chmod 700 "$KEYDIR"
  chmod 600 "$KEYDIR"/*.pk8
  echo "  [OK] All ${#REQUIRED_KEYS[@]} keypairs + keys.mk + BUILD.bazel present (permissions locked down)"
fi

echo ""
echo "=== 6. Kernel VM & CPU Governor Status ==="
GOV_FILE="/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor"
if [ -r "$GOV_FILE" ]; then
  echo "  CPU governor:      $(cat "$GOV_FILE")"
fi
echo "  vm.swappiness:     $(cat /proc/sys/vm/swappiness)"
echo "  vm.vfs_cache_pres: $(cat /proc/sys/vm/vfs_cache_pressure)"
echo "  vm.dirty_ratio:    $(cat /proc/sys/vm/dirty_ratio)"
echo "  vm.dirty_bg_ratio: $(cat /proc/sys/vm/dirty_background_ratio)"

if [ "$TUNE_SYSTEM" -eq 1 ]; then
  echo ""
  echo "=== Applying System Tuning (sudo) ==="
  # Higher swappiness pairs well with zram so cold anon pages compress and hot source/object page cache stays in RAM.
  # Lower vfs_cache_pressure keeps dentry/inode caches resident for faster Soong/Kati/ninja scans.
  sudo sysctl -w vm.swappiness=100 vm.vfs_cache_pressure=50 vm.dirty_background_ratio=10 vm.dirty_ratio=30
  if [ -d /sys/devices/system/cpu/cpu0/cpufreq ]; then
    for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
      echo performance | sudo tee "$g" >/dev/null
    done
    echo "  CPU governor set to: performance"
  fi
fi

if [ "$RESTORE_SYSTEM" -eq 1 ]; then
  echo ""
  echo "=== Restoring Default System Settings (sudo) ==="
  sudo sysctl -w vm.swappiness=60 vm.vfs_cache_pressure=100 vm.dirty_background_ratio=10 vm.dirty_ratio=20
  if [ -d /sys/devices/system/cpu/cpu0/cpufreq ]; then
    for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
      echo powersave | sudo tee "$g" >/dev/null
    done
    echo "  CPU governor restored to: powersave"
  fi
fi

if [ -n "$CREATE_SWAP_GB" ]; then
  echo ""
  echo "=== Creating ${CREATE_SWAP_GB}G Swapfile at $SWAPFILE_PATH (sudo) ==="
  if swapon --show | grep -q "$SWAPFILE_PATH"; then
    echo "  Swapfile already active: $SWAPFILE_PATH"
  else
    sudo fallocate -l "${CREATE_SWAP_GB}G" "$SWAPFILE_PATH"
    sudo chmod 600 "$SWAPFILE_PATH"
    sudo mkswap "$SWAPFILE_PATH"
    # Priority 10 (lower than zram0's 100) so zram is used first and disk swap acts as an OOM safety net.
    sudo swapon -p 10 "$SWAPFILE_PATH"
    echo "  Enabled $SWAPFILE_PATH (priority 10, behind zram0)"
  fi
fi

echo ""
echo "Done. Ready to build with:"
echo "  /run/media/zhuu/SSD500Gb/frogger-lineage/build_frogger.sh"
