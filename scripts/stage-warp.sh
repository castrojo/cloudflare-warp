#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PINNED_VERSION="$(tr -d '[:space:]' < "$REPO_ROOT/WARP_VERSION")"
REQUESTED_VERSION="${WARP_VERSION:-$PINNED_VERSION}"
SUITE="${DEBIAN_SUITE:-$(tr -d '[:space:]' < "$REPO_ROOT/DEBIAN_SUITE")}"
MAX_GLIBC="${MAX_GLIBC_VERSION:-2.42}"

case "${TARGET_ARCH:-$(uname -m)}" in
  x86_64|amd64|x86-64)
    SYSEXT_ARCH="x86-64"
    DEB_ARCH="amd64"
    MULTIARCH="x86_64-linux-gnu"
    ;;
  aarch64|arm64)
    SYSEXT_ARCH="arm64"
    DEB_ARCH="arm64"
    MULTIARCH="aarch64-linux-gnu"
    ;;
  *)
    echo "Unsupported architecture: ${TARGET_ARCH:-$(uname -m)}" >&2
    exit 1
    ;;
esac

case "$(uname -m)" in
  x86_64) HOST_SYSEXT_ARCH="x86-64" ;;
  aarch64) HOST_SYSEXT_ARCH="arm64" ;;
  *) HOST_SYSEXT_ARCH="$(uname -m)" ;;
esac

CF_REPO="https://pkg.cloudflareclient.com"
DEBIAN_REPO="https://deb.debian.org/debian"

DEP_PACKAGES=(
  libayatana-appindicator3-1
  libayatana-indicator3-7
  libayatana-ido3-0.4-0
  libdbusmenu-glib4
  libdbusmenu-gtk3-4
  libpcap0.8t64
)

for cmd in curl ar tar xz sha256sum readelf ldd python3 awk sed grep zstd; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: required command '$cmd' not found" >&2
    exit 1
  fi
done

parse_pkg_info() {
  local packages_file="$1"
  local pkg_name="$2"
  awk -v pkg="$pkg_name" '
    $0 == "Package: " pkg { in_pkg = 1; ver = ""; fn = ""; sha = ""; next }
    in_pkg && /^$/ { exit }
    in_pkg && /^Version: / { ver = substr($0, 10) }
    in_pkg && /^Filename: / { fn = substr($0, 11) }
    in_pkg && /^SHA256: / { sha = substr($0, 9) }
    END {
      if (fn == "" || sha == "") exit 1
      print ver "\t" fn "\t" sha
    }
  ' "$packages_file"
}

download_and_verify() {
  local url="$1"
  local expected_sha="$2"
  local dest="$3"

  curl -fsSL -o "$dest" "$url"
  echo "${expected_sha}  ${dest}" | sha256sum -c - >/dev/null
}

WORK_DIR="${WORK_DIR:-$REPO_ROOT/build}"
OUT_DIR="${OUT_DIR:-$REPO_ROOT/dist}"
DL_DIR="$(mktemp -d)"
trap 'rm -rf "$DL_DIR"' EXIT

echo "==> Fetching Cloudflare WARP (${SUITE}/${DEB_ARCH}) package index..."
CF_PACKAGES="${DL_DIR}/cf-Packages"
curl -fsSL -o "$CF_PACKAGES" "${CF_REPO}/dists/${SUITE}/main/binary-${DEB_ARCH}/Packages"

IFS=$'\t' read -r CF_VER CF_FILENAME CF_SHA256 < <(parse_pkg_info "$CF_PACKAGES" "cloudflare-warp")
echo "    Upstream cloudflare-warp: ${CF_VER}"

if [ "$REQUESTED_VERSION" != "latest" ] && [ "$CF_VER" != "$REQUESTED_VERSION" ]; then
  echo "ERROR: Upstream cloudflare-warp version (${CF_VER}) does not match requested/pinned version (${REQUESTED_VERSION})." >&2
  echo "       Update WARP_VERSION or run with WARP_VERSION=latest." >&2
  exit 1
fi
VERSION="$CF_VER"

STAGE_DIR="${STAGE_DIR:-$WORK_DIR/stage-${VERSION}-${SYSEXT_ARCH}}"
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR" "$OUT_DIR"

CF_DEB="${DL_DIR}/cloudflare-warp.deb"
echo "==> Downloading ${CF_FILENAME}..."
download_and_verify "${CF_REPO}/${CF_FILENAME}" "$CF_SHA256" "$CF_DEB"

