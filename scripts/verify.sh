#!/bin/bash -p
# Read-only verification script for the Creative Pebble V3 PipeWire/WirePlumber fix.
# Never modifies system files or ALSA mixer controls.
set -euo pipefail

PATH="/usr/sbin:/usr/bin:/sbin:/bin"
export PATH
IFS=$' \t\n'
LC_ALL=C
export LC_ALL

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)"
REPO_ROOT="$(CDPATH='' cd -- "${SCRIPT_DIR}/.." && pwd -P)"
REPO_CONF="${REPO_ROOT}/config/51-pebble-v3-soft-mixer.conf"

VENDOR_CONF="/usr/share/wireplumber/wireplumber.conf.d/51-pebble-v3-soft-mixer.conf"
ETC_CONF="/etc/wireplumber/wireplumber.conf.d/51-pebble-v3-soft-mixer.conf"

PASS=0
WARN=0
FAIL=0

ok()   { printf '[PASS] %s\n' "$1"; PASS=$((PASS + 1)); }
warn() { printf '[WARN] %s\n' "$1"; WARN=$((WARN + 1)); }
fail() { printf '[FAIL] %s\n' "$1"; FAIL=$((FAIL + 1)); }

sanitize_print() {
  tr -cd '[:print:]' <<< "$1"
}

check_parent_dirs() {
  local path="$1"
  local dir
  dir="$(dirname -- "$path")"
  while [ "$dir" != "/" ] && [ "$dir" != "." ]; do
    if [ -L "$dir" ] || [ ! -d "$dir" ]; then
      fail "Parent directory is a symlink or not a directory: ${dir}"
      return 1
    fi
    local meta owner mode
    meta="$(stat -c '%u:%g %a' -- "$dir")"
    owner="${meta%% *}"
    mode="${meta##* }"
    if [ "$owner" != "0:0" ] || [ "$((8#${mode} & 8#0022))" -ne 0 ]; then
      fail "Unsafe parent directory permissions/ownership on ${dir}: ${owner} mode ${mode}"
      return 1
    fi
    dir="$(dirname -- "$dir")"
  done
  return 0
}

echo "=== 1. Installed Configuration & File Security ==="
ACTIVE_CONF=""
if [ -e "$ETC_CONF" ] || [ -L "$ETC_CONF" ]; then
  ACTIVE_CONF="$ETC_CONF"
fi
if [ -e "$VENDOR_CONF" ] || [ -L "$VENDOR_CONF" ]; then
  if [ -n "$ACTIVE_CONF" ]; then
    warn "Both ${VENDOR_CONF} and ${ETC_CONF} exist; /etc shadows /usr/share."
  else
    ACTIVE_CONF="$VENDOR_CONF"
  fi
fi

if [ -z "$ACTIVE_CONF" ]; then
  fail "Config not found in ${VENDOR_CONF} or ${ETC_CONF}."
else
  if [ -L "$ACTIVE_CONF" ] || [ ! -f "$ACTIVE_CONF" ]; then
    fail "Config path is a symlink or not a regular file: ${ACTIVE_CONF}"
  else
    if check_parent_dirs "$ACTIVE_CONF"; then
      META="$(stat -c '%u:%g %a' -- "$ACTIVE_CONF")"
      OWNER="${META%% *}"
      MODE="${META##* }"
      if [ "$OWNER" = "0:0" ] && [ "$MODE" = "644" ]; then
        ok "Config and parent directories secured at ${ACTIVE_CONF} (root:root, 0644)"
      else
        fail "Unexpected ownership/mode on ${ACTIVE_CONF}: ${OWNER} ${MODE} (expected 0:0 644)"
      fi
    fi

    if [ -f "$REPO_CONF" ] && [ ! -L "$REPO_CONF" ]; then
      if [ ! -r "$ACTIVE_CONF" ]; then
        fail "Installed config is not readable: ${ACTIVE_CONF}"
      elif cmp -s -- "$REPO_CONF" "$ACTIVE_CONF"; then
        ok "Installed config matches repository config byte-for-byte"
      else
        warn "Installed config differs from ${REPO_CONF}"
      fi
    fi
  fi
fi

if command -v dpkg-query >/dev/null 2>&1; then
  # shellcheck disable=SC2016
  PKG_STATUS="$(dpkg-query -W -f='${Status}\n' pebble-v3-pipewire-fix 2>/dev/null || true)"
  if [ "$PKG_STATUS" = "install ok installed" ]; then
    if dpkg --verify pebble-v3-pipewire-fix >/dev/null 2>&1; then
      ok "Debian package pebble-v3-pipewire-fix passed dpkg --verify"
    else
      fail "Debian package pebble-v3-pipewire-fix failed dpkg --verify"
    fi
  fi
