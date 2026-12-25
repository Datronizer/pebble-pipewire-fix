#!/bin/bash -p
# Build a reproducible Debian (.deb) package for pebble-v3-pipewire-fix without root.
set -euo pipefail

PATH="/usr/sbin:/usr/bin:/sbin:/bin"
export PATH
IFS=$' \t\n'
LC_ALL=C
export LC_ALL
unset GZIP
umask 022

if [ "$(id -u)" -eq 0 ]; then
  echo "Error: do not run build-deb.sh as root (uses dpkg-deb --root-owner-group)." >&2
  exit 1
fi

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)"
REPO_ROOT="$(CDPATH='' cd -- "${SCRIPT_DIR}/.." && pwd -P)"

for req_dir in "${REPO_ROOT}/config" "${REPO_ROOT}/packaging" "${REPO_ROOT}/packaging/deb"; do
  if [ -L "$req_dir" ] || [ ! -d "$req_dir" ]; then
    echo "Error: required directory missing or is a symlink: $req_dir" >&2
    exit 1
  fi
done

CONTROL_SRC="${REPO_ROOT}/packaging/deb/control"
COPYRIGHT_SRC="${REPO_ROOT}/packaging/deb/copyright"
CHANGELOG_SRC="${REPO_ROOT}/packaging/deb/changelog"
CONF_SRC="${REPO_ROOT}/config/51-pebble-v3-soft-mixer.conf"
INSTALL_SRC="${REPO_ROOT}/scripts/install.sh"
README_SRC="${REPO_ROOT}/README.md"
OUT_DIR="${REPO_ROOT}/dist"

for req_file in "$CONTROL_SRC" "$COPYRIGHT_SRC" "$CHANGELOG_SRC" "$CONF_SRC" "$INSTALL_SRC" "$README_SRC"; do
  if [ ! -f "$req_file" ] || [ -L "$req_file" ]; then
    echo "Error: required regular file missing or is a symlink: $req_file" >&2
    exit 1
  fi
done

for req_cmd in dpkg-deb gzip md5sum sha256sum find sort awk install mktemp xargs cat chmod mv touch tar date cmp; do
  if ! command -v "$req_cmd" >/dev/null 2>&1; then
    echo "Error: required command not found: $req_cmd" >&2
    exit 1
  fi
done

# Ensure the config embedded in scripts/install.sh matches config/51-pebble-v3-soft-mixer.conf.
EMBEDDED_CONF="$(awk '
  /^cat <<'\''EOF'\'' > "\$TMP_FILE"$/ { inside=1; next }
  /^EOF$/ { if (inside) { inside=0; exit } }
  inside { print }
' < "$INSTALL_SRC")"
if ! cmp -s -- "$CONF_SRC" <(printf '%s\n' "$EMBEDDED_CONF"); then
  echo "Error: embedded config in scripts/install.sh does not match config/51-pebble-v3-soft-mixer.conf" >&2
  exit 1
fi

extract_field() {
  local field="$1"
  awk -v f="$field" '
    $0 ~ "^" f ":[[:space:]]*" {
      sub("^" f ":[[:space:]]*", "")
      print
      exit
    }
  ' < "$CONTROL_SRC"
}

PKG_NAME="$(extract_field "Package")"
PKG_VERSION="$(extract_field "Version")"
PKG_ARCH="$(extract_field "Architecture")"

if [[ ! "$PKG_NAME" =~ ^[a-z0-9][a-z0-9+.-]+$ ]]; then
  echo "Error: invalid Package name in control file: $PKG_NAME" >&2
  exit 1
fi
if [[ ! "$PKG_VERSION" =~ ^[0-9][A-Za-z0-9.+:~-]*$ ]]; then
  echo "Error: invalid Version in control file: $PKG_VERSION" >&2
  exit 1
fi
if [[ ! "$PKG_ARCH" =~ ^(all|amd64|arm64|armhf|armel|i386|riscv64|ppc64el|s390x)$ ]]; then
  echo "Error: invalid Architecture in control file: $PKG_ARCH" >&2
  exit 1
