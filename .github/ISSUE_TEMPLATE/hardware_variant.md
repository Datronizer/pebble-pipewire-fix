---
name: Hardware variant request
about: Report another Creative Pebble revision or USB audio device with the same Feature Unit bug
title: "[Hardware] "
labels: enhancement
assignees: ""
---

### Device Model
- Exact speaker/device model:
- USB Vendor:Product ID (`lsusb` line, with bus/device numbers redacted if desired):

### Symptoms
- Does software volume change or mute silence/crash the speaker until power-cycled?
- Does `dmesg` report bogus dB values (e.g., `bogus dB values (-12800/-12700), disabling dB reporting`)?

### Sanitized Mixer & USB Info
> **Privacy reminder:** Redact any serial numbers, hostnames, or unrelated USB devices before posting.

```text
# Output of: cat /proc/asound/<card>/usbmixer
```

```text
# Relevant AudioControl / FEATURE_UNIT section of: lsusb -v -d <VID:PID>
```
