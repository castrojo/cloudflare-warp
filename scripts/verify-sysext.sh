#!/usr/bin/env bash
set -euo pipefail

RAW_IMAGE="${1:?Usage: verify-sysext.sh <path/to/cloudflare-warp-*.raw> [verity.crt]}"
VERITY_CERT="${2:-}"

if [ ! -f "$RAW_IMAGE" ]; then
  echo "Image not found: $RAW_IMAGE" >&2
  exit 1
fi

echo "Validating DDI: $RAW_IMAGE"
systemd-dissect --validate "$RAW_IMAGE"

GPT_JSON="$(sfdisk -J "$RAW_IMAGE")"
if ! grep -qE '"name":\s*"root-' <<< "$GPT_JSON"; then
  echo "ERROR: Expected root partition in GPT table" >&2
  exit 1
fi
if ! grep -qE '"name":\s*"root-.*-verity"' <<< "$GPT_JSON"; then
  echo "ERROR: Expected root-*-verity partition in GPT table" >&2
  exit 1
fi
if [ -n "$VERITY_CERT" ]; then
  if ! grep -qE '"name":\s*"root-.*-verity-sig"' <<< "$GPT_JSON"; then
    echo "ERROR: Expected root-*-verity-sig partition in signed image" >&2
    exit 1
  fi
  if [ ! -f "$VERITY_CERT" ]; then
    echo "ERROR: Verity certificate not found: $VERITY_CERT" >&2
    exit 1
  fi
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

read -r SECTOR_SIZE ROOT_START ROOT_SIZE < <(
  python3 -c '
import json, re, sys
data = json.load(sys.stdin)["partitiontable"]
ss = data["sectorsize"]
for p in data["partitions"]:
    if re.match(r"^root-(?!.*-verity)", p.get("name", "")):
        print(ss, p["start"], p["size"])
        sys.exit(0)
sys.exit(1)
' <<< "$GPT_JSON"
)

dd if="$RAW_IMAGE" of="$TMP_DIR/root.erofs" bs="$SECTOR_SIZE" skip="$ROOT_START" count="$ROOT_SIZE" status=none
fsck.erofs --extract="$TMP_DIR/root" "$TMP_DIR/root.erofs" >/dev/null

LIST_OUT="$(cd "$TMP_DIR/root" && find . -mindepth 1 | sed 's|^\.||')"

for forbidden in '^/usr/sbin(/|$)' '^/bin(/|$)' '^/lib(/|$)' '^/etc(/|$)'; do
  if grep -qE "$forbidden" <<< "$LIST_OUT"; then
    echo "ERROR: Image contains forbidden path matching '$forbidden'" >&2
    exit 1
  fi
done

for required in \
  '^/usr/bin/warp-cli$' \
  '^/usr/bin/warp-svc$' \
  '^/usr/bin/warp-dex$' \
  '^/usr/bin/warp-diag$' \
  '^/usr/bin/warp-taskbar$' \
  '^/usr/lib/warp/warp-taskbar$' \
  '^/usr/lib/systemd/system/warp-svc\.service$' \
  '^/usr/lib/systemd/user/warp-taskbar\.service$' \
  '^/usr/lib/systemd/system-preset/80-cloudflare-warp\.preset$' \
  '^/usr/lib/systemd/user-preset/80-cloudflare-warp\.preset$' \
  '^/usr/lib/tmpfiles\.d/cloudflare-warp\.conf$' \
  '^/usr/share/dbus-1/services/com\.cloudflare\.WarpTaskbar\.service$' \
  '^/usr/share/applications/com\.cloudflare\.warp\.desktop$' \
  '^/usr/share/applications/com\.cloudflare\.WarpTaskbar\.desktop$' \
  '^/usr/lib/extension-release\.d/extension-release\.cloudflare-warp$' \
  '^/usr/lib/(x86_64|aarch64)-linux-gnu/libpcap\.so\.0\.8$' \
  '^/usr/lib/(x86_64|aarch64)-linux-gnu/libayatana-appindicator3\.so\.1$' \
  '^/usr/lib/(x86_64|aarch64)-linux-gnu/libayatana-indicator3\.so\.7$' \
  '^/usr/lib/(x86_64|aarch64)-linux-gnu/libayatana-ido3-0\.4\.so\.0$' \
  '^/usr/lib/(x86_64|aarch64)-linux-gnu/libdbusmenu-glib\.so\.4$' \
  '^/usr/lib/(x86_64|aarch64)-linux-gnu/libdbusmenu-gtk3\.so\.4$'