fi

# Derive deterministic SOURCE_DATE_EPOCH from packaging/deb/changelog for reproducible builds.
if [ -z "${SOURCE_DATE_EPOCH:-}" ]; then
  if command -v dpkg-parsechangelog >/dev/null 2>&1; then
    SOURCE_DATE_EPOCH="$(dpkg-parsechangelog -l "$CHANGELOG_SRC" -STimestamp)"
  else
    CHANGELOG_DATE="$(awk '/^ -- / { sub(/^ -- .*  /, ""); print; exit }' < "$CHANGELOG_SRC")"
    SOURCE_DATE_EPOCH="$(date -u -d "$CHANGELOG_DATE" '+%s')"
  fi
fi
if [[ ! "$SOURCE_DATE_EPOCH" =~ ^[0-9]+$ ]]; then
  echo "Error: invalid SOURCE_DATE_EPOCH: $SOURCE_DATE_EPOCH" >&2
  exit 1
fi
export SOURCE_DATE_EPOCH

STAGE_DIR=""
TMP_DEB=""
TMP_SHA=""
cleanup() {
  if [ -n "${TMP_DEB:-}" ]; then
    rm -f -- "$TMP_DEB"
  fi
  if [ -n "${TMP_SHA:-}" ]; then
    rm -f -- "$TMP_SHA"
  fi
  if [ -n "${STAGE_DIR:-}" ] && [ -d "$STAGE_DIR" ]; then
    rm -rf -- "$STAGE_DIR"
  fi
}
trap cleanup EXIT

STAGE_DIR="$(mktemp -d -- /tmp/pebble-deb.XXXXXX)"
PKG_ROOT="${STAGE_DIR}/${PKG_NAME}"
WP_DIR="${PKG_ROOT}/usr/share/wireplumber/wireplumber.conf.d"
DOC_DIR="${PKG_ROOT}/usr/share/doc/${PKG_NAME}"
DEBIAN_DIR="${PKG_ROOT}/DEBIAN"

install -d -m 0755 -- "$DEBIAN_DIR" "$WP_DIR" "$DOC_DIR"

install -m 0644 -- "$CONF_SRC" "${WP_DIR}/51-pebble-v3-soft-mixer.conf"
install -m 0644 -- "$COPYRIGHT_SRC" "${DOC_DIR}/copyright"
install -m 0644 -- "$README_SRC" "${DOC_DIR}/README.md"
gzip -9nc -- "$CHANGELOG_SRC" > "${DOC_DIR}/changelog.Debian.gz"
chmod 0644 -- "${DOC_DIR}/changelog.Debian.gz"

# Compute deterministic Installed-Size (matching dpkg-gencontrol: ceil(size/1024) + 1 KiB/dir).
INSTALLED_SIZE="$(
  (
    cd -- "${PKG_ROOT}/usr"
    find . -printf '%y %s\n'
  ) | awk '
    $1 == "f" || $1 == "l" { total += int(($2 + 1023) / 1024) }
    $1 != "f" && $1 != "l" { total += 1 }
    END { print total }
  '
)"

{
  awk '!/^Installed-Size:/ { print }' < "$CONTROL_SRC"
  printf 'Installed-Size: %s\n' "$INSTALLED_SIZE"
} > "${DEBIAN_DIR}/control"
chmod 0644 -- "${DEBIAN_DIR}/control"

(
  cd -- "$PKG_ROOT"
  find usr -type f -print0 | LC_ALL=C sort -z | xargs -0 md5sum
) > "${DEBIAN_DIR}/md5sums"
chmod 0644 -- "${DEBIAN_DIR}/md5sums"

# Enforce deterministic permissions and timestamps across the entire package tree.
(
  cd -- "$PKG_ROOT"
  find . -type d -exec chmod 0755 -- {} +
  find . -type f -exec chmod 0644 -- {} +
  find . -exec touch -h -d "@${SOURCE_DATE_EPOCH}" -- {} +
)

