#!/usr/bin/env bash
# Set up Nothing Phone (4a) "frogger" trees, patches, product makefile, and signing keys for ANY ROM.
#
# Usage:
#   ./setup_other_rom.sh <ROM_TOP> [options]
#
# Options:
#   --branch <a16|evox-a16|a17>  Branch on Starlight142 forks (default: a16; auto-uses evox-a16 on Evolution X)
#   --prefix <name>              Override product prefix (e.g. lineage, aosp, crdroid, derp, rising, axion, infinity)
#   --vendor <dir>               Override ROM vendor dir under vendor/ (e.g. lineage, aosp, derp, rising, pixelos)
#   --sync                       Run `repo sync` for the 6 frogger projects after writing frogger.xml
#   --no-keys                    Skip copying private signing keys from ~/.android-certs/frogger-evolution
#   --no-patches                 Skip applying frogger-lineage/patches/*.patch
#
# Example (e.g., crDroid / LineageOS / PixelOS / DerpFest / RisingOS):
#   ./setup_other_rom.sh /run/media/zhuu/SSD500Gb/crdroid --branch a16 --sync
#   LINEAGE_TOP=/run/media/zhuu/SSD500Gb/crdroid ./build_frogger.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
KEY_BACKUP="${KEY_BACKUP:-$HOME/.android-certs/frogger-evolution}"

if [ $# -lt 1 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
  sed -n '2,18p' "$0"
  exit 0
fi

ROM_TOP="$(cd "$1" && pwd)"
shift

BRANCH=""
PREFIX=""
VENDOR_DIR=""
DO_SYNC=0
DO_KEYS=1
DO_PATCHES=1

while [ $# -gt 0 ]; do
  case "$1" in
    --branch)     BRANCH="$2"; shift 2 ;;
    --prefix)     PREFIX="$2"; shift 2 ;;
    --vendor)     VENDOR_DIR="$2"; shift 2 ;;
    --sync)       DO_SYNC=1; shift ;;
    --no-keys)    DO_KEYS=0; shift ;;
    --no-patches) DO_PATCHES=0; shift ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

IS_EVOX=0
if [ -f "$ROM_TOP/vendor/lineage/config/evolution.mk" ]; then
  IS_EVOX=1
fi

if [ -z "$BRANCH" ]; then
  if [ "$IS_EVOX" -eq 1 ]; then
    BRANCH="evox-a16"
  else
    BRANCH="a16"
  fi
fi

echo "=== 1. Generating $ROM_TOP/.repo/local_manifests/frogger.xml (branch: $BRANCH) ==="
mkdir -p "$ROM_TOP/.repo/local_manifests"
MANIFEST_OUT="$ROM_TOP/.repo/local_manifests/frogger.xml"

# Detect overlapping upstream projects in .repo/manifests so repo sync never fails on duplicate paths.
REMOVE_LINES=""
if [ -d "$ROM_TOP/.repo/manifests" ]; then
  for check_path in "hardware/nothing" "kernel/nothing/sm7635-devicetrees" "device/nothing/frogger" "vendor/nothing/frogger" "kernel/nothing/sm7635" "kernel/nothing/sm7635-modules"; do
    proj_names="$(grep -rn "path=\"${check_path}\"" "$ROM_TOP/.repo/manifests" 2>/dev/null | sed -n 's/.*name="\([^"]*\)".*/\1/p' | sort -u || true)"
    for pname in $proj_names; do
      REMOVE_LINES="${REMOVE_LINES}    <remove-project name=\"${pname}\" />\n"
    done
  done
fi

