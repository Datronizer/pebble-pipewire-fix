# Security Policy

## Security Model

This project is intentionally designed with a minimal attack surface:

* **Static declarative configuration**: The fix installs a single WirePlumber 0.5 SPA-JSON file (`root:root`, mode `0644`) scoped strictly to `device.name = "~^alsa_card\\..+"`, `device.bus = "usb"`, `device.vendor.id = "0x041e"`, and `device.product.id = "0x3272"`. Even if an untrusted USB device spoofs `041e:3272`, the only effect is using software volume scaling on that device.
* **No root code execution in `.deb`**: The Debian package intentionally contains **zero maintainer scripts** (`preinst`, `postinst`, `prerm`, `postrm`, `config`, `triggers`), verified by an exact control-archive allowlist in `scripts/build-deb.sh` and CI.
* **Reproducible builds & integrity verification**:
  * `.deb` packages are built with `SOURCE_DATE_EPOCH` derived from `packaging/deb/changelog` and verified bit-for-bit reproducible in CI.
  * Every release includes a `.sha256` checksum file, and every `.deb` includes `DEBIAN/md5sums` for `dpkg --verify pebble-v3-pipewire-fix`.
* **Hardened helper scripts**: Scripts run with `#!/bin/bash -p`, `set -euo pipefail`, fixed `PATH`/`IFS`/`LC_ALL=C`, symlink and ownership checks, atomic file operations, inline config embedding in `install.sh` (no untrusted external file reads as root), and zero root-to-user session execution.
* **Supply-chain hardened CI/CD**: All GitHub Actions workflows use least-privilege `permissions`, pin actions to immutable 40-character commit SHAs, and never interpolate untrusted inputs into shell `run:` commands.

## Verifying a Downloaded Release

Before installing a release `.deb`, verify both the download checksum and package contents:

```bash
sha256sum -c pebble-v3-pipewire-fix_*.deb.sha256
dpkg-deb -I pebble-v3-pipewire-fix_*.deb
dpkg-deb -c pebble-v3-pipewire-fix_*.deb
dpkg-deb --ctrl-tarfile pebble-v3-pipewire-fix_*.deb | tar -tvf -
```

After installation, verify installed file integrity:

```bash
dpkg --verify pebble-v3-pipewire-fix
```

## Reporting a Vulnerability

If you discover a security issue in the packaging, scripts, or GitHub Actions workflows, please report it privately using **GitHub Security Advisories** (`Security` tab → `Report a vulnerability`) rather than opening a public issue.
