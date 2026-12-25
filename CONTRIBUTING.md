# Contributing

Contributions, bug reports, and reports of other Creative Pebble USB revisions are welcome.

## Project Design Principles

1. **Minimal, declarative fix**: The installed runtime artifact is a single static WirePlumber 0.5 SPA-JSON configuration file ([config/51-pebble-v3-soft-mixer.conf](config/51-pebble-v3-soft-mixer.conf)) — no background daemons, kernel patches, or executable hooks.
2. **Zero root maintainer scripts in `.deb`**: The Debian package must never include `preinst`, `postinst`, `prerm`, `postrm`, `config`, or `triggers` scripts.
3. **Hardened shell scripts**: All scripts in `scripts/` must:
   * Begin with `#!/bin/bash -p` and `set -euo pipefail`.
   * Enforce a fixed `PATH`, `IFS`, `LC_ALL=C`, and `umask 022`.
   * Pass `bash -n scripts/*.sh` and `shellcheck -x -S style scripts/*.sh` with zero warnings.
   * Keep the embedded config in `scripts/install.sh` byte-for-byte identical to `config/51-pebble-v3-soft-mixer.conf` (verified automatically by `scripts/build-deb.sh`).
4. **Reproducible packaging**: `./scripts/build-deb.sh` must produce bit-for-bit identical `.deb` archives across repeated builds (enforced in CI).
5. **Privacy**: Never include personal hostnames, usernames, home paths, USB serial numbers, or unrelated machine hardware logs in commits, docs, or issues.

## Local Development & Testing

```bash
# 1. Syntax & ShellCheck
bash -n scripts/*.sh
shellcheck -x -S style scripts/*.sh

# 2. Build a reproducible Debian package (run as non-root)
./scripts/build-deb.sh

# 3. Verify installed state (read-only)
./scripts/verify.sh
```

## Cutting a New Release

1. Update `Version:` in `packaging/deb/control` and add a matching entry at the top of `packaging/deb/changelog` (valid RFC 2822 UTC date).
2. Commit and push to `main`, ensuring CI passes on Debian 13 (`debian:trixie-slim`).
3. Create and push a matching git tag (e.g., `git tag v1.0.0 && git push origin v1.0.0`). GitHub Actions will automatically build, verify reproducibility + Lintian + install/remove on Debian 13, and publish the `.deb` and `.sha256` to GitHub Releases.
