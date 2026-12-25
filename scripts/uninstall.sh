#!/bin/bash -p
# System-wide uninstaller for /etc/wireplumber/wireplumber.conf.d/51-pebble-v3-soft-mixer.conf.
set -euo pipefail

PATH="/usr/sbin:/usr/bin:/sbin:/bin"
export PATH
IFS=$' \t\n'
LC_ALL=C
export LC_ALL
umask 022

if [ "$(id -u)" -ne 0 ]; then
  echo "Error: this script must be run as root (e.g., sudo ./scripts/uninstall.sh)." >&2
  exit 1
fi

VENDOR_CONF="/usr/share/wireplumber/wireplumber.conf.d/51-pebble-v3-soft-mixer.conf"
ETC_WP_DIR="/etc/wireplumber"
TARGET_DIR="${ETC_WP_DIR}/wireplumber.conf.d"
TARGET_FILE="${TARGET_DIR}/51-pebble-v3-soft-mixer.conf"

if [ -e "$VENDOR_CONF" ] || [ -L "$VENDOR_CONF" ]; then
  echo "Notice: ${VENDOR_CONF} is present (managed by the .deb package)." >&2
  echo "To remove the Debian package, run: sudo apt remove pebble-v3-pipewire-fix" >&2
fi

verify_root_dir() {
  local dir="$1"
  if [ -L "$dir" ]; then
    echo "Error: refusing to traverse symlink directory: $dir" >&2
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

verify_root_dir /etc

if [ ! -e "$ETC_WP_DIR" ] && [ ! -L "$ETC_WP_DIR" ]; then
  echo "Nothing to remove: ${TARGET_FILE} does not exist."
  exit 0
fi
verify_root_dir "$ETC_WP_DIR"

if [ ! -e "$TARGET_DIR" ] && [ ! -L "$TARGET_DIR" ]; then
  echo "Nothing to remove: ${TARGET_FILE} does not exist."
  exit 0
fi
verify_root_dir "$TARGET_DIR"

if [ -L "$TARGET_FILE" ]; then
  echo "Error: refusing to remove symlink: $TARGET_FILE" >&2
  exit 1
fi

if [ -f "$TARGET_FILE" ]; then
  unlink -- "$TARGET_FILE"
  echo "Removed: ${TARGET_FILE}"
  echo ""
  echo "Restart WirePlumber as your normal desktop user to apply:"
  echo "  systemctl --user restart wireplumber"
elif [ -e "$TARGET_FILE" ]; then
  echo "Error: ${TARGET_FILE} exists but is not a regular file." >&2
  exit 1
else
  echo "Nothing to remove: ${TARGET_FILE} does not exist."
fi
