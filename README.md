# Creative Pebble V3 PipeWire / WirePlumber Fix (Debian 13)

[![CI](https://github.com/Datronizer/pebble-pipewire-fix/actions/workflows/ci.yml/badge.svg)](https://github.com/Datronizer/pebble-pipewire-fix/actions/workflows/ci.yml)

A system-wide WirePlumber 0.5 configuration fix and reproducible Debian (`.deb`) package for **Creative Pebble V3** USB speakers (`041e:3272`) on **Debian 13 (trixie)** (and other Linux distributions running PipeWire + WirePlumber 0.5+).

## Problem

On Linux with PipeWire and WirePlumber, changing the volume or toggling mute in software (e.g., desktop volume applets, `pavucontrol`, or `wpctl`) causes the Creative Pebble V3 to lose audio output or drop off the USB bus, requiring a physical power cycle to recover.

## Root Cause

The Creative Pebble V3 (`idVendor=0x041e`, `idProduct=0x3272`) uses an Actions Semiconductor USB Audio Class 1.0 (`bcdADC 1.00`) controller whose Feature Unit 9 firmware is defective:

1. **Malformed UAC 1.0 volume bounds**: Feature Unit 9 (`PCM Playback Volume`, `S16`, 2 channels) reports `min = -32768` (`0x8000`) and `max = -32513` (`0x80FF`). In USB Audio Class 1.0, volume is represented in `1/256 dB` units and `0x8000` is the reserved *Silence* (`-∞ dB`) sentinel, making the advertised range `-128.00 dB` to `-127.00 dB` (only 1 dB wide). The Linux `snd-usb-audio` driver logs:
   ```text
   usb X-Y: 9:0: bogus dB values (-12800/-12700), disabling dB reporting
   ```
2. **PipeWire binds to the broken hardware mixer by default**: WirePlumber's default ALSA Card Profile (ACP) maps `[Element PCM]` with `switch = mute` and `volume = merge`, exposing the sink with `HW_VOLUME_CTRL` and `HW_MUTE_CTRL`. Every software volume or mute adjustment therefore sends USB `SET_CUR` control transfers to Feature Unit 9.
3. **Hardware `SET_CUR` kills audio / resets USB**: Writing hardware volume values (`0x8000..0x80FF`) directly via ALSA (`amixer`) silences the speaker and can crash/disconnect its USB controller; even hardware mute/unmute `SET_CUR` writes corrupt the speaker's effective gain state.

## How This Fix Works

The fix installs a declarative WirePlumber 0.5 SPA-JSON rule scoped strictly to USB `041e:3272`:

```hocon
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
```

* **`api.alsa.soft-mixer = true`** moves all volume scaling and muting into PipeWire software so software UI controls never send `SET_CUR` volume or mute transfers to Feature Unit 9.
* **`api.alsa.disable-mixer-path = true`** prevents ACP from touching the hardware mixer even during port or profile activation (per `pipewire-props(7)`).
* The physical volume knob on the Pebble V3 continues to operate independently as an analog/hardware gain ceiling.

## Security Model

See [SECURITY.md](SECURITY.md) for the full threat model and verification instructions. Highlights:

* **Declarative configuration only**: Installs a single static SPA-JSON file — no executable hooks, daemons, kernel modules, or Lua scripts.
* **Zero root code execution in `.deb`**: The Debian package intentionally contains **no maintainer scripts** (`preinst`, `postinst`, `prerm`, `postrm`, `config`, or `triggers`), includes `DEBIAN/md5sums` for `dpkg --verify`, uses `SOURCE_DATE_EPOCH` for bit-for-bit reproducible builds, and packages all files as `root:root` (`0644`/`0755`).
* **Strict hardware scoping**: Rules only match anchored `device.name = "~^alsa_card\\..+"` with `device.bus = "usb"`, `device.vendor.id = "0x041e"`, and `device.product.id = "0x3272"`.
* **Hardened helper scripts**: All scripts run under `#!/bin/bash -p`, `set -euo pipefail`, fixed `PATH`/`IFS`/`LC_ALL=C`, and `umask 022`, with symlink/ownership checks and atomic writes.

## Option 1: Install a Pre-Built `.deb` from GitHub Releases (Easiest on Debian 13)

Download the latest `.deb` and `.deb.sha256` from the [GitHub Releases](https://github.com/Datronizer/pebble-pipewire-fix/releases) page, then verify and install:

```bash
# 1. Verify download checksum
sha256sum -c pebble-v3-pipewire-fix_*.deb.sha256

# 2. Install system-wide package (installs to /usr/share/wireplumber/wireplumber.conf.d/)
sudo apt install ./pebble-v3-pipewire-fix_*.deb

# 3. Restart WirePlumber (as your normal desktop user, NOT root)
systemctl --user restart wireplumber
```

Then **power-cycle the Pebble V3 once** (turn the knob off and back on, or replug USB) so the speaker boots cleanly at its untouched native hardware gain.

## Option 2: Build the `.deb` from Source

No `root` privileges are required to build:

```bash
./scripts/build-deb.sh
sudo apt install ./dist/pebble-v3-pipewire-fix_*.deb
systemctl --user restart wireplumber
```

Then power-cycle the Pebble V3 once.

> **Note if switching from `scripts/install.sh`:** WirePlumber gives `/etc/wireplumber/wireplumber.conf.d/` precedence over `/usr/share/wireplumber/wireplumber.conf.d/`. Run `sudo ./scripts/uninstall.sh` first so an `/etc` copy does not shadow the `.deb`-managed file. (To intentionally override a `/usr/share` rule locally, place a regular file containing `{}` or a higher-numbered `.conf` file in `/etc/wireplumber/wireplumber.conf.d/` — symlinks to `/dev/null` are ignored by WirePlumber 0.5.)

## Option 3: Manual System-Wide Install (Debian or Other Distros with WirePlumber 0.5+)

Installs to `/etc/wireplumber/wireplumber.conf.d/51-pebble-v3-soft-mixer.conf`:

```bash
sudo ./scripts/install.sh
systemctl --user restart wireplumber
```

Then power-cycle the Pebble V3 once.

## Verification

Run the read-only verification script as your normal desktop user:

```bash
./scripts/verify.sh
```

What a passing setup looks like:
1. Config and parent directories are owned by `root:root` with safe permissions (`0644` file, non-group/world-writable directories, no symlinks).
2. If installed via `.deb`, `dpkg --verify pebble-v3-pipewire-fix` passes with no output.
3. `pactl list cards` shows `api.alsa.soft-mixer = "true"` and `api.alsa.disable-mixer-path = "true"` on the Pebble V3 card.
4. `pactl list sinks` shows the Pebble V3 sink **without** `HW_VOLUME_CTRL` or `HW_MUTE_CTRL` in `Flags:`.
5. **Functional test**: Play audio through the Pebble V3, adjust software volume, and toggle software mute — audio should scale smoothly and resume cleanly without dropping out or requiring a power cycle.

## Troubleshooting

* **`Notice: Download is performed unsandboxed as root ... couldn't be accessed by user '_apt'`**: Harmless Debian `apt` notice when installing a local `.deb` stored inside a private (`0700`) home directory. `apt` still installs the package cleanly.
* **Unbalanced L/R volume after a prior crash**: If a previous failed volume write saved an asymmetric balance in WirePlumber's user state, reset the sink volume/balance in your desktop sound settings or run `wpctl set-volume @DEFAULT_AUDIO_SINK@ 1.0`.
* **Cold reboots (`alsa-restore.service`)**: On Debian 13, `alsa-restore.service` restores ALSA mixer states from `/var/lib/alsa/asound.state`. If you ever experience silence immediately after a cold boot, unplug the speaker and remove any stale `state.V3` block from `/var/lib/alsa/asound.state`.
* **Lag when click-dragging the KDE Plasma volume slider**: If `wpctl` and scroll-wheel volume changes are instant (~30 ms) but click-dragging Plasma's tray slider lags by ~1 second, this is an upstream KDE Plasma (`plasma-pa`) unthrottled `onMoved` event-flooding issue with high-polling-rate mice (e.g., 1000 Hz), unrelated to PipeWire's soft-mixer. Use scroll-wheel or media keys, or reduce mouse polling rate.

## Uninstall

* **If installed via `.deb`**:
  ```bash
  sudo apt remove pebble-v3-pipewire-fix
  systemctl --user restart wireplumber
  ```
* **If installed via `scripts/install.sh`**:
  ```bash
  sudo ./scripts/uninstall.sh
  systemctl --user restart wireplumber
  ```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). If you have another Creative Pebble model or USB speaker with the same UAC 1.0 Feature Unit bug, open a **Hardware variant request** issue.

## License

MIT — see [LICENSE](LICENSE).
