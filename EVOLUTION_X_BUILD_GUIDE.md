# Evolution X 11.13 (`frogger`) Build Setup, Optimizations & Signing Summary

This document records everything inspected, fixed, and configured to build **Evolution X 11.13 (Android 16 / `BP4A`, `WITH_GMS=true`)** for the **Nothing Phone (4a) (`frogger`)** in `/run/media/zhuu/SSD500Gb/lineage-23.2`.

---

## 1. Host & Source Tree Audit

| Component | Detected State | Notes |
|---|---|---|
| **CPU** | AMD Ryzen 5 3600 (6 cores / 12 threads) | Fast parallel compile; `-j10` leaves 2 threads for desktop + zram compression |
| **Memory** | 31 GiB RAM + 8 GiB `/dev/zram0` swap | ~39 GiB total virtual memory; Soong auto-caps `highmem` jobs to 2 |
| **NVMe (`/home`)** | `/dev/nvme0n1p3` (btrfs, 187 GiB free) | Best location for `ccache` (splits I/O away from `out/`) |
| **SATA SSD (`/run/media/zhuu/SSD500Gb`)** | `/dev/sda1` (ext4, 242 GiB free) | Holds ROM source (`lineage-23.2`) and `out/` |
| **OS & Host Libs** | Fedora Linux 45 (KDE Plasma) | `libcrypt.so.1`, `ccache 4.13.6`, `openssl`, `python3`, `java` all present |
| **ROM Source** | Evolution X 11.13 (`vendor/lineage/README.mkdn`) | Build target is **`evolution`**, not `bacon`; includes GMS (`WITH_GMS=true`) |
| **Frogger Patches** | Already applied | `external/skia`, `external/google-highway`, `hardware/qcom-caf/...` patched |

### Key Bugs Found Before Building
1. **Wrong Make Target (`bacon` vs `evolution`)**: `build_frogger.sh` defaulted to `m bacon`, which does not exist in Evolution X (`vendor/lineage/build/tasks/bacon.mk` is absent; the real target is `evolution` in `vendor/lineage/build/tasks/evolution.mk`).
2. **Wrong Signing Key Path (`lineage-priv` vs `evolution-priv`)**: `vendor/lineage/config/evolution.mk` includes `vendor/evolution-priv/keys/keys.mk` (not `vendor/lineage-priv/keys/keys.mk`).
3. **Slow ccache Config (`direct_mode = false`)**: `/home/zhuu/.ccache/ccache.conf` had `direct_mode = false`, forcing the preprocessor to run on every file instead of hashing source/headers directly. In addition, `build_frogger.sh` only forwarded `CCACHE_DIR` if already exported in the caller's shell, otherwise falling back to `~/.cache/ccache` (5 GiB default).

---

## 2. Changes Made

### A. Optimized ccache (`/home/zhuu/.ccache/ccache.conf`)
Configured NVMe-backed ccache to split I/O away from the SATA SSD build tree:

```ini
compression = true
compression_level = 1
direct_mode = true
inode_cache = true
max_size = 50G
sloppiness = time_macros,include_file_mtime,file_macro
```

- **`direct_mode = true`**: Skips running the C/C++ preprocessor on cache hits (major rebuild speedup).
- **`compression_level = 1`**: Fast zstd compression with minimal CPU overhead.
- **`inode_cache = true`**: Speeds up header hash lookups on Linux.
- **`max_size = 50G`**: Fits full Android 16 C/C++ + kernel rebuild artifacts on the 187 GiB free NVMe.
- **`sloppiness`**: Matches Soong's ccache sloppiness settings to maximize cache hits.

### B. Generated Evolution X Private Signing Keys
Created private 2048-bit RSA keys (unencrypted for unattended builds) using `development/tools/make_key` in:
- **Active key directory**: `/run/media/zhuu/SSD500Gb/lineage-23.2/vendor/evolution-priv/keys/` (`chmod 700`, `*.pk8` set to `chmod 600`)
- **Safe backup directory**: `/home/zhuu/.android-certs/frogger-evolution/` (`chmod 700`)

**Generated keypairs (10):**
`releasekey`, `platform`, `shared`, `media`, `networkstack`, `sdk_sandbox`, `bluetooth`, `nfc`, `testkey`, `cts_uicc_2021`