echo "==> Extracting cloudflare-warp..."
CF_EXTRACT="${DL_DIR}/cf-extract"
mkdir -p "$CF_EXTRACT"
(
  cd "$CF_EXTRACT"
  ar x "$CF_DEB"
  tar -xf data.tar.* -C "$STAGE_DIR"
)

# Normalize merged-/usr hierarchy for systemd-sysext (only /usr and /opt are overlaid,
# and Dakota/GNOME OS symlink /usr/sbin -> bin).
mkdir -p "${STAGE_DIR}/usr/bin" "${STAGE_DIR}/usr/lib/systemd/system"
if [ -d "${STAGE_DIR}/bin" ]; then
  mv "${STAGE_DIR}/bin/"* "${STAGE_DIR}/usr/bin/"
  rmdir "${STAGE_DIR}/bin"
fi
if [ -f "${STAGE_DIR}/lib/systemd/system/warp-svc.service" ]; then
  mv "${STAGE_DIR}/lib/systemd/system/warp-svc.service" "${STAGE_DIR}/usr/lib/systemd/system/warp-svc.service"
fi
rm -rf "${STAGE_DIR:?}/lib" "${STAGE_DIR:?}/etc"

if [ -e "${STAGE_DIR}/usr/sbin" ]; then
  echo "ERROR: ${STAGE_DIR}/usr/sbin must not exist (GNOME OS/Dakota symlink /usr/sbin -> bin)" >&2
  exit 1
fi

echo "==> Fetching Debian (${SUITE}/${DEB_ARCH}) package index for FSDK runtime libraries..."
DEB_PACKAGES="${DL_DIR}/deb-Packages"
curl -fsSL "${DEBIAN_REPO}/dists/${SUITE}/main/binary-${DEB_ARCH}/Packages.xz" | xz -dc > "$DEB_PACKAGES"

mkdir -p "${STAGE_DIR}/usr/lib/${MULTIARCH}"
for pkg in "${DEP_PACKAGES[@]}"; do
  IFS=$'\t' read -r pkg_ver pkg_fn pkg_sha < <(parse_pkg_info "$DEB_PACKAGES" "$pkg")
  echo "    Fetching ${pkg} (${pkg_ver})..."
  deb_file="${DL_DIR}/${pkg}.deb"
  download_and_verify "${DEBIAN_REPO}/${pkg_fn}" "$pkg_sha" "$deb_file"

  pkg_extract="${DL_DIR}/dep-${pkg}"
  mkdir -p "${pkg_extract}/root"
  (
    cd "$pkg_extract"
    ar x "$deb_file"
    tar -xf data.tar.* -C root
  )
  cp -a "${pkg_extract}/root/usr/lib/${MULTIARCH}/"*.so* "${STAGE_DIR}/usr/lib/${MULTIARCH}/"
done

echo "==> Patching systemd units, D-Bus activation, and desktop entries..."
SVC_UNIT="${STAGE_DIR}/usr/lib/systemd/system/warp-svc.service"
sed -i \
  -e 's|^ExecStart=/bin/warp-svc$|ExecStart=/usr/bin/warp-svc|' \
  -e '/^CapabilityBoundingSet=/ s|$| CAP_DAC_READ_SEARCH|' \
  -e '/^AmbientCapabilities=/ s|$| CAP_DAC_READ_SEARCH|' \
  "$SVC_UNIT"

USER_UNIT="${STAGE_DIR}/usr/lib/systemd/user/warp-taskbar.service"
sed -i 's|^ExecStart=/bin/warp-taskbar$|ExecStart=/usr/bin/warp-taskbar|' "$USER_UNIT"

DBUS_SVC="${STAGE_DIR}/usr/share/dbus-1/services/com.cloudflare.WarpTaskbar.service"
sed -i 's|^Exec=/bin/warp-taskbar$|Exec=/usr/bin/warp-taskbar|' "$DBUS_SVC"

for desktop in \
  "${STAGE_DIR}/usr/share/applications/com.cloudflare.WarpTaskbar.desktop" \
  "${STAGE_DIR}/usr/share/applications/com.cloudflare.warp.desktop"
do
  sed -i 's|^Exec=/bin/|Exec=/usr/bin/|' "$desktop"
done

echo "==> Installing systemd presets and tmpfiles.d..."
install -Dm0644 "$REPO_ROOT/units/80-cloudflare-warp.preset" \
  "${STAGE_DIR}/usr/lib/systemd/system-preset/80-cloudflare-warp.preset"
