# Signing Keys

This directory holds the **public** verification keys committed to the repository and shipped in GitHub Releases:

- `cloudflare-warp-verity.crt` — X.509 certificate used by `systemd-sysext --image-policy=root=signed` (installed to `/etc/verity.d/`).
- `cloudflare-warp-gpg.pgp` — Binary OpenPGP keyring used by `systemd-sysupdate` to verify `SHA256SUMS.gpg` (installed to `/etc/systemd/import-pubring.pgp`).
- `cloudflare-warp-gpg.pub` — ASCII-armored OpenPGP public key.

**Never commit private keys (`*.key`, `*.pem`, secret GPG keys) to git.** Store them in GitHub Actions secrets:

- `VERITY_SIGNING_KEY`: PEM-encoded private key matching `keys/cloudflare-warp-verity.crt`
- `GPG_SIGNING_KEY`: ASCII-armored private GPG key matching `keys/cloudflare-warp-gpg.pgp`

## Generating Keys

### dm-verity X.509 keypair

```bash
openssl req -x509 -newkey rsa:4096 -sha256 -days 3650 -nodes \
  -subj '/CN=cloudflare-warp sysext verity' \
  -keyout cloudflare-warp-verity.key \
  -out keys/cloudflare-warp-verity.crt
```

### GPG manifest signing keypair

```bash
gpg --quick-generate-key "cloudflare-warp sysext release" ed25519 sign 3y
# Export public keys into keys/
gpg --export <KEY_ID> > keys/cloudflare-warp-gpg.pgp
gpg --armor --export <KEY_ID> > keys/cloudflare-warp-gpg.pub
# Export secret key for the GPG_SIGNING_KEY GitHub Actions secret
gpg --armor --export-secret-keys <KEY_ID>
```
