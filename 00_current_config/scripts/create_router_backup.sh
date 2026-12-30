#!/bin/sh
set -eu

# Create a reproducible router backup bundle and store it in this project.
# Usage:
#   sh 00_current_config/scripts/create_router_backup.sh [router_alias] [output_dir]
# Example:
#   sh 00_current_config/scripts/create_router_backup.sh fm350-router 00_current_config/backups

ROUTER="${1:-fm350-router}"
OUT_DIR="${2:-00_current_config/backups}"
TS="$(date +%F_%H-%M-%S)"
TAG="router_backup_${TS}"

LOCAL_DIR="${OUT_DIR}/${TAG}"
REMOTE_DIR="/tmp/${TAG}"

mkdir -p "$LOCAL_DIR"

ssh "$ROUTER" "REMOTE_DIR='$REMOTE_DIR' TS='$TS' sh -s" <<'EOSSH'
set -eu

mkdir -p "$REMOTE_DIR"

# Canonical OpenWrt backup (if available)
if command -v sysupgrade >/dev/null 2>&1; then
  sysupgrade -b "$REMOTE_DIR/sysupgrade_${TS}.tar.gz" >/dev/null 2>&1 || true
fi

# Core reproducibility exports
uci export > "$REMOTE_DIR/uci_export_${TS}.txt" 2>&1 || true
opkg list-installed > "$REMOTE_DIR/opkg_list_${TS}.txt" 2>&1 || true
ubus call network.interface dump > "$REMOTE_DIR/network_interface_dump_${TS}.json" 2>&1 || true
ubus call system board > "$REMOTE_DIR/system_board_${TS}.json" 2>&1 || true

# Useful runtime snapshots
uname -a > "$REMOTE_DIR/uname_${TS}.txt" 2>&1 || true
ip link > "$REMOTE_DIR/ip_link_${TS}.txt" 2>&1 || true
ip addr > "$REMOTE_DIR/ip_addr_${TS}.txt" 2>&1 || true
logread | tail -500 > "$REMOTE_DIR/logread_tail_${TS}.log" 2>&1 || true

# Keep a copy of current ATC protocol script and checksum.
if [ -f /lib/netifd/proto/atc.sh ]; then
  cp /lib/netifd/proto/atc.sh "$REMOTE_DIR/atc.sh_${TS}" || true
  md5sum /lib/netifd/proto/atc.sh > "$REMOTE_DIR/atc.sh_${TS}.md5" 2>&1 || true
  ls -l /lib/netifd/proto/atc.sh > "$REMOTE_DIR/atc.sh_${TS}.mode" 2>&1 || true
fi

# Best-effort modem AT snapshot from the first responsive character device.
AT_PORT=""
if command -v socat >/dev/null 2>&1; then
  for port in /dev/ttyUSB*; do
    [ -c "$port" ] || continue
    tty_path="$(readlink -f "/sys/class/tty/${port##*/}/device" 2>/dev/null)"
    interface_path="${tty_path%/*}"
    subclass="$(cat "$interface_path/bInterfaceSubClass" 2>/dev/null)"
    protocol="$(cat "$interface_path/bInterfaceProtocol" 2>/dev/null)"
    [ "$subclass:$protocol" = "42:01" ] && continue
    if printf 'AT\r' | socat -T2 - "$port,raw,echo=0,crnl" 2>/dev/null | grep -q 'OK'; then
      AT_PORT="$port"
      break
    fi
  done
fi
if command -v gcom >/dev/null 2>&1 && [ -n "$AT_PORT" ]; then
  {
    echo "AT_PORT=$AT_PORT"
    echo "=== ATI ==="
    COMMAND='ATI' gcom -d "$AT_PORT" -s /etc/gcom/getrun_at.gcom | sed -E 's/(IMEI: )[0-9]+/\1REDACTED/'
    echo "=== AT+CGMR ==="
    COMMAND='AT+CGMR' gcom -d "$AT_PORT" -s /etc/gcom/getrun_at.gcom
    echo "=== AT+GTUSBMODE? ==="
    COMMAND='AT+GTUSBMODE?' gcom -d "$AT_PORT" -s /etc/gcom/getrun_at.gcom
    echo "=== AT+CGDCONT? ==="
    COMMAND='AT+CGDCONT?' gcom -d "$AT_PORT" -s /etc/gcom/getrun_at.gcom
    echo "=== AT+CGACT? ==="
    COMMAND='AT+CGACT?' gcom -d "$AT_PORT" -s /etc/gcom/getrun_at.gcom
  } > "$REMOTE_DIR/modem_snapshot_${TS}.log" 2>&1 || true
fi

# Checksums for all generated artifacts.
(
  cd "$REMOTE_DIR"
  sha256sum * > SHA256SUMS.txt 2>/dev/null || true
)
EOSSH

# Pull remote backup directory as one tar stream (no sftp/scp dependency).
ssh "$ROUTER" "tar -C '$REMOTE_DIR' -czf - ." > "$LOCAL_DIR/${TAG}.tar.gz"
tar -xzf "$LOCAL_DIR/${TAG}.tar.gz" -C "$LOCAL_DIR"

# Cleanup remote temp bundle directory.
ssh "$ROUTER" "rm -rf '$REMOTE_DIR'" || true

echo "Backup saved to: $LOCAL_DIR"
echo "Bundle: $LOCAL_DIR/${TAG}.tar.gz"