do
  if ! grep -qE "$required" <<< "$LIST_OUT"; then
    echo "ERROR: Missing expected path matching '$required' in $RAW_IMAGE" >&2
    exit 1
  fi
done

SVC_UNIT="$TMP_DIR/root/usr/lib/systemd/system/warp-svc.service"
if ! grep -qE '^ExecStart=/usr/bin/warp-svc$' "$SVC_UNIT"; then
  echo "ERROR: warp-svc.service ExecStart is not /usr/bin/warp-svc" >&2
  exit 1
fi
if ! grep -qE '^CapabilityBoundingSet=.*CAP_DAC_READ_SEARCH' "$SVC_UNIT" || \
   ! grep -qE '^AmbientCapabilities=.*CAP_DAC_READ_SEARCH' "$SVC_UNIT"; then
  echo "ERROR: warp-svc.service missing CAP_DAC_READ_SEARCH capability" >&2
  exit 1
fi

USER_UNIT="$TMP_DIR/root/usr/lib/systemd/user/warp-taskbar.service"
if ! grep -qE '^ExecStart=/usr/bin/warp-taskbar$' "$USER_UNIT"; then
  echo "ERROR: warp-taskbar.service ExecStart is not /usr/bin/warp-taskbar" >&2
  exit 1
fi

DBUS_SVC="$TMP_DIR/root/usr/share/dbus-1/services/com.cloudflare.WarpTaskbar.service"
if ! grep -qE '^Exec=/usr/bin/warp-taskbar$' "$DBUS_SVC"; then
  echo "ERROR: com.cloudflare.WarpTaskbar.service Exec is not /usr/bin/warp-taskbar" >&2
  exit 1
fi

for desktop in \
  "$TMP_DIR/root/usr/share/applications/com.cloudflare.warp.desktop" \
  "$TMP_DIR/root/usr/share/applications/com.cloudflare.WarpTaskbar.desktop"
do
  if grep -qE '^Exec=/bin/' "$desktop"; then
    echo "ERROR: $desktop still references /bin/" >&2
    exit 1
  fi
done

EXT_REL="$TMP_DIR/root/usr/lib/extension-release.d/extension-release.cloudflare-warp"
for key in \
  '^ID=_any$' \
  '^ARCHITECTURE=' \
  '^SYSEXT_SCOPE=system$' \
  '^EXTENSION_RELOAD_MANAGER=1$' \
  '^EXTENSION_RESTART_UNITS=warp-svc\.service$' \
  '^IMAGE_ID=cloudflare-warp$' \
  '^IMAGE_VERSION='
do
  if ! grep -qE "$key" "$EXT_REL"; then
    echo "ERROR: extension-release.cloudflare-warp missing '$key'" >&2
    exit 1
  fi
done

if [ -n "$VERITY_CERT" ]; then
  read -r SIG_START SIG_SIZE < <(
    python3 -c '
import json, re, sys
data = json.load(sys.stdin)["partitiontable"]
for p in data["partitions"]:
    if re.match(r"^root-.*-verity-sig$", p.get("name", "")):
        print(p["start"], p["size"])
        sys.exit(0)
sys.exit(1)
' <<< "$GPT_JSON"
  )
  dd if="$RAW_IMAGE" of="$TMP_DIR/sig.raw" bs="$SECTOR_SIZE" skip="$SIG_START" count="$SIG_SIZE" status=none
  python3 -c '
import base64, json, sys
raw = open(sys.argv[1], "rb").read().rstrip(b"\x00")
obj = json.loads(raw)
open(sys.argv[2], "wb").write(base64.b64decode(obj["signature"]))
open(sys.argv[3], "wb").write(obj["rootHash"].encode())
' "$TMP_DIR/sig.raw" "$TMP_DIR/sig.der" "$TMP_DIR/roothash.txt"
  if ! openssl cms -verify -inform DER -in "$TMP_DIR/sig.der" -content "$TMP_DIR/roothash.txt" -binary -CAfile "$VERITY_CERT" -purpose any -out /dev/null 2>/dev/null; then
    echo "ERROR: dm-verity CMS signature verification failed against $VERITY_CERT" >&2
    exit 1
  fi
fi

echo "All cloudflare-warp sysext layout and verity checks passed."