fi

echo ""
echo "=== 2. WirePlumber Version ==="
WP_CHECKED=0
if command -v dpkg-query >/dev/null 2>&1 && command -v dpkg >/dev/null 2>&1; then
  # shellcheck disable=SC2016
  WP_LINE="$(dpkg-query -W -f='${Status}\t${Version}\n' wireplumber 2>/dev/null || true)"
  if [[ "$WP_LINE" == "install ok installed"$'\t'* ]]; then
    WP_VER="${WP_LINE#*$'\t'}"
    WP_CHECKED=1
    if dpkg --compare-versions "$WP_VER" ge "0.5.0"; then
      ok "WirePlumber package version ${WP_VER} (>= 0.5.0)"
    else
      fail "WirePlumber >= 0.5.0 required (found: ${WP_VER})"
    fi
  fi
fi

if [ "$WP_CHECKED" -eq 0 ]; then
  if command -v wireplumber >/dev/null 2>&1; then
    WP_VER_STR="$(wireplumber --version 2>/dev/null | awk '/libwireplumber/ { print $NF; exit }' || true)"
    if [ -z "$WP_VER_STR" ]; then
      fail "Could not parse WirePlumber version"
    elif command -v dpkg >/dev/null 2>&1 && dpkg --compare-versions "$WP_VER_STR" ge "0.5.0"; then
      ok "WirePlumber binary version ${WP_VER_STR} (>= 0.5.0)"
    else
      WP_MAJOR="${WP_VER_STR%%.*}"
      WP_REST="${WP_VER_STR#*.}"
      WP_MINOR="${WP_REST%%.*}"
      if [[ "$WP_MAJOR" =~ ^[0-9]+$ ]] && [[ "$WP_MINOR" =~ ^[0-9]+$ ]] && \
         { [ "$WP_MAJOR" -gt 0 ] || [ "$WP_MINOR" -ge 5 ]; }; then
        ok "WirePlumber binary version ${WP_VER_STR} (>= 0.5.0)"
      else
        fail "WirePlumber >= 0.5.0 required (found: $(sanitize_print "$WP_VER_STR"))"
      fi
    fi
  else
    fail "WirePlumber not installed"
  fi
fi