if [ -L "$OUT_DIR" ]; then
  echo "Error: output directory is a symlink: $OUT_DIR" >&2
  exit 1
fi
if [ -e "$OUT_DIR" ] && [ ! -d "$OUT_DIR" ]; then
  echo "Error: output path exists and is not a directory: $OUT_DIR" >&2
  exit 1
fi
install -d -m 0755 -- "$OUT_DIR"

DEB_FILENAME="${PKG_NAME}_${PKG_VERSION}_${PKG_ARCH}.deb"
DEB_PATH="${OUT_DIR}/${DEB_FILENAME}"
SHA_PATH="${DEB_PATH}.sha256"

if [ -L "$DEB_PATH" ] || [ -d "$DEB_PATH" ]; then
  echo "Error: target .deb path is a symlink or directory: $DEB_PATH" >&2
  exit 1
fi
if [ -L "$SHA_PATH" ] || [ -d "$SHA_PATH" ]; then
  echo "Error: target .sha256 path is a symlink or directory: $SHA_PATH" >&2
  exit 1
fi

# Stage both output artifacts inside OUT_DIR for atomic same-filesystem renames.
TMP_DEB="$(mktemp -- "${OUT_DIR}/.${DEB_FILENAME}.XXXXXX")"
TMP_SHA="$(mktemp -- "${OUT_DIR}/.${DEB_FILENAME}.sha256.XXXXXX")"

dpkg-deb --root-owner-group --uniform-compression -Zxz --build -- "$PKG_ROOT" "$TMP_DEB"
chmod 0644 -- "$TMP_DEB"

# Validate exact control archive allowlist (no maintainer scripts, no debconf config/triggers).
CTRL_LIST="$(dpkg-deb --ctrl-tarfile -- "$TMP_DEB" | tar -tf - | LC_ALL=C sort)"
EXPECTED_CTRL="$(printf './\n./control\n./md5sums')"
if [ "$CTRL_LIST" != "$EXPECTED_CTRL" ]; then
  echo "Error: unexpected control archive contents:" >&2
  printf '%s\n' "$CTRL_LIST" >&2
  exit 1
fi

if ! dpkg-deb --ctrl-tarfile -- "$TMP_DEB" | tar -tvf - | awk '$2 != "root/root" { print; exit 1 }'; then
  echo "Error: non-root ownership detected inside control archive!" >&2
  exit 1
fi

DATA_LIST="$(dpkg-deb -c -- "$TMP_DEB")"
if [ -z "$DATA_LIST" ]; then
  echo "Error: empty data archive in built package!" >&2
  exit 1
fi
if ! awk '$2 != "root/root" { print; exit 1 }' <<< "$DATA_LIST"; then
  echo "Error: non-root ownership detected inside data archive!" >&2
  exit 1
fi
if ! grep -q './usr/share/wireplumber/wireplumber.conf.d/51-pebble-v3-soft-mixer.conf$' <<< "$DATA_LIST"; then
  echo "Error: expected WirePlumber config missing from data archive!" >&2
  exit 1
fi

mv -fT -- "$TMP_DEB" "$DEB_PATH"
TMP_DEB=""

(
  cd -- "$OUT_DIR"
  sha256sum -- "$DEB_FILENAME"
) > "$TMP_SHA"
chmod 0644 -- "$TMP_SHA"
mv -fT -- "$TMP_SHA" "$SHA_PATH"
TMP_SHA=""

(
  cd -- "$OUT_DIR"
  sha256sum -c -- "${DEB_FILENAME}.sha256"
)

echo ""
echo "=== Package Metadata ==="
dpkg-deb -I -- "$DEB_PATH"

echo ""
echo "=== Package Contents ==="
dpkg-deb -c -- "$DEB_PATH"

echo ""
echo "Build verified (SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH}): ${DEB_PATH}"