install -Dm0644 "$REPO_ROOT/units/80-cloudflare-warp-user.preset" \
  "${STAGE_DIR}/usr/lib/systemd/user-preset/80-cloudflare-warp.preset"
install -Dm0644 "$REPO_ROOT/units/cloudflare-warp-tmpfiles.conf" \
  "${STAGE_DIR}/usr/lib/tmpfiles.d/cloudflare-warp.conf"

echo "==> Writing extension-release metadata..."
mkdir -p "${STAGE_DIR}/usr/lib/extension-release.d"
cat > "${STAGE_DIR}/usr/lib/extension-release.d/extension-release.cloudflare-warp" <<EOF
ID=_any
ARCHITECTURE=${SYSEXT_ARCH}
SYSEXT_SCOPE=system
EXTENSION_RELOAD_MANAGER=1
EXTENSION_RESTART_UNITS=warp-svc.service
IMAGE_ID=cloudflare-warp
IMAGE_VERSION=${VERSION}
EOF

if [ -z "${SKIP_ABI_CHECK:-}" ]; then
  echo "==> Checking GLIBC symbol version ceiling (<= ${MAX_GLIBC}) for FSDK compatibility..."
  python3 - "$MAX_GLIBC" "$STAGE_DIR" <<'PY'
import os
import re
import subprocess
import sys

max_allowed = tuple(int(x) for x in sys.argv[1].split("."))
stage_dir = sys.argv[2]
glibc_re = re.compile(r"Name:\s*GLIBC_([0-9]+(?:\.[0-9]+)+)")
failures = []
highest = (0, 0)

for root, _, files in os.walk(stage_dir):
    for name in files:
        path = os.path.join(root, name)
        if os.path.islink(path):
            continue
        with open(path, "rb") as fh:
            if fh.read(4) != b"\x7fELF":
                continue
        out = subprocess.check_output(
            ["readelf", "--version-info", path],
            stderr=subprocess.DEVNULL,
            text=True,
        )
        for m in glibc_re.finditer(out):
            ver = tuple(int(x) for x in m.group(1).split("."))
            if ver > highest:
                highest = ver
            if ver > max_allowed:
                failures.append((path, m.group(1)))

if failures:
    for path, ver in failures:
        print(f"ERROR: {path} requires GLIBC_{ver} > {sys.argv[1]}", file=sys.stderr)
    sys.exit(1)

print(f"    Max GLIBC requirement: GLIBC_{'.'.join(str(x) for x in highest)} (<= {sys.argv[1]})")
PY

  if [ "$HOST_SYSEXT_ARCH" = "$SYSEXT_ARCH" ]; then
    echo "==> Verifying shared library resolution with ldd..."
    LD_CHECK_PATH="${STAGE_DIR}/usr/lib/${MULTIARCH}:${STAGE_DIR}/usr/lib/warp/lib"
    missing=0
    for bin in \
      "${STAGE_DIR}/usr/bin/warp-cli" \
      "${STAGE_DIR}/usr/bin/warp-svc" \
      "${STAGE_DIR}/usr/bin/warp-dex" \
      "${STAGE_DIR}/usr/bin/warp-diag" \
      "${STAGE_DIR}/usr/lib/warp/warp-taskbar" \
      "${STAGE_DIR}/usr/lib/warp/lib/"*.so
    do
      [ "$(basename "$bin")" = "libdartjni.so" ] && continue
      if out="$(LD_LIBRARY_PATH="$LD_CHECK_PATH" ldd "$bin" 2>&1 | grep "not found" || true)" && [ -n "$out" ]; then
        echo "ERROR: unresolved shared libraries in ${bin}:" >&2
        echo "$out" >&2
        missing=1
      fi
    done
    if [ "$missing" -ne 0 ]; then
      exit 1
    fi
    echo "    All required shared libraries resolved."
  else
    echo "==> Skipping host ldd check (host ${HOST_SYSEXT_ARCH} != target ${SYSEXT_ARCH})."
  fi
fi

ROOTFS_TAR="$OUT_DIR/cloudflare-warp-${VERSION}-${SYSEXT_ARCH}.rootfs.tar.zst"
tar --sort=name --mtime="@0" --owner=0 --group=0 --numeric-owner \
  -C "$STAGE_DIR" -cf - . | zstd -19 -T0 -f -o "$ROOTFS_TAR"

echo "Staged cloudflare-warp ${VERSION} (${SYSEXT_ARCH}) in ${STAGE_DIR}"
echo "Built ${ROOTFS_TAR}"