{
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  echo '<manifest>'
  echo '    <remote name="starlight" fetch="https://github.com/Starlight142/" />'
  if [ -n "$REMOVE_LINES" ]; then
    echo ''
    echo '    <!-- Remove overlapping upstream projects -->'
    printf "%b" "$REMOVE_LINES"
  fi
  echo ''
  echo "    <!-- Nothing Phone (4a) \"frogger\" trees (Starlight142 / $BRANCH) -->"
  echo "    <project path=\"device/nothing/frogger\"            name=\"android_device_nothing_frogger\"            remote=\"starlight\" revision=\"${BRANCH}\" />"
  echo "    <project path=\"kernel/nothing/sm7635\"             name=\"android_kernel_nothing_sm7635\"             remote=\"starlight\" revision=\"${BRANCH}\" />"
  echo "    <project path=\"kernel/nothing/sm7635-modules\"     name=\"android_kernel_nothing_sm7635-modules\"     remote=\"starlight\" revision=\"${BRANCH}\" />"
  echo "    <project path=\"vendor/nothing/frogger\"            name=\"proprietary_vendor_nothing_frogger\"        remote=\"starlight\" revision=\"${BRANCH}\" />"
  echo "    <project path=\"hardware/nothing\"                  name=\"android_hardware_nothing\"                  remote=\"starlight\" revision=\"${BRANCH}\" />"
  echo "    <project path=\"kernel/nothing/sm7635-devicetrees\" name=\"android_kernel_nothing_sm7635-devicetrees\" remote=\"starlight\" revision=\"${BRANCH}\" />"
  echo '</manifest>'
} > "$MANIFEST_OUT"
echo "  Wrote $MANIFEST_OUT"

if [ "$DO_SYNC" -eq 1 ]; then
  echo ""
  echo "=== 2. Syncing frogger projects ==="
  (cd "$ROM_TOP" && repo sync -c -j8 --no-clone-bundle --no-tags \
    device/nothing/frogger kernel/nothing/sm7635 kernel/nothing/sm7635-modules \
    kernel/nothing/sm7635-devicetrees vendor/nothing/frogger hardware/nothing)
fi

# Auto-detect ROM vendor dir and common_full_phone.mk
echo ""
echo "=== 3. Detecting ROM vendor layout & product makefile ==="
if [ -z "$VENDOR_DIR" ]; then
  for cand in lineage crdroid rising derp infinity axion matrixx aosp pixelos yaap superior voltage bliss arrow; do
    if [ -f "$ROM_TOP/vendor/$cand/config/common_full_phone.mk" ] || [ -f "$ROM_TOP/vendor/$cand/config/common.mk" ]; then
      VENDOR_DIR="$cand"
      break
    fi
  done
fi
VENDOR_DIR="${VENDOR_DIR:-lineage}"

COMMON_MK="vendor/$VENDOR_DIR/config/common_full_phone.mk"
if [ ! -f "$ROM_TOP/$COMMON_MK" ] && [ -f "$ROM_TOP/vendor/$VENDOR_DIR/config/common.mk" ]; then
  COMMON_MK="vendor/$VENDOR_DIR/config/common.mk"
fi

if [ -z "$PREFIX" ]; then
  # Check envsetup.sh for lunch/breakfast prefix (e.g. lineage_, derp_, aosp_, axion_, rising_, infinity_)
  if [ -f "$ROM_TOP/vendor/$VENDOR_DIR/build/envsetup.sh" ]; then
    detected="$(grep -Eo 'lunch [a-z0-9]+_\$target' "$ROM_TOP/vendor/$VENDOR_DIR/build/envsetup.sh" 2>/dev/null | head -n 1 | awk '{print $2}' | cut -d_ -f1 || true)"
    PREFIX="${detected:-$VENDOR_DIR}"
  else
    PREFIX="$VENDOR_DIR"
  fi
fi

echo "  Detected vendor dir: vendor/$VENDOR_DIR"
echo "  Common makefile:     $COMMON_MK"
echo "  Product prefix:      ${PREFIX}_frogger"

DEV_DIR="$ROM_TOP/device/nothing/frogger"
if [ -d "$DEV_DIR" ]; then
  # Create <prefix>_frogger.mk if ROM doesn't use lineage_frogger.mk
  if [ "$PREFIX" != "lineage" ] || [ "$COMMON_MK" != "vendor/lineage/config/common_full_phone.mk" ]; then
    TARGET_MK="$DEV_DIR/${PREFIX}_frogger.mk"
    sed \
      -e "s|vendor/lineage/config/common_full_phone.mk|$COMMON_MK|g" \
      -e "s|PRODUCT_NAME := lineage_frogger|PRODUCT_NAME := ${PREFIX}_frogger|g" \
      "$DEV_DIR/lineage_frogger.mk" > "$TARGET_MK"
    if ! grep -q "${PREFIX}_frogger.mk" "$DEV_DIR/AndroidProducts.mk"; then
      sed -i "s|\$(LOCAL_DIR)/lineage_frogger.mk|\$(LOCAL_DIR)/lineage_frogger.mk \\\\\n    \$(LOCAL_DIR)/${PREFIX}_frogger.mk|" "$DEV_DIR/AndroidProducts.mk"
    fi
    echo "  Created $TARGET_MK and registered in AndroidProducts.mk"
  else
    echo "  Using existing $DEV_DIR/lineage_frogger.mk"
  fi

  # Remove EvoX-only maintainer overlay on non-EvoX ROMs to avoid AAPT2 unknown-resource warnings/errors.
  EVO_OVERLAY="$DEV_DIR/rro_overlays/FroggerSettingsOverlay/res/values/evolution_strings.xml"
  if [ "$IS_EVOX" -eq 0 ] && [ -f "$EVO_OVERLAY" ]; then
    if ! grep -rq "build_maintainer_summary" "$ROM_TOP/packages/apps/Settings/res/" 2>/dev/null; then
      rm -f "$EVO_OVERLAY"
      echo "  Removed EvoX-only evolution_strings.xml overlay (not defined in this ROM's Settings)"
    fi
  fi
