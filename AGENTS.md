# Agent Guide (`cloudflare-warp` sysext)

This repository builds a signed `systemd-sysext` Discoverable Disk Image (DDI) for the Cloudflare One Client (`cloudflare-warp`) targeting Freedesktop SDK 25.08 / 26.08 hosts (GNOME OS, Project Bluefin Dakota).

## Project Skills

Load the matching skill in `.agents/skills/` before editing:

- `sysext-cloudflare-warp` — Staging, patching, FSDK ABI checks, `systemd-repart` DDI layout, and verification.
- `sysext-release` — Versioning, dm-verity/GPG/Cosign signing, SLSA provenance, `systemd-sysupdate` / `updatectl` transfers, and GHCR OCI publication.

## Non-Negotiable Invariants

- **Merged-`/usr` only**: `systemd-sysext` overlays `/usr` and `/opt` only. Never leave `/bin`, `/lib`, `/etc`, or `/usr/sbin` in the staged rootfs (GNOME OS and Dakota symlink `/usr/sbin -> bin`).
- **No hardcoded `.wants` symlinks**: Ship systemd presets in `/usr/lib/systemd/{system,user}-preset/` rather than `.wants/` symlinks.
- **Preserve capability patches**: `warp-svc.service` must run `/usr/bin/warp-svc` and carry `CAP_DAC_READ_SEARCH` in both `CapabilityBoundingSet=` and `AmbientCapabilities=` because `sysext` images do not run `.deb` `postinst` `setcap`.
- **FSDK ABI ceiling**: Keep `DEBIAN_SUITE` at a suite whose `GLIBC_*` symbols do not exceed `2.42` (`FSDK 25.08` = glibc 2.42; `FSDK 26.08` = glibc 2.44) and verify with `ldd` and `readelf` in `scripts/stage-warp.sh`.
- **Evergreen docs**: Keep skills and docs as timeless operating procedures; never append dated session logs or resolved checklists.
- **Verification**: Always run `just lint` and `just test-repart` (and `just stage` + `just package` + `just verify` when modifying staging/packing) before committing.
