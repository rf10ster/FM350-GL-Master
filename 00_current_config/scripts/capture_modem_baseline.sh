#!/bin/sh
set -eu

ROUTER="${1:-fm350-router}"

ssh "$ROUTER" 'sh -s' <<'EOSSH'
set -u

is_safe_at_candidate() {
  port="$1"
  tty_path="$(readlink -f "/sys/class/tty/${port##*/}/device" 2>/dev/null)"
  interface_path="${tty_path%/*}"
  subclass="$(cat "$interface_path/bInterfaceSubClass" 2>/dev/null)"
  protocol="$(cat "$interface_path/bInterfaceProtocol" 2>/dev/null)"
  [ "$subclass:$protocol" != "42:01" ]
}

detect_at_port() {
  command -v socat >/dev/null 2>&1 || return 1
  for port in /dev/ttyUSB* /dev/ttyACM*; do
    [ -c "$port" ] || continue
    is_safe_at_candidate "$port" || continue
    if printf 'AT\r' | socat -T2 - "$port,raw,echo=0,crnl" 2>/dev/null | grep -q OK; then
      printf '%s\n' "$port"
      return 0
    fi
  done
  return 1
}

echo "=== SYSTEM ==="
date
uptime
ubus call system board

echo "=== USB DEVICES ==="
echo "=== USB RECOVERY STATE ==="
usb_state="absent"
for device in /sys/bus/usb/devices/*; do
  [ -r "$device/idVendor" ] || continue
  vendor="$(cat "$device/idVendor")"
  [ "$vendor" = 0e8d ] || [ "$vendor" = 2cb7 ] || continue
  product="$(cat "$device/idProduct")"
  case "$vendor:$product" in
    0e8d:2000) usb_state="preloader" ;;
    0e8d:7126|0e8d:7127) usb_state="normal" ;;
  esac
  printf '%s vid:pid=%s:%s product=%s speed=%s\n' \
    "${device##*/}" "$vendor" "$product" \
    "$(cat "$device/product" 2>/dev/null)" "$(cat "$device/speed" 2>/dev/null)"
done
echo "USB_STATE=$usb_state"

echo "=== USB INTERFACES ==="
for interface in /sys/bus/usb/devices/*:*.*; do
  [ -r "$interface/bInterfaceClass" ] || continue
  parent="${interface%:*.*}"
  vendor="$(cat "$parent/idVendor" 2>/dev/null)"
  [ "$vendor" = 0e8d ] || [ "$vendor" = 2cb7 ] || continue
  driver_path="$(readlink -f "$interface/driver" 2>/dev/null || true)"
  driver="${driver_path##*/}"
  [ -n "$driver" ] || driver="unbound"
  printf '%s class=%s subclass=%s protocol=%s driver=%s\n' \
    "${interface##*/}" "$(cat "$interface/bInterfaceClass")" \
    "$(cat "$interface/bInterfaceSubClass")" \
    "$(cat "$interface/bInterfaceProtocol")" "$driver"
done

echo "=== CONTROL AND NETWORK DEVICES ==="
ls -l /dev/ttyUSB* /dev/ttyACM* /dev/cdc-wdm* 2>/dev/null || true
ip link show

echo "=== MODEM IDENTITY ==="
if at_port="$(detect_at_port)"; then
  echo "AT_PORT=$at_port"
  for command in ATI 'AT+CGMM' 'AT+CGMR' 'AT+GTUSBMODE?' 'AT+GTUSBMODE=?' \
    'AT+CPIN?' 'AT+CEREG?' 'AT+C5GREG?' 'AT+CGDCONT?' 'AT+CGACT?'; do
    echo "--- $command ---"
    COMMAND="$command" gcom -d "$at_port" -s /etc/gcom/getrun_at.gcom 2>&1 |
      sed -E 's/(IMEI: )[0-9]+/\1REDACTED/'
  done
else
  echo "AT_PORT=not-found"
fi
EOSSH