else
  echo "  [!] $DEV_DIR not synced yet — re-run with --sync (or run repo sync first)"
fi

if [ "$DO_KEYS" -eq 1 ]; then
  echo ""
  echo "=== 4. Setting up private signing keys ==="
  if [ ! -d "$KEY_BACKUP" ] || [ ! -s "$KEY_BACKUP/releasekey.pk8" ]; then
    echo "  [!] Key backup not found at $KEY_BACKUP — skipping"
  else
    # Detect which vendor/*-priv/keys/keys.mk this ROM includes
    PRIV_REL="$(grep -rhEo 'vendor/[a-zA-Z0-9_-]+-priv/keys/keys\.mk' "$ROM_TOP/vendor/$VENDOR_DIR/" 2>/dev/null | head -n 1 || true)"
    if [ -n "$PRIV_REL" ]; then
      PRIV_DIR_REL="$(dirname "$PRIV_REL")"
    else
      PRIV_DIR_REL="vendor/${VENDOR_DIR}-priv/keys"
    fi
    KEY_DST="$ROM_TOP/$PRIV_DIR_REL"
    mkdir -p "$KEY_DST"
    chmod 700 "$KEY_DST"
    cp -a "$KEY_BACKUP"/*.pk8 "$KEY_BACKUP"/*.pem "$KEY_DST/"
    chmod 600 "$KEY_DST"/*.pk8
    cat > "$KEY_DST/keys.mk" <<EOF
PRODUCT_DEFAULT_DEV_CERTIFICATE := ${PRIV_DIR_REL}/releasekey
PRODUCT_MAINLINE_BLUETOOTH_SEPOLICY_DEV_CERTIFICATES := ${PRIV_DIR_REL}
EOF
    cat > "$KEY_DST/BUILD.bazel" <<'EOF'
filegroup(
    name = "android_certificate_directory",
    srcs = glob([
        "*.pk8",
        "*.pem",
    ]),
    visibility = ["//visibility:public"],
)
EOF
    echo "  Installed private signing keys into $KEY_DST"
  fi
fi

if [ "$DO_PATCHES" -eq 1 ] && [ -d "$HERE/patches" ]; then
  echo ""
  echo "=== 5. Applying frogger build patches (best-effort) ==="
  for patch in "$HERE"/patches/*.patch; do
    [ -f "$patch" ] || continue
    name="$(basename "$patch" .patch)"
    case "$name" in
      external_*) path="external/${name#external_}" ;;
      hardware_qcom-caf_*)
        rest="${name#hardware_qcom-caf_}"
        path="hardware/qcom-caf/${rest%%_*}/${rest#*_}"
        [ "$rest" = common ] && path="hardware/qcom-caf/common"
        ;;
      *) continue ;;
    esac
    if [ ! -d "$ROM_TOP/$path" ]; then
      echo "  [skip - missing repo] $path"
    elif git -C "$ROM_TOP/$path" apply --reverse --check "$patch" 2>/dev/null; then
      echo "  [already applied]     $path"
    elif git -C "$ROM_TOP/$path" apply --check "$patch" 2>/dev/null; then
      git -C "$ROM_TOP/$path" apply "$patch"
      echo "  [applied]             $path"
    else
      echo "  [skip - needs manual] $path (patch context differs on this ROM)"
    fi
  done
fi

echo ""
echo "=== Ready to build! ==="
echo "Run:"
echo "  LINEAGE_TOP=$ROM_TOP PRODUCT_PREFIX=$PREFIX $HERE/build_frogger.sh"
