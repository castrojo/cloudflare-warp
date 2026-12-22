---
name: sysext-cloudflare-warp
description: Build, patch, pack, and verify the cloudflare-warp systemd-sysext DDI for Freedesktop SDK hosts (GNOME OS, Bluefin Dakota).
---

# Cloudflare WARP `systemd-sysext`

## When to Use

- Updating `WARP_VERSION`, `DEBIAN_SUITE`, or `DEP_PACKAGES` in `scripts/stage-warp.sh`
- Changing `repart.d/`, `units/`, `scripts/pack-sysext.sh`, or `scripts/verify-sysext.sh`
- Debugging shared library resolution or systemd unit behavior on GNOME OS / Bluefin Dakota

## Architectural Invariants

1. **Merged-`/usr` Hierarchy**:
   - `systemd-sysext` only merges `/usr` and `/opt`.
   - `scripts/stage-warp.sh` normalizes `/bin/*` -> `/usr/bin/` and `/lib/systemd/system/*` -> `/usr/lib/systemd/system/`, and removes `/lib` and `/etc`.
   - `/usr/sbin` must never exist (GNOME OS and Dakota symlink `/usr/sbin -> bin`).
2. **Patched Upstream Files**:
   - `usr/lib/systemd/system/warp-svc.service`: `ExecStart=/usr/bin/warp-svc`; `CAP_DAC_READ_SEARCH` appended to both `CapabilityBoundingSet=` and `AmbientCapabilities=` (replaces `.deb` `postinst` `setcap`).
   - `usr/lib/systemd/user/warp-taskbar.service`: `ExecStart=/usr/bin/warp-taskbar`.
   - `usr/share/dbus-1/services/com.cloudflare.WarpTaskbar.service`: `Exec=/usr/bin/warp-taskbar`.
   - `usr/share/applications/com.cloudflare.{warp,WarpTaskbar}.desktop`: `Exec=/usr/bin/...`.
3. **Systemd Presets & `extension-release`**:
   - Units ship disabled by default via `units/80-cloudflare-warp.preset` and `units/80-cloudflare-warp-user.preset` (no `.wants/` symlinks).
   - `extension-release.cloudflare-warp` uses `ID=_any`, `SYSEXT_SCOPE=system`, `EXTENSION_RELOAD_MANAGER=1`, `EXTENSION_RESTART_UNITS=warp-svc.service`, `IMAGE_ID=cloudflare-warp`, and `IMAGE_VERSION=<version>`.
4. **Freedesktop SDK ABI Compatibility**:
   - `DEBIAN_SUITE` (`trixie`) provides missing runtime libraries (`libayatana-*`, `libdbusmenu-*`, `libpcap0.8t64`) while FSDK provides `libtss2-*`, `libdbus-1`, `libnss3`, `libgtk-3`, etc.
   - `scripts/stage-warp.sh` enforces `GLIBC <= 2.42` (`MAX_GLIBC_VERSION`) via `readelf --version-info` and checks all binaries/libraries with `ldd` on matching host architectures.
5. **DDI Packaging (`systemd-repart`)**:
   - `repart.d/` produces a 3-partition EROFS + `dm-verity` + `root-verity-sig` GPT DDI using a deterministic UUIDv5 `--seed`.
   - `repart.d-unsigned/` is used only for local unsigned builds when `VERITY_SIGNING_KEY`/`VERITY_SIGNING_CERT` are unset.

## Standard Verification

```bash
just lint
just test-repart
just check-upstream
just stage
just package
just verify dist/cloudflare-warp-$(cat WARP_VERSION)-$(uname -m | sed 's/x86_64/x86-64/;s/aarch64/arm64/').raw
```
