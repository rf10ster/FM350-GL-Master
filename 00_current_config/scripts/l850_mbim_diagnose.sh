#!/bin/sh
set -u

DEVICE="${1:-/dev/cdc-wdm0}"
LOG_FILE="${2:-/tmp/l850-mbim-diagnose.log}"
TIMEOUT_SECONDS="${MBIM_STEP_TIMEOUT:-20}"
TIMEOUT_BIN="$(command -v timeout 2>/dev/null || true)"

fail=0
: > "$LOG_FILE"

log() {
    printf '%s\n' "$*" | tee -a "$LOG_FILE"
}

require_device() {
    [ -c "$DEVICE" ] || {
        log "ERROR: MBIM control device is missing or not a character device: $DEVICE"
        return 1
    }
}

require_timeout() {
    [ -n "$TIMEOUT_BIN" ] || {
        log "ERROR: timeout utility is required for bounded MBIM probes"
        return 1
    }
}

run_step() {
    name="$1"
    command="$2"
    output=""
    log "=== $name ==="
    log "command=$command"
    output="$("$TIMEOUT_BIN" "$TIMEOUT_SECONDS" sh -c "$command" 2>&1)"
    rc=$?
    printf '%s\n' "$output" | tee -a "$LOG_FILE"
    log "rc=$rc"
    [ "$rc" -eq 0 ] || fail=1
}

require_device || exit 1
require_timeout || exit 1

for path in /sys/bus/usb/devices/*; do
    [ -r "$path/idVendor" ] || continue
    [ "$(cat "$path/idVendor")" = 413c ] || continue
    product="$(cat "$path/idProduct" 2>/dev/null || true)"
    [ "$product" = 81d9 ] || continue
    log "device=$path vid:pid=413c:$product product=$(cat "$path/product" 2>/dev/null || true)"
done

log "control=$DEVICE timeout=${TIMEOUT_SECONDS}s"
run_step caps "umbim -n -d '$DEVICE' caps"
run_step pinstate "umbim -n -d '$DEVICE' pinstate"
run_step subscriber "umbim -n -d '$DEVICE' subscriber"
run_step registration "umbim -n -d '$DEVICE' registration"

if [ "$fail" -ne 0 ]; then
    log "RESULT=FAIL: inspect the first non-zero step and its timeout/error"
    exit 1
fi

log "RESULT=PASS: MBIM control, SIM/subscriber, and registration probes completed"
exit 0
