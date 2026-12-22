# cloudflare-warp

Signed `systemd-sysext` Discoverable Disk Image (DDI) for the **Cloudflare One Client (WARP)** (`x86-64` and `arm64`), built from Cloudflare's official Debian `trixie` packages and verified against **Freedesktop SDK 25.08 / 26.08** (`GLIBC <= 2.42`) for **GNOME OS**, **Project Bluefin Dakota**, and other FSDK-based immutable hosts.

## Contents

- **Daemon & CLI**: `warp-svc`, `warp-cli`, `warp-dex`, `warp-diag` in `/usr/bin/`
- **Desktop Taskbar & URL Handler**: `warp-taskbar` (`/usr/bin/warp-taskbar`, `/usr/lib/warp/`), D-Bus activation (`com.cloudflare.WarpTaskbar.service`), and `.desktop` entries (including `com.cloudflare.warp://` Zero Trust SSO handler)
- **Bundled Debian `trixie` runtime libraries** (not shipped in Freedesktop SDK / GNOME OS / Dakota) in `/usr/lib/{x86_64,aarch64}-linux-gnu/`:
  - `libayatana-appindicator3-1`
  - `libayatana-indicator3-7`
  - `libayatana-ido3-0.4-0`
  - `libdbusmenu-glib4`
  - `libdbusmenu-gtk3-4`
  - `libpcap0.8t64`
- **Systemd integration**:
  - `warp-svc.service` patched for `/usr/bin/warp-svc` with `CAP_DAC_READ_SEARCH` added to `CapabilityBoundingSet=` and `AmbientCapabilities=` (replacing `.deb` `postinst` `setcap`)
  - `warp-taskbar.service` user unit patched for `/usr/bin/warp-taskbar`
  - `80-cloudflare-warp.preset` (system and user presets, disabled by default)
  - `cloudflare-warp.conf` (`tmpfiles.d` for `/var/lib/cloudflare-warp` and `/var/log/cloudflare-warp`)
  - `extension-release.cloudflare-warp` (`ID=_any`, `SYSEXT_SCOPE=system`, `EXTENSION_RELOAD_MANAGER=1`, `EXTENSION_RESTART_UNITS=warp-svc.service`, `IMAGE_ID=cloudflare-warp`)

## Install (Standalone)

`systemd-sysupdate` verifies `SHA256SUMS.gpg` against `/etc/systemd/import-pubring.pgp` and stages versioned `.raw` DDIs into `/var/lib/extensions/cloudflare-warp.raw.v/` (per `systemd.v(7)`). Installing `cloudflare-warp-verity.crt` into `/etc/verity.d/` enables `dm-verity` signature enforcement (`--image-policy=root=signed`).

```bash
RELEASE_URL="https://github.com/castrojo/cloudflare-warp/releases/latest/download"

sudo install -d /etc/verity.d /etc/sysupdate.cloudflare-warp.d
# Append to import-pubring.pgp so existing sysext signing keys are preserved
curl -fsSL "$RELEASE_URL/cloudflare-warp-gpg.pgp" | sudo tee -a /etc/systemd/import-pubring.pgp >/dev/null
curl -fsSL "$RELEASE_URL/cloudflare-warp-verity.crt" | sudo tee /etc/verity.d/cloudflare-warp-verity.crt >/dev/null
curl -fsSL "$RELEASE_URL/sysupdate.cloudflare-warp.component" | sudo tee /etc/sysupdate.cloudflare-warp.component >/dev/null
curl -fsSL "$RELEASE_URL/50-cloudflare-warp.transfer" | sudo tee /etc/sysupdate.cloudflare-warp.d/50-cloudflare-warp.transfer >/dev/null

# Using updatectl (systemd >= 257) or systemd-sysupdate directly:
sudo updatectl update component:cloudflare-warp
# or: sudo /usr/lib/systemd/systemd-sysupdate --component=cloudflare-warp update

sudo systemd-sysext --image-policy=root=signed refresh
```

To additionally verify Cosign signatures and SLSA provenance on the release `.raw.zst` and `SHA256SUMS` artifacts:

```bash
cosign verify-blob --bundle SHA256SUMS.sigstore.json \
  --certificate-identity-regexp '^https://github\.com/castrojo/cloudflare-warp/\.github/workflows/release\.yml@refs/(tags/v.+|heads/main)$' \
  --certificate-oidc-issuer 'https://token.actions.githubusercontent.com' \
  SHA256SUMS
gh attestation verify SHA256SUMS --repo castrojo/cloudflare-warp
```

## Enable & Connect

All units ship disabled by default via `80-cloudflare-warp.preset`:

```bash
sudo systemd-tmpfiles --create /usr/lib/tmpfiles.d/cloudflare-warp.conf
sudo systemctl enable --now warp-svc.service

# Register and connect (or `warp-cli registration new <team-name>` for Zero Trust)
warp-cli --accept-tos registration new
warp-cli connect

# Optional: enable the graphical taskbar in your user session
systemctl --user enable --now warp-taskbar.service
```

Verify status:

```bash
systemd-sysext status
systemctl status warp-svc.service
warp-cli status
```

## Update & Rollback

```bash
sudo updatectl update component:cloudflare-warp
sudo systemd-sysext --image-policy=root=signed refresh
```

`EXTENSION_RESTART_UNITS=warp-svc.service` automatically restarts `warp-svc.service` on refresh, and `systemd-sysext.service` automatically merges the newest `.raw` image on boot. To automate background downloads of new releases, enable `sudo systemctl enable --now systemd-sysupdate-update.timer`.

`InstancesMax=2` keeps the previous `.raw` DDI in `/var/lib/extensions/cloudflare-warp.raw.v/`. To roll back, remove the newer `.raw` file from `/var/lib/extensions/cloudflare-warp.raw.v/` and run `sudo systemd-sysext --image-policy=root=signed refresh`.

## Uninstall

```bash
systemctl --user disable --now warp-taskbar.service || true
sudo systemctl disable --now warp-svc.service
sudo systemd-sysext unmerge
sudo rm -rf /var/lib/extensions/cloudflare-warp.raw.v
sudo systemd-sysext refresh
```

## Key Generation (Maintainers)

Before cutting the first signed GitHub Release, generate the public/private keypairs as documented in [keys/README.md](keys/README.md), commit the public keys to `keys/`, and add `VERITY_SIGNING_KEY` and `GPG_SIGNING_KEY` to GitHub Actions secrets.

## Local Development

```bash
just lint
just test-repart
just check-upstream
just stage
just package
just verify dist/cloudflare-warp-$(cat WARP_VERSION)-x86-64.raw
```