echo ""
echo "=== 3. USB Device Presence (041e:3272) ==="
USB_FOUND=0
for dev in /sys/bus/usb/devices/*; do
  if [ -r "${dev}/idVendor" ] && [ -r "${dev}/idProduct" ]; then
    VID="$(cat "${dev}/idVendor" 2>/dev/null || true)"
    PID="$(cat "${dev}/idProduct" 2>/dev/null || true)"
    if [ "$VID" = "041e" ] && [ "$PID" = "3272" ]; then
      USB_FOUND=1
      break
    fi
  fi
done
if [ "$USB_FOUND" -eq 1 ]; then
  ok "Creative Pebble V3 (041e:3272) detected on USB"
else
  warn "Creative Pebble V3 (041e:3272) is not currently connected; skipping live PipeWire checks"
fi

echo ""
echo "=== 4. Live PipeWire / WirePlumber Properties ==="
if [ "$USB_FOUND" -eq 1 ]; then
  if [ "$(id -u)" -eq 0 ]; then
    warn "Running as root; re-run ./scripts/verify.sh as your normal desktop user to inspect PipeWire."
  elif ! command -v pactl >/dev/null 2>&1; then
    warn "pactl not installed; cannot query live PipeWire sink/card flags."
  else
    CARDS_OUT="$(pactl list cards 2>/dev/null || true)"
    SINKS_OUT="$(pactl list sinks 2>/dev/null || true)"

    if [ -z "$CARDS_OUT" ] && [ -z "$SINKS_OUT" ]; then
      warn "Could not connect to PipeWire session (ensure you run this inside your desktop user session)."
    else
      CARD_BLOCK="$(awk '
        /^Card #[0-9]+$/ {
          if (has_vid && has_pid) { print block; found=1; exit }
          block=$0 "\n"; has_vid=0; has_pid=0; next
        }
        { block = block $0 "\n" }
        /^[[:space:]]*device\.vendor\.id = "0x041e"$/ { has_vid=1 }
        /^[[:space:]]*device\.product\.id = "0x3272"$/ { has_pid=1 }
        END { if (!found && has_vid && has_pid) print block }
      ' <<< "$CARDS_OUT")"

      SINK_BLOCK="$(awk '
        /^Sink #[0-9]+$/ {
          if (has_vid && has_pid) { print block; found=1; exit }
          block=$0 "\n"; has_vid=0; has_pid=0; next
        }
        { block = block $0 "\n" }
        /^[[:space:]]*device\.vendor\.id = "0x041e"$/ { has_vid=1 }
        /^[[:space:]]*device\.product\.id = "0x3272"$/ { has_pid=1 }
        END { if (!found && has_vid && has_pid) print block }
      ' <<< "$SINKS_OUT")"

      if [ -z "$CARD_BLOCK" ]; then
        warn "Pebble V3 card not found in pactl list cards"
      else
        if grep -Eq '^[[:space:]]*api\.alsa\.soft-mixer = "true"$' <<< "$CARD_BLOCK"; then
          ok "Card property api.alsa.soft-mixer = true is active"
        else
          fail "Card property api.alsa.soft-mixer = true is NOT active (run: systemctl --user restart wireplumber)"
        fi
        if grep -Eq '^[[:space:]]*api\.alsa\.disable-mixer-path = "true"$' <<< "$CARD_BLOCK"; then
          ok "Card property api.alsa.disable-mixer-path = true is active"
        else
          fail "Card property api.alsa.disable-mixer-path = true is NOT active"
        fi
      fi

      if [ -z "$SINK_BLOCK" ]; then
        warn "Pebble V3 sink not found in pactl list sinks (profile may be off)"
      else
        FLAGS_LINE="$(awk -F'Flags: ' '/^[[:space:]]*Flags: / { print $2; exit }' <<< "$SINK_BLOCK")"
        FLAGS_SAFE="$(sanitize_print "$FLAGS_LINE")"
        if [ -z "$FLAGS_LINE" ]; then
          fail "Could not parse Flags line from pactl sink output"
        elif grep -Eq '\bHW_VOLUME_CTRL\b|\bHW_MUTE_CTRL\b' <<< "$FLAGS_LINE"; then
          fail "Sink still advertises hardware mixer flags (${FLAGS_SAFE}); software mixer is NOT active"
        else
          ok "Sink Flags (${FLAGS_SAFE}) exclude HW_VOLUME_CTRL and HW_MUTE_CTRL"
        fi
      fi
    fi
  fi

  echo ""
  echo "=== 5. Read-Only ALSA Hardware Mixer State ==="
  if command -v amixer >/dev/null 2>&1; then
    ALSA_CARD=""
    for card_usbid in /proc/asound/card[0-9]*/usbid; do
      if [ -r "$card_usbid" ] && [ "$(cat "$card_usbid" 2>/dev/null || true)" = "041e:3272" ]; then
        CANDIDATE="${card_usbid#/proc/asound/card}"
        CANDIDATE="${CANDIDATE%/usbid}"
        if [[ "$CANDIDATE" =~ ^[0-9]+$ ]]; then
          ALSA_CARD="$CANDIDATE"
          break
        fi
      fi
    done

    if [ -n "$ALSA_CARD" ]; then
      AMIX_OUT="$(amixer -c "$ALSA_CARD" contents 2>/dev/null || true)"
      if [ -z "$AMIX_OUT" ]; then
        warn "Could not read ALSA mixer contents for card ${ALSA_CARD}"
      else
        PCM_SW="$(awk '
          /^numid=/ { in_sw = (/name='\''PCM Playback Switch'\''/) }
          in_sw && /^[[:space:]]*: values=/ { sub(/^[[:space:]]*: values=/, ""); print; exit }
        ' <<< "$AMIX_OUT")"
        PCM_VOL="$(awk '
          /^numid=/ { in_vol = (/name='\''PCM Playback Volume'\''/) }
          in_vol && /^[[:space:]]*: values=/ { sub(/^[[:space:]]*: values=/, ""); print; exit }
        ' <<< "$AMIX_OUT")"

        if [ -z "$PCM_SW" ] && [ -z "$PCM_VOL" ]; then
          warn "Could not locate PCM Playback Switch/Volume controls in amixer output"
        elif [ "$PCM_SW" = "off" ]; then
          warn "Hardware PCM Playback Switch is muted; power-cycle the Pebble V3 once to restore clean hardware state."
        elif [ -n "$PCM_VOL" ] && [ "$PCM_VOL" != "255,255" ]; then
          warn "Hardware PCM Playback Volume is $(sanitize_print "$PCM_VOL") (expected 255,255 after fresh boot); power-cycle the Pebble V3 once."
        else
          ok "Read-only ALSA hardware mixer state looks clean (Switch=${PCM_SW:-unknown}, Volume=${PCM_VOL:-unknown})"
        fi
      fi
    fi
  fi
fi

echo ""
echo "Summary: ${PASS} passed, ${WARN} warning(s), ${FAIL} failed"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
