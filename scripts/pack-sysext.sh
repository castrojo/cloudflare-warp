#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${WARP_VERSION:-$(tr -d '[:space:]' < "$REPO_ROOT/WARP_VERSION")}"

case "${TARGET_ARCH:-$(uname -m)}" in
  x86_64|amd64|x86-64)
    SYSEXT_ARCH="x86-64"
    ;;
  aarch64|arm64)
    SYSEXT_ARCH="arm64"
    ;;
  *)
    echo "Unsupported architecture: ${TARGET_ARCH:-$(uname -m)}" >&2
    exit 1
    ;;
esac

IMAGE_NAME="${IMAGE_NAME:-cloudflare-warp}"
STAGE_DIR="${STAGE_DIR:-$REPO_ROOT/build/stage-${VERSION}-${SYSEXT_ARCH}}"
OUT_DIR="${OUT_DIR:-$REPO_ROOT/dist}"
OUT_RAW="${OUT_RAW:-$OUT_DIR/${IMAGE_NAME}-${VERSION}-${SYSEXT_ARCH}.raw}"

if [ ! -d "$STAGE_DIR" ]; then
  echo "Staging directory does not exist: $STAGE_DIR" >&2
  exit 1
fi

for forbidden in usr/sbin bin lib etc; do
  if [ -e "$STAGE_DIR/$forbidden" ]; then
    echo "ERROR: $STAGE_DIR/$forbidden must not exist in a merged-/usr sysext" >&2
    exit 1
  fi
done

mkdir -p "$OUT_DIR"
rm -f "$OUT_RAW" "${OUT_RAW}.zst"

SEED_UUID="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_DNS, f"sysext-{sys.argv[1]}-{sys.argv[2]}-{sys.argv[3]}"))' "$IMAGE_NAME" "$VERSION" "$SYSEXT_ARCH")"

REPART_ARGS=(
  --empty=create
  --size=auto
  --dry-run=no
  --root="$STAGE_DIR"
  --architecture="$SYSEXT_ARCH"
  --seed="$SEED_UUID"
)

if [ -n "${VERITY_SIGNING_KEY:-}" ] && [ -n "${VERITY_SIGNING_CERT:-}" ]; then
  REPART_ARGS+=(
    --definitions="$REPO_ROOT/repart.d"
    --private-key="$VERITY_SIGNING_KEY"
    --certificate="$VERITY_SIGNING_CERT"
  )
else
  echo "WARNING: VERITY_SIGNING_KEY/VERITY_SIGNING_CERT not set; building unsigned verity DDI" >&2
  REPART_ARGS+=(
    --definitions="$REPO_ROOT/repart.d-unsigned"
  )
fi

systemd-repart "${REPART_ARGS[@]}" "$OUT_RAW"

if command -v systemd-dissect >/dev/null 2>&1; then
  systemd-dissect --validate "$OUT_RAW"
fi

zstd -19 -T0 -f -k "$OUT_RAW"
echo "Built $OUT_RAW and ${OUT_RAW}.zst"
