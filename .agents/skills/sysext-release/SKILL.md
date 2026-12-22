---
name: sysext-release
description: Release, sign (dm-verity, GPG, Cosign, SLSA), and distribute cloudflare-warp sysext DDIs and OCI images via GitHub Releases, GHCR, and systemd-sysupdate/updatectl.
---

# `cloudflare-warp` Sysext Release & Signing

## When to Use

- Updating `.github/workflows/ci.yml` or `.github/workflows/release.yml`
- Managing `keys/`, `sysupdate.cloudflare-warp.component`, or `sysupdate.cloudflare-warp.d/50-cloudflare-warp.transfer`
- Cutting a versioned release or debugging `systemd-sysupdate` / `updatectl` transfers

## Signing & Attestation Layers

1. **dm-verity CMS Signature** (kernel-enforced at `systemd-sysext --image-policy=root=signed refresh`):
   - `systemd-repart` embeds `root-verity-sig` using `secrets.VERITY_SIGNING_KEY` and `keys/cloudflare-warp-verity.crt`.
   - `scripts/verify-sysext.sh <raw> <crt>` validates the CMS signature with `openssl cms -verify`.
2. **OpenPGP Manifest** (verified by `systemd-sysupdate` / `updatectl`):
   - `SHA256SUMS` is detached-signed to `SHA256SUMS.gpg` using `secrets.GPG_SIGNING_KEY` and verified against `keys/cloudflare-warp-gpg.pgp`.
   - `sysupdate.cloudflare-warp.d/50-cloudflare-warp.transfer` sets `Verify=yes` and `InstancesMax=2` in `/var/lib/extensions/cloudflare-warp.raw.v/`.
3. **Sigstore Cosign & SLSA Provenance**:
   - Release `.raw.zst` files, `SHA256SUMS`, and the multi-arch GHCR OCI image (`ghcr.io/castrojo/cloudflare-warp`) are keyless-signed with Cosign and attested via `actions/attest-build-provenance`.

## Workflow Invariants

- Pin all third-party GitHub Actions to full commit SHAs with a version comment.
- Never commit private keys (`*.key`, `*.pem`, secret GPG keys); keep only public keys in `keys/`.
- Keep `sysupdate.cloudflare-warp.component` and `sysupdate.cloudflare-warp.d/50-cloudflare-warp.transfer` attached as GitHub Release assets so standalone installs stay self-contained.
