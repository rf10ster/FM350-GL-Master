#!/bin/sh
set -eu

# Controlled ATC loop breaker for OpenWrt netifd ATC retry storms.
# Usage:
#   sh atc_loop_breaker.sh disable   # stop ATC auto-retry loop
#   sh atc_loop_breaker.sh enable    # re-enable ATC autostart and trigger ifup
#   sh atc_loop_breaker.sh status    # print current UCI/ubus state

ACTION="${1:-status}"
AT_DEVICE="$(uci -q get network.wan_fm350_atc.device || true)"
AT_WAIT_SECONDS="${AT_WAIT_SECONDS:-30}"

wait_for_at_device() {
  local elapsed=0

  [ -n "$AT_DEVICE" ] || return 1
  while [ "$elapsed" -lt "$AT_WAIT_SECONDS" ]; do
    if [ -c "$AT_DEVICE" ]; then
      return 0
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done
  echo "[ATC] AT device is not a character device: $AT_DEVICE" >&2
  return 1
}

show_status() {
  echo "[ATC] UCI"
  uci show network.wan_fm350_atc | grep -E "proto|device|apn|pdptype|auto" || true
  echo
  echo "[ATC] UBUS"
  ubus call network.interface.wan_fm350_atc status 2>/dev/null || true
}

case "$ACTION" in
  disable)
    echo "[ATC] Disable autostart loop"
    uci set network.wan_fm350_atc.auto='0'
    uci commit network
    ifdown wan_fm350_atc 2>/dev/null || true
    show_status
    ;;
  enable)
    echo "[ATC] Enable autostart loop"
    if [ -x /usr/bin/prepare_atc_dynamic.sh ]; then
      APN="$(uci -q get network.wan_fm350_atc.apn || echo internet)" \
        AT_WAIT_SECONDS="$AT_WAIT_SECONDS" /usr/bin/prepare_atc_dynamic.sh || exit 1
      AT_DEVICE="$(uci -q get network.wan_fm350_atc.device || true)"
    elif ! wait_for_at_device; then
      echo "[ATC] Refusing to start before USB enumeration is ready" >&2
      exit 1
    fi
    # Remove explicit auto=0 override and return to default autostart behavior.
    uci -q delete network.wan_fm350_atc.auto || true
    uci commit network
    ifup wan_fm350_atc || true
    sleep 10
    show_status
    ;;
  status)
    show_status
    ;;
  *)
    echo "Usage: sh atc_loop_breaker.sh {disable|enable|status}" >&2
    exit 2
    ;;
esac