**`vendor/evolution-priv/keys/keys.mk`:**
```make
PRODUCT_DEFAULT_DEV_CERTIFICATE := vendor/evolution-priv/keys/releasekey
PRODUCT_MAINLINE_BLUETOOTH_SEPOLICY_DEV_CERTIFICATES := vendor/evolution-priv/keys
```
*(Setting `PRODUCT_MAINLINE_BLUETOOTH_SEPOLICY_DEV_CERTIFICATES` ensures Bluetooth SELinux policy matches your private `bluetooth` key instead of AOSP's test key, preventing Bluetooth crashes on boot.)*

**`vendor/evolution-priv/keys/BUILD.bazel`:**
```starlark
filegroup(
    name = "android_certificate_directory",
    srcs = glob([
        "*.pk8",
        "*.pem",
    ]),
    visibility = ["//visibility:public"],
)
```

> **Important:** Keep `/home/zhuu/.android-certs/frogger-evolution/` backed up externally and **never commit** `vendor/evolution-priv/keys/` to Git. You need the same keys to flash future OTA updates without wiping data.

### C. Updated `/run/media/zhuu/SSD500Gb/frogger-lineage/build_frogger.sh`
- Defaults `LINEAGE_TOP` to `/run/media/zhuu/SSD500Gb/lineage-23.2` (still overridable).
- Auto-detects `evolution` target when `vendor/lineage/build/tasks/evolution.mk` is present (falls back to `bacon` on LineageOS).
- Automatically chooses memory-safe parallelism (`-j10` on 12-thread / <=32 GiB RAM hosts) while still allowing manual override (`./build_frogger.sh evolution 12`).
- Automatically switches CPU governor to `performance` and tunes VM caching (`vm.swappiness=100`, `vm.vfs_cache_pressure=50`, `vm.dirty_background_ratio=10`, `vm.dirty_ratio=30`) during interactive builds, and restores previous values on exit (set `SKIP_SYSTEM_TUNE=1` to skip).
- Warns early if total RAM + swap is below 45 GiB (since Android 16 Soong bootstrap peaks around ~27 GiB RSS and OOMs without disk swap on 31 GiB RAM hosts).
- Always exports `USE_CCACHE=1`, `CCACHE_EXEC=/usr/bin/ccache`, `CCACHE_DIR=$HOME/.ccache`, `CCACHE_COMPRESS=1`, `USE_THINLTO_CACHE=true`, and `SKIP_ABI_CHECKS=true` inside the clean `env -i` environment.
- Prints a build configuration summary (tree, target, variant, jobs, ccache dir, signing key status, and log path) before invoking `m`.
- Avoids overriding global `_JAVA_OPTIONS` so Soong can manage per-tool `-JXmx` limits safely.

### D. Added Optimization Helper Script (`optimize_build_env.sh`)
Created `/run/media/zhuu/SSD500Gb/frogger-lineage/optimize_build_env.sh` to re-apply and verify optimizations anytime.

---

## 3. How to Use the Scripts

### Run user-space optimization & health check (no `sudo`)
```bash
/run/media/zhuu/SSD500Gb/frogger-lineage/optimize_build_env.sh
```

### Apply optional kernel VM + CPU `performance` governor tuning (`sudo`)
Sets `vm.swappiness=100` (uses fast zram earlier so hot source/object page cache stays in RAM), `vm.vfs_cache_pressure=50` (keeps filesystem metadata cached for Soong/Kati/ninja), and switches CPU scaling governor to `performance`:
```bash
/run/media/zhuu/SSD500Gb/frogger-lineage/optimize_build_env.sh --tune-system
```

### Add an optional 16 GiB ext4 swapfile OOM safety net (`sudo`)
Only needed if a build ever gets OOM-killed during R8/ThinLTO linking. Enabled at priority `10` (behind `zram0`'s priority `100`):
```bash
/run/media/zhuu/SSD500Gb/frogger-lineage/optimize_build_env.sh --create-swapfile 16
```

### Run the Evolution X build
```bash
# Default: evolution target, userdebug, -j10, NVMe ccache, private release keys
/run/media/zhuu/SSD500Gb/frogger-lineage/build_frogger.sh

# Custom jobs or target:
/run/media/zhuu/SSD500Gb/frogger-lineage/build_frogger.sh evolution 8

# User build instead of userdebug:
BUILD_VARIANT=user /run/media/zhuu/SSD500Gb/frogger-lineage/build_frogger.sh
```

### Check build output & ccache stats
- **Flashable zip**: `/run/media/zhuu/SSD500Gb/lineage-23.2/out/target/product/frogger/EvolutionX-*.zip`
- **Build logs**: `/run/media/zhuu/SSD500Gb/frogger-build-*.log`
- **ccache stats**: `CCACHE_DIR=/home/zhuu/.ccache ccache -s`
