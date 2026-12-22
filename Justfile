set shell := ["bash", "-euo", "pipefail", "-c"]

warp_version := `tr -d '[:space:]' < WARP_VERSION`

default:
    @just --list

# Check upstream Cloudflare APT repository for newer cloudflare-warp versions
check-upstream arch="x86-64":
    #!/usr/bin/env bash
    set -euo pipefail
    suite="$(tr -d '[:space:]' < DEBIAN_SUITE)"
    case "{{arch}}" in
      x86-64|x86_64|amd64) deb_arch="amd64" ;;
      arm64|aarch64) deb_arch="arm64" ;;
      *) echo "Unsupported arch: {{arch}}" >&2; exit 1 ;;
    esac
    upstream="$(curl -fsSL "https://pkg.cloudflareclient.com/dists/${suite}/main/binary-${deb_arch}/Packages" \
      | awk '$0 == "Package: cloudflare-warp" { in_pkg = 1; next } in_pkg && /^$/ { exit } in_pkg && /^Version: / { print substr($0, 10); exit }')"
    echo "Pinned:   {{warp_version}}"
    echo "Upstream: ${upstream} (${suite}/${deb_arch})"

# Download Cloudflare WARP and missing Debian runtime libs, patch, and stage sysext rootfs
stage arch="":
    TARGET_ARCH="{{arch}}" ./scripts/stage-warp.sh

# Pack staged rootfs into an erofs + dm-verity sysext DDI (.raw and .raw.zst)
package key="" cert="" arch="":
    TARGET_ARCH="{{arch}}" VERITY_SIGNING_KEY="{{key}}" VERITY_SIGNING_CERT="{{cert}}" ./scripts/pack-sysext.sh

# Verify a built .raw sysext image
verify raw cert="":
    ./scripts/verify-sysext.sh "{{raw}}" "{{cert}}"

# Stage and pack for the current (or specified) architecture
build-all key="" cert="" arch="":
    TARGET_ARCH="{{arch}}" ./scripts/stage-warp.sh
    TARGET_ARCH="{{arch}}" VERITY_SIGNING_KEY="{{key}}" VERITY_SIGNING_CERT="{{cert}}" ./scripts/pack-sysext.sh

# Lint shell scripts
lint:
    bash -n scripts/*.sh
    if command -v shellcheck >/dev/null 2>&1; then shellcheck scripts/*.sh; fi

# Run an ephemeral dm-verity packaging smoke test with a mock cloudflare-warp sysext rootfs
test-repart:
    #!/usr/bin/env bash
    set -euo pipefail
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    mkdir -p \
      "$tmp/stage/usr/bin" \
      "$tmp/stage/usr/lib/warp/lib" \
      "$tmp/stage/usr/lib/x86_64-linux-gnu" \
      "$tmp/stage/usr/lib/systemd/system" \
      "$tmp/stage/usr/lib/systemd/user" \
      "$tmp/stage/usr/lib/systemd/system-preset" \
      "$tmp/stage/usr/lib/systemd/user-preset" \
      "$tmp/stage/usr/lib/tmpfiles.d" \
      "$tmp/stage/usr/lib/extension-release.d" \
      "$tmp/stage/usr/share/dbus-1/services" \
      "$tmp/stage/usr/share/applications"

    for f in warp-cli warp-svc warp-dex warp-diag warp-taskbar; do
      printf '#!/bin/sh\n' > "$tmp/stage/usr/bin/$f"
      chmod 0755 "$tmp/stage/usr/bin/$f"
    done
    printf '#!/bin/sh\n' > "$tmp/stage/usr/lib/warp/warp-taskbar"
    chmod 0755 "$tmp/stage/usr/lib/warp/warp-taskbar"

    for lib in \
      libpcap.so.0.8 \
      libayatana-appindicator3.so.1 \
      libayatana-indicator3.so.7 \
      libayatana-ido3-0.4.so.0 \
      libdbusmenu-glib.so.4 \
      libdbusmenu-gtk3.so.4
    do
      touch "$tmp/stage/usr/lib/x86_64-linux-gnu/$lib"
    done

    cat > "$tmp/stage/usr/lib/systemd/system/warp-svc.service" <<'EOF'
    [Unit]
    Description=Cloudflare Zero Trust Client Daemon
    [Service]
    ExecStart=/usr/bin/warp-svc
    CapabilityBoundingSet=CAP_NET_ADMIN CAP_DAC_READ_SEARCH
    AmbientCapabilities=CAP_NET_ADMIN CAP_DAC_READ_SEARCH
    EOF

    cat > "$tmp/stage/usr/lib/systemd/user/warp-taskbar.service" <<'EOF'
    [Unit]
    Description=Cloudflare Zero Trust Client Taskbar
    [Service]
    ExecStart=/usr/bin/warp-taskbar
    EOF

    cat > "$tmp/stage/usr/share/dbus-1/services/com.cloudflare.WarpTaskbar.service" <<'EOF'
    [D-BUS Service]
    Name=com.cloudflare.WarpTaskbar
    Exec=/usr/bin/warp-taskbar
    SystemdService=warp-taskbar.service
    EOF

    cat > "$tmp/stage/usr/share/applications/com.cloudflare.warp.desktop" <<'EOF'
    [Desktop Entry]
    Exec=/usr/bin/warp-cli --accept-tos registration token %u
    EOF

    cat > "$tmp/stage/usr/share/applications/com.cloudflare.WarpTaskbar.desktop" <<'EOF'
    [Desktop Entry]
    Exec=/usr/bin/warp-taskbar
    EOF

    cp units/80-cloudflare-warp.preset "$tmp/stage/usr/lib/systemd/system-preset/80-cloudflare-warp.preset"
    cp units/80-cloudflare-warp-user.preset "$tmp/stage/usr/lib/systemd/user-preset/80-cloudflare-warp.preset"
    cp units/cloudflare-warp-tmpfiles.conf "$tmp/stage/usr/lib/tmpfiles.d/cloudflare-warp.conf"

    printf 'ID=_any\nARCHITECTURE=x86-64\nSYSEXT_SCOPE=system\nEXTENSION_RELOAD_MANAGER=1\nEXTENSION_RESTART_UNITS=warp-svc.service\nIMAGE_ID=cloudflare-warp\nIMAGE_VERSION=0.0.0\n' \
      > "$tmp/stage/usr/lib/extension-release.d/extension-release.cloudflare-warp"

    openssl req -x509 -newkey rsa:2048 -sha256 -days 1 -nodes \
      -subj '/CN=Test Verity' -keyout "$tmp/test.key" -out "$tmp/test.crt" 2>/dev/null

    STAGE_DIR="$tmp/stage" OUT_DIR="$tmp/out" OUT_RAW="$tmp/out/cloudflare-warp-0.0.0-x86-64.raw" \
      WARP_VERSION=0.0.0 TARGET_ARCH=x86-64 \
      VERITY_SIGNING_KEY="$tmp/test.key" VERITY_SIGNING_CERT="$tmp/test.crt" \
      ./scripts/pack-sysext.sh
    ./scripts/verify-sysext.sh "$tmp/out/cloudflare-warp-0.0.0-x86-64.raw" "$tmp/test.crt"
