#!/bin/bash -p
# System-wide installer for the Creative Pebble V3 WirePlumber 0.5 fix.
# Writes a static, self-contained SPA-JSON rule to /etc/wireplumber/wireplumber.conf.d/.
set -euo pipefail

PATH="/usr/sbin:/usr/bin:/sbin:/bin"
export PATH
IFS=$' \t\n'
LC_ALL=C
export LC_ALL
umask 022

if [ "$(id -u)" -ne 0 ]; then
  echo "Error: this script must be run as root (e.g., sudo ./scripts/install.sh)." >&2
  exit 1
fi

VENDOR_CONF="/usr/share/wireplumber/wireplumber.conf.d/51-pebble-v3-soft-mixer.conf"
ETC_WP_DIR="/etc/wireplumber"
TARGET_DIR="${ETC_WP_DIR}/wireplumber.conf.d"
TARGET_FILE="${TARGET_DIR}/51-pebble-v3-soft-mixer.conf"

if [ -e "$VENDOR_CONF" ] || [ -L "$VENDOR_CONF" ]; then
  echo "Notice: ${VENDOR_CONF} already exists (likely installed via the .deb package)." >&2
  echo "Remove the .deb package first if you want to manage this file under /etc instead." >&2
  exit 1
fi

if ! command -v wireplumber >/dev/null 2>&1; then
  echo "Error: wireplumber is not installed." >&2
  exit 1
fi

WP_OK=0
if command -v dpkg-query >/dev/null 2>&1 && command -v dpkg >/dev/null 2>&1; then
  # shellcheck disable=SC2016
  WP_LINE="$(dpkg-query -W -f='${Status}\t${Version}\n' wireplumber 2>/dev/null || true)"
  if [[ "$WP_LINE" == "install ok installed"$'\t'* ]]; then
    WP_VER="${WP_LINE#*$'\t'}"
    if dpkg --compare-versions "$WP_VER" ge "0.5.0"; then
      WP_OK=1
    else
      echo "Error: WirePlumber >= 0.5.0 is required (found: ${WP_VER})." >&2
      exit 1
    fi
  fi
fi

if [ "$WP_OK" -eq 0 ]; then
  WP_VER_STR="$(wireplumber --version 2>/dev/null | awk '/libwireplumber/ { print $NF; exit }' || true)"
  if [ -z "$WP_VER_STR" ]; then
    echo "Error: could not determine installed WirePlumber version." >&2
    exit 1
  fi
  if command -v dpkg >/dev/null 2>&1; then
    if ! dpkg --compare-versions "$WP_VER_STR" ge "0.5.0"; then
      echo "Error: WirePlumber >= 0.5.0 is required (found: ${WP_VER_STR})." >&2
      exit 1
    fi
  else
    WP_MAJOR="${WP_VER_STR%%.*}"
    WP_REST="${WP_VER_STR#*.}"
    WP_MINOR="${WP_REST%%.*}"
    if [[ ! "$WP_MAJOR" =~ ^[0-9]+$ ]] || [[ ! "$WP_MINOR" =~ ^[0-9]+$ ]] || \
       { [ "$WP_MAJOR" -eq 0 ] && [ "$WP_MINOR" -lt 5 ]; }; then
      echo "Error: WirePlumber >= 0.5.0 is required (found: ${WP_VER_STR})." >&2
      exit 1
    fi
  fi
fi

verify_root_dir() {
  local dir="$1"
  if [ -L "$dir" ]; then
    echo "Error: refusing to follow symlink directory: $dir" >&2
    exit 1
  fi
  if [ ! -d "$dir" ]; then
    echo "Error: path is not a directory: $dir" >&2
    exit 1
  fi
  local meta owner mode ftype
  meta="$(stat -c '%u:%g %a %F' -- "$dir")"
  owner="${meta%% *}"
  meta="${meta#* }"
  mode="${meta%% *}"
  ftype="${meta#* }"
  if [ "$ftype" != "directory" ]; then
    echo "Error: path is not a directory: $dir ($ftype)" >&2
    exit 1
  fi
  if [ "$owner" != "0:0" ]; then
    echo "Error: directory is not owned by root:root: $dir ($owner)" >&2
    exit 1
  fi
  if [ "$((8#${mode} & 8#0022))" -ne 0 ]; then
    echo "Error: directory is group/world-writable: $dir (mode $mode)" >&2
    exit 1
  fi
}

ensure_root_dir() {
  local dir="$1"
  if [ -L "$dir" ]; then
    echo "Error: refusing to follow symlink directory: $dir" >&2
    exit 1
  fi
  if [ ! -e "$dir" ]; then
    install -d -o root -g root -m 0755 -- "$dir"
  fi
  verify_root_dir "$dir"
}

# Validate and create directories strictly top-down to prevent symlink/TOCTOU races.
verify_root_dir /etc
ensure_root_dir "$ETC_WP_DIR"
ensure_root_dir "$TARGET_DIR"

if [ -L "$TARGET_FILE" ]; then
  echo "Error: refusing to overwrite symlink: $TARGET_FILE" >&2
  exit 1
fi
if [ -d "$TARGET_FILE" ]; then
  echo "Error: target path is a directory: $TARGET_FILE" >&2
  exit 1
fi

TMP_FILE=""
cleanup() {
  if [ -n "${TMP_FILE:-}" ]; then
    rm -f -- "$TMP_FILE"
  fi
}
trap cleanup EXIT

TMP_FILE="$(mktemp -- "${TARGET_DIR}/.51-pebble-v3-soft-mixer.conf.XXXXXX")"

# Embed the static configuration directly to eliminate untrusted source-file reads as root.
cat <<'EOF' > "$TMP_FILE"
# Creative Pebble V3 (USB 041e:3272) — Force software volume and mute
#
# The Pebble V3 (Actions Semiconductor UAC 1.0 controller) reports a malformed
# Feature Unit 9 volume range (-128.00 dB to -127.00 dB, starting at the UAC1
# 0x8000 silence sentinel). Hardware volume/mute USB SET_CUR writes to Unit 9
# silence or crash the speaker's USB controller until it is power-cycled.
#
# Enabling api.alsa.soft-mixer and api.alsa.disable-mixer-path on the ALSA card
# prevents PipeWire/ACP from issuing hardware mixer writes and moves volume and
# mute control cleanly into software.

monitor.alsa.rules = [
  {
    matches = [
      {
        device.name = "~^alsa_card\\..+"
        device.bus = "usb"
        device.vendor.id = "0x041e"
        device.product.id = "0x3272"
      }
    ]
    actions = {
      update-props = {
        api.alsa.soft-mixer = true
        api.alsa.disable-mixer-path = true
      }
    }
  }
]
EOF

chown root:root -- "$TMP_FILE"
chmod 0644 -- "$TMP_FILE"
mv -fT -- "$TMP_FILE" "$TARGET_FILE"
TMP_FILE=""

echo "Installed: ${TARGET_FILE} (root:root, 0644)"
echo ""
echo "Next steps (run as your normal desktop user, NOT root):"
echo "  1. systemctl --user restart wireplumber"
echo "  2. Power-cycle your Creative Pebble V3 once so its hardware mixer resets cleanly."
echo "  3. ./scripts/verify.sh"
