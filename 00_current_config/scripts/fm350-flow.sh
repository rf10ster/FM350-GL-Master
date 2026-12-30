#!/bin/sh
set -eu

# Mutually exclusive cellular modem flow controller.
# This script never changes USB composition and never flashes firmware.

FLOW_STATE_DIR="${FLOW_STATE_DIR:-/tmp/fm350-flow}"
LOCK_DIR="$FLOW_STATE_DIR/lock"
STATE_FILE="$FLOW_STATE_DIR/state"
DEVICE_FILE="$FLOW_STATE_DIR/atc_device"
ATTEMPT_DIR="$FLOW_STATE_DIR/attempts"
APN="${FM350_APN:-internet}"
PDP_TYPE="${FM350_PDP_TYPE:-IPV4V6}"
OBSERVER_PID=""

mkdir -p "$FLOW_STATE_DIR" "$ATTEMPT_DIR"

usage() {
    echo "Usage: $0 {status|preflight|snapshot|select|connect|disconnect|rollback} [ATC_DHCP|ATC_DHCP2|ATC_DHCP3|L850_MBIM|FOXCONN_T77W968_MBIM|FOXCONN_T77W968_QMI|MBIM|QMI|OFFICIAL_FW_COMPOSITION] [apn] [pdp_type] [--keep-after-run|--defer-dhcp|--no-observer]" >&2
    exit 2
}

set_state() {
    printf '%s\n' "$1" > "$STATE_FILE"
    if command -v logger >/dev/null 2>&1; then
        logger -t fm350-flow "attempt=${ATTEMPT_ID:-none} state=$1" ||
            echo "fm350-flow: failed to publish state=$1 to syslog" >&2
    fi
}

start_attempt() {
    ATTEMPT_ID="$(date +%Y%m%d-%H%M%S)"
    ATTEMPT_PATH="$ATTEMPT_DIR/$ATTEMPT_ID"
    mkdir -p "$ATTEMPT_PATH"
    printf '%s\n' "$1" > "$ATTEMPT_PATH/flow"
    date > "$ATTEMPT_PATH/start"
}

capture_attempt() {
    [ -n "${ATTEMPT_PATH:-}" ] || return 0
    {
        echo '=== UCI ==='
        uci show network.wan_fm350_atc 2>/dev/null || true
        uci show network.wan_modem 2>/dev/null || true
        uci show network.wan_foxconn_mbim 2>/dev/null || true
        uci show network.wan_foxconn_qmi 2>/dev/null || true
        echo '=== INTERFACES ==='
        ubus call network.interface.wan_fm350_atc status 2>/dev/null || true
        ubus call network.interface.wan_modem status 2>/dev/null || true
        ubus call network.interface.wan_fm350_mbim status 2>/dev/null || true
        ubus call network.interface.wan_foxconn_mbim status 2>/dev/null || true
        ubus call network.interface.wan_foxconn_qmi status 2>/dev/null || true
        ubus call network.interface.wan_foxconn_qmi_4 status 2>/dev/null || true
        echo '=== IP ==='
        ip -4 addr 2>/dev/null || true
        ip route 2>/dev/null || true
        echo '=== COMPOSITION ==='
        composition
        echo '=== LOGS ==='
        logread | tail -120 2>/dev/null || true
    } > "$ATTEMPT_PATH/evidence.txt"
    date > "$ATTEMPT_PATH/end"
}

get_state() {
    [ -r "$STATE_FILE" ] && cat "$STATE_FILE" || echo idle
}

lock() {
    mkdir "$LOCK_DIR" 2>/dev/null || {
        echo "fm350-flow: another operation is active" >&2
        exit 1
    }
    trap 'stop_passive_observer; rmdir "$LOCK_DIR" 2>/dev/null || true' EXIT INT TERM
}

stop_passive_observer() {
    [ -n "$OBSERVER_PID" ] || return 0
    kill "$OBSERVER_PID" 2>/dev/null || true
    wait "$OBSERVER_PID" 2>/dev/null || true
    OBSERVER_PID=""
}

start_passive_observer() {
    [ -n "${ATTEMPT_PATH:-}" ] || return 0
    (
        while :; do
            {
                printf '=== OBSERVER %s ===\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')"
                echo '--- USB ---'
                for device in /sys/bus/usb/devices/*; do
                    [ -r "$device/idVendor" ] || continue
                    vendor="$(cat "$device/idVendor")"
                    product="$(cat "$device/idProduct" 2>/dev/null || true)"
                    [ "$vendor" = 0e8d ] ||
                        { [ "$vendor" = 413c ] && [ "$product" = 81d7 ]; } || continue
                    printf '%s vid=%s pid=%s product=%s speed=%s\n' \
                        "${device##*/}" "$vendor" "$product" \
                        "$(cat "$device/product" 2>/dev/null || true)" \
                        "$(cat "$device/speed" 2>/dev/null || true)"
                    if [ "$vendor:$product" = 413c:81d7 ]; then
                        printf '  configuration=%s\n' \
                            "$(cat "$device/bConfigurationValue" 2>/dev/null || true)"
                    fi
                done
                echo '--- TTY ---'
                ls -l /dev/ttyUSB* /dev/ttyACM* 2>/dev/null || true
                echo '--- NET ---'
                ip link show eth2 2>/dev/null || true
                ip -4 addr show dev eth2 2>/dev/null || true
                ip link show wwan0 2>/dev/null || true
                ip -4 addr show dev wwan0 2>/dev/null || true
                ubus call network.interface.wan_foxconn_qmi status 2>/dev/null || true
                ip route 2>/dev/null || true
                echo '--- KERNEL ---'
                dmesg | tail -40 2>/dev/null || true
            } >> "$ATTEMPT_PATH/observer.log"
            sleep 2
        done
    ) &
    OBSERVER_PID="$!"
    printf '%s\n' "$OBSERVER_PID" > "$ATTEMPT_PATH/observer.pid"
}

disable_interface() {
    interface="$1"
    uci -q get "network.$interface.proto" >/dev/null 2>&1 || return 0
    uci set "network.$interface.auto=0"
    ifdown "$interface" 2>/dev/null || true
}

disable_all() {
    disable_interface wan_fm350_atc
    disable_interface wan_modem
    disable_interface wan_fm350_mbim
    disable_interface wan_foxconn_mbim
    disable_interface wan_foxconn_qmi
    disable_interface wan_fm350_qmi
    disable_interface wan_fm350_mm
    uci commit network
}

composition() {
    for device in /sys/bus/usb/devices/*; do
        [ -r "$device/idVendor" ] || continue
        vendor="$(cat "$device/idVendor")"
        [ "$vendor" = 0e8d ] || [ "$vendor" = 413c ] || continue
        printf 'USB %s:%s config=%s product=%s speed=%s\n' \
            "$vendor" "$(cat "$device/idProduct")" \
            "$(cat "$device/bConfigurationValue" 2>/dev/null || true)" \
            "$(cat "$device/product" 2>/dev/null)" \
            "$(cat "$device/speed" 2>/dev/null)"
    done
    for interface in /sys/bus/usb/devices/*:*.*; do
        [ -r "$interface/bInterfaceClass" ] || continue
        parent="${interface%:*.*}"
        [ -r "$parent/idVendor" ] || continue
        vendor="$(cat "$parent/idVendor")"
        [ "$vendor" = 0e8d ] || [ "$vendor" = 413c ] || continue
        driver_path="$(readlink -f "$interface/driver" 2>/dev/null || true)"
        driver="${driver_path##*/}"
        [ -n "$driver" ] || driver=unbound
        printf 'USB_IFACE %s class=%s subclass=%s protocol=%s driver=%s\n' \
            "${interface##*/}" "$(cat "$interface/bInterfaceClass")" \
            "$(cat "$interface/bInterfaceSubClass")" \
            "$(cat "$interface/bInterfaceProtocol")" "$driver"
    done
    ls -l /dev/cdc-wdm* 2>/dev/null || true
    ip link show eth2 2>/dev/null || true
    ip link show | grep -E 'wwan[0-9]*:' || true
}

require_no_competing_owner() {
    if pidof ModemManager >/dev/null 2>&1; then
        echo "ModemManager is running; stop it before selecting a modem flow" >&2
        return 1
    fi
    if ps w | grep -E '[u]qmi|[q]micli|[u]mbim' >/dev/null 2>&1; then
        echo "A standalone QMI/MBIM client is active; stop it before selecting a modem flow" >&2
        return 1
    fi
}

require_normal_composition() {
    for device in /sys/bus/usb/devices/*; do
        [ -r "$device/idVendor" ] || continue
        [ "$(cat "$device/idVendor")" = 0e8d ] || continue
        product="$(cat "$device/idProduct" 2>/dev/null || true)"
        [ "$product" = 7126 ] || [ "$product" = 7127 ] || continue
        return 0
    done
    echo "FM350 normal USB composition is not present (preloader or absent)" >&2
    return 1
}

is_safe_at_port() {
    port="$1"
    tty_path="$(readlink -f "/sys/class/tty/${port##*/}/device" 2>/dev/null || true)"
    interface_path="${tty_path%/*}"
    subclass="$(cat "$interface_path/bInterfaceSubClass" 2>/dev/null || true)"
    protocol="$(cat "$interface_path/bInterfaceProtocol" 2>/dev/null || true)"
    [ "$subclass:$protocol" != "42:01" ]
}

probe_fm350_at_port() {
    port="$1"
    [ -c "$port" ] || return 1
    is_safe_at_port "$port" || return 1
    COMMAND=ATI gcom -d "$port" -s /etc/gcom/getrun_at.gcom 2>/dev/null |
        grep -q 'FM350-GL'
}

wait_for_atc_ready() {
    attempts=0
    stable=0
    ready_port=""
    while [ "$attempts" -lt 120 ]; do
        if [ -n "$ready_port" ]; then
            if require_normal_composition && [ -c "$ready_port" ] && is_safe_at_port "$ready_port"; then
                stable=$((stable + 1))
                if [ "$stable" -ge 60 ] &&
                    COMMAND=ATI gcom -d "$ready_port" -s /etc/gcom/getrun_at.gcom 2>/dev/null |
                        grep -q 'FM350-GL'; then
                    echo "$ready_port"
                    return 0
                fi
            else
                ready_port=""
                stable=0
            fi
        else
            if require_normal_composition; then
                previous_device=""
                [ -r "$DEVICE_FILE" ] && previous_device="$(cat "$DEVICE_FILE")"
                if [ -n "$previous_device" ] && [ "$previous_device" != /dev/ttyUSB1 ] &&
                    probe_fm350_at_port "$previous_device"; then
                    ready_port="$previous_device"
                    stable=1
                else
                    for port in /dev/ttyUSB6 /dev/ttyUSB5 /dev/ttyUSB4 /dev/ttyUSB3 \
                        /dev/ttyUSB2 /dev/ttyUSB0 /dev/ttyUSB1 /dev/ttyACM0; do
                        [ "$port" = "$previous_device" ] && continue
                        if probe_fm350_at_port "$port"; then
                            ready_port="$port"
                            stable=1
                            break
                        fi
                    done
                fi
            fi
        fi
        sleep 1
        attempts=$((attempts + 1))
    done
    echo "No FM350 AT port remained stable for 60 seconds within 120 seconds" >&2
    return 1
}

status() {
    echo "flow=$(get_state)"
    [ -r "$DEVICE_FILE" ] && echo "ATC_DHCP_device=$(cat "$DEVICE_FILE")"
    echo "ATC_DHCP:"; ubus call network.interface.wan_fm350_atc status 2>/dev/null || true
    echo "RNDIS_DHCP:"; ubus call network.interface.wan_modem status 2>/dev/null || true
    echo "L850_MBIM:"; ubus call network.interface.wan_fm350_mbim status 2>/dev/null || true
    echo "FOXCONN_T77W968_MBIM:"; ubus call network.interface.wan_foxconn_mbim status 2>/dev/null || true
    echo "FOXCONN_T77W968_QMI:"; ubus call network.interface.wan_foxconn_qmi status 2>/dev/null || true
    echo "FOXCONN_T77W968_QMI_DHCP:"; ubus call network.interface.wan_foxconn_qmi_4 status 2>/dev/null || true
    echo "composition:"; composition
}

preflight() {
    echo "flow=$(get_state)"
    echo "board:"; ubus call system board 2>/dev/null || true
    echo "composition:"; composition
    echo "owners:"; ps w | grep -E '[m]odemmanager|[u]mbim|[u]qmi|[q]micli|[g]com|[s]ocat' || true
}

snapshot() {
    start_attempt snapshot
    capture_attempt
    echo "snapshot=$ATTEMPT_PATH"
}

require_composition() {
    flow="$1"
    case "$flow" in
        MBIM)
            [ -e /dev/cdc-wdm0 ] || { echo "MBIM unavailable: /dev/cdc-wdm0 missing" >&2; return 1; }
            grep -Rqs cdc_mbim /sys/bus/usb/devices/*/driver 2>/dev/null || {
                echo "MBIM unavailable: cdc_mbim driver not bound" >&2
                return 1
            }
            ;;
        QMI)
            command -v uqmi >/dev/null 2>&1 || { echo "QMI unavailable: uqmi missing" >&2; return 1; }
            [ -e /dev/cdc-wdm0 ] || { echo "QMI unavailable: /dev/cdc-wdm0 missing" >&2; return 1; }
            grep -Rqs qmi_wwan /sys/bus/usb/devices/*/driver 2>/dev/null || {
                echo "QMI unavailable: qmi_wwan driver not bound" >&2
                return 1
            }
            ;;
        OFFICIAL_FW_COMPOSITION)
            echo "OFFICIAL_FW_COMPOSITION is host-gated; use Lenovo Ubuntu tool detection-only" >&2
            return 1
            ;;
    esac
}

wait_for_eth2() {
    attempts=0
    while [ "$attempts" -lt 120 ]; do
        if ip link show eth2 >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
        attempts=$((attempts + 1))
    done
    echo "RNDIS eth2 did not appear within 120 seconds" >&2
    return 1
}

require_l850_mbim() {
    for device in /sys/bus/usb/devices/*; do
        [ -r "$device/idVendor" ] || continue
        [ "$(cat "$device/idVendor")" = 413c ] || continue
        [ "$(cat "$device/idProduct" 2>/dev/null || true)" = 81d9 ] || continue
        [ -e /dev/cdc-wdm0 ] || { echo "L850_MBIM unavailable: /dev/cdc-wdm0 missing" >&2; return 1; }
        grep -Rqs cdc_mbim /sys/bus/usb/devices/*/driver 2>/dev/null || {
            echo "L850_MBIM unavailable: cdc_mbim driver not bound" >&2
            return 1
        }
        ip link show wwan0 >/dev/null 2>&1 || {
            echo "L850_MBIM unavailable: wwan0 missing" >&2
            return 1
        }
        return 0
    done
    echo "L850_MBIM unavailable: Dell/Fibocom L850 413c:81d9 not present" >&2
    return 1
}

require_foxconn_t77w968_mbim() {
    modem_device=""
    for device in /sys/bus/usb/devices/*; do
        [ -r "$device/idVendor" ] || continue
        [ "$(cat "$device/idVendor")" = 413c ] || continue
        [ "$(cat "$device/idProduct" 2>/dev/null || true)" = 81d7 ] || continue
        modem_device="$device"
        break
    done
    [ -n "$modem_device" ] || {
        echo "FOXCONN_T77W968_MBIM unavailable: Dell DW5821e/Foxconn T77W968 413c:81d7 not present" >&2
        return 1
    }
    [ -c /dev/cdc-wdm0 ] || {
        echo "FOXCONN_T77W968_MBIM unavailable: /dev/cdc-wdm0 missing" >&2
        return 1
    }
    mbim_bound=false
    for interface in "$modem_device":*; do
        [ -r "$interface/bInterfaceClass" ] || continue
        driver_path="$(readlink -f "$interface/driver" 2>/dev/null || true)"
        [ "${driver_path##*/}" = cdc_mbim ] && mbim_bound=true
    done
    [ "$mbim_bound" = true ] || {
        echo "FOXCONN_T77W968_MBIM unavailable: cdc_mbim is not bound to 413c:81d7" >&2
        return 1
    }
    ip link show wwan0 >/dev/null 2>&1 || {
        echo "FOXCONN_T77W968_MBIM unavailable: wwan0 missing" >&2
        return 1
    }
}

require_foxconn_t77w968_qmi() {
    modem_device=""
    for device in /sys/bus/usb/devices/*; do
        [ -r "$device/idVendor" ] || continue
        [ "$(cat "$device/idVendor")" = 413c ] || continue
        [ "$(cat "$device/idProduct" 2>/dev/null || true)" = 81d7 ] || continue
        modem_device="$device"
        break
    done
    [ -n "$modem_device" ] || {
        echo "FOXCONN_T77W968_QMI unavailable: Dell DW5821e/Foxconn T77W968 413c:81d7 not present" >&2
        return 1
    }
    [ "$(cat "$modem_device/bConfigurationValue" 2>/dev/null || true)" = 1 ] || {
        echo "FOXCONN_T77W968_QMI requires USB configuration 1; select it manually first" >&2
        return 1
    }
    [ -c /dev/cdc-wdm0 ] || {
        echo "FOXCONN_T77W968_QMI unavailable: /dev/cdc-wdm0 missing" >&2
        return 1
    }
    qmi_bound=false
    for interface in "$modem_device":*; do
        [ -r "$interface/bInterfaceClass" ] || continue
        driver_path="$(readlink -f "$interface/driver" 2>/dev/null || true)"
        [ "${driver_path##*/}" = qmi_wwan ] && qmi_bound=true
    done
    [ "$qmi_bound" = true ] || {
        echo "FOXCONN_T77W968_QMI unavailable: qmi_wwan is not bound to 413c:81d7" >&2
        return 1
    }
    ip link show wwan0 >/dev/null 2>&1 || {
        echo "FOXCONN_T77W968_QMI unavailable: wwan0 missing" >&2
        return 1
    }
}

wait_for_foxconn_qmi_down() {
    timeout="${FOXCONN_QMI_STOP_TIMEOUT:-30}"
    case "$timeout" in
        ''|*[!0-9]*)
            echo "FOXCONN_QMI_STOP_TIMEOUT must be a positive integer" >&2
            return 1
            ;;
    esac
    [ "$timeout" -ge 3 ] || {
        echo "FOXCONN_QMI_STOP_TIMEOUT must be at least 3 seconds" >&2
        return 1
    }
    elapsed=0
    stable=0
    while [ "$elapsed" -lt "$timeout" ]; do
        parent_status="$(ubus call network.interface.wan_foxconn_qmi status 2>/dev/null || true)"
        child_status="$(ubus call network.interface.wan_foxconn_qmi_4 status 2>/dev/null || true)"
        if ! printf '%s\n' "$parent_status" |
                grep -Eq '"up":[[:space:]]*true|"pending":[[:space:]]*true' &&
            ! printf '%s\n' "$child_status" |
                grep -Eq '"up":[[:space:]]*true|"pending":[[:space:]]*true' &&
            ! ip -4 addr show dev wwan0 2>/dev/null | grep -q 'inet '; then
            stable=$((stable + 1))
            [ "$stable" -ge 3 ] && return 0
        else
            stable=0
        fi
        sleep 1
        elapsed=$((elapsed + 1))
    done
    echo "FOXCONN_T77W968_QMI did not settle down within ${timeout}s" >&2
    return 1
}

wait_for_foxconn_qmi_data() {
    timeout="${FOXCONN_QMI_TIMEOUT:-180}"
    case "$timeout" in
        ''|*[!0-9]*)
            echo "FOXCONN_QMI_TIMEOUT must be a positive integer" >&2
            return 1
            ;;
    esac
    [ "$timeout" -ge 7 ] || {
        echo "FOXCONN_QMI_TIMEOUT must be at least 7 seconds" >&2
        return 1
    }
    elapsed=0
    stable=0
    while [ "$elapsed" -lt "$timeout" ]; do
        parent_status="$(ubus call network.interface.wan_foxconn_qmi status 2>/dev/null || true)"
        child_status="$(ubus call network.interface.wan_foxconn_qmi_4 status 2>/dev/null || true)"
        if printf '%s\n' "$parent_status" |
                grep -Eq '"up":[[:space:]]*true' &&
            printf '%s\n' "$parent_status" |
                grep -Eq '"pending":[[:space:]]*false' &&
            printf '%s\n' "$child_status" |
                grep -Eq '"up":[[:space:]]*true' &&
            printf '%s\n' "$child_status" |
                grep -Eq '"pending":[[:space:]]*false' &&
            printf '%s\n' "$child_status" |
                grep -Eq '"proto":[[:space:]]*"dhcp"' &&
            ip -4 addr show dev wwan0 2>/dev/null | grep -q 'inet '; then
            stable=$((stable + 1))
            # Require consecutive ready snapshots so a transient up event is not accepted.
            [ "$stable" -ge 4 ] && return 0
        else
            stable=0
        fi
        sleep 2
        elapsed=$((elapsed + 2))
    done
    echo "FOXCONN_T77W968_QMI did not reach stable DHCP/IPv4 state within ${timeout}s" >&2
    return 1
}

wait_for_mbim_wwan() {
    attempts=0
    while [ "$attempts" -lt 60 ]; do
        if ip -4 addr show dev wwan0 2>/dev/null | grep -q 'inet ' &&
            ip route show dev wwan0 2>/dev/null | grep -q '^default ' &&
            ping -I wwan0 -c 1 -W 2 8.8.8.8 >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
        attempts=$((attempts + 1))
    done
    return 1
}

activate_pdp() {
    port="$1"
    apn="$2"
    pdp_type="$3"
    COMMAND="AT+CGDCONT=1,\"$pdp_type\",\"$apn\"" \
        gcom -d "$port" -s /etc/gcom/getrun_at.gcom 2>/dev/null | grep -q 'OK' || {
        echo "PDP context configuration failed on $port" >&2
        return 1
    }
    COMMAND='AT+CGACT=1,1' \
        gcom -d "$port" -s /etc/gcom/getrun_at.gcom 2>/dev/null | grep -q 'OK' || {
        echo "PDP activation failed on $port" >&2
        return 1
    }
}

wait_for_atc_dhcp() {
    attempts=0
    while [ "$attempts" -lt 60 ]; do
        if ip -4 addr show dev eth2 2>/dev/null | grep -q 'inet ' \
            && ip route | grep -q '^default ' \
            && ping -c 1 -W 2 8.8.8.8 >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
        attempts=$((attempts + 1))
    done
    return 1
}

select_flow() {
    flow="$1"
    case "$flow" in
        ATC_DHCP|ATC_DHCP2|ATC_DHCP3|L850_MBIM|FOXCONN_T77W968_MBIM|FOXCONN_T77W968_QMI|MBIM|QMI|OFFICIAL_FW_COMPOSITION) : ;;
        *) echo "Unknown flow: $flow" >&2; exit 2 ;;
    esac
    lock
    start_attempt "$flow"
    set_state preflight
    require_no_competing_owner || { set_state failed; capture_attempt; exit 1; }
    disable_all
    case "$flow" in
        ATC_DHCP|ATC_DHCP3)
            require_normal_composition || { set_state failed; exit 1; }
            APN="$APN" /usr/bin/prepare_atc_dynamic.sh || {
                set_state failed
                capture_attempt
                exit 1
            }
            uci -q get network.wan_fm350_atc.device > "$DEVICE_FILE"
            ;;
        ATC_DHCP2)
            require_normal_composition || { set_state failed; capture_attempt; exit 1; }
            wait_for_eth2 || { set_state failed; capture_attempt; exit 1; }
            ;;
        L850_MBIM)
            require_l850_mbim || { set_state failed; capture_attempt; exit 1; }
            ;;
        FOXCONN_T77W968_MBIM)
            require_foxconn_t77w968_mbim || { set_state failed; capture_attempt; exit 1; }
            ;;
        FOXCONN_T77W968_QMI)
            require_foxconn_t77w968_qmi || { set_state failed; capture_attempt; exit 1; }
            ;;
        MBIM|QMI|OFFICIAL_FW_COMPOSITION) require_composition "$flow" || { set_state failed; capture_attempt; exit 1; } ;;
    esac
    printf '%s\n' "$flow" > "$FLOW_STATE_DIR/selected"
    set_state idle
    capture_attempt
    echo "selected=$flow"
}

connect_flow() {
    flow="$1"
    flow_apn="${2:-$APN}"
    flow_pdp_type="${3:-${FM350_PDP_TYPE:-$PDP_TYPE}}"
    flow_keep_after_run=false
    flow_defer_dhcp=false
    flow_observer=true
    [ "${4:-}" = "--keep-after-run" ] || [ "${4:-}" = "--keep" ] || [ "${4:-}" = "keep" ] && flow_keep_after_run=true
    [ "${4:-}" = "--defer-dhcp" ] && flow_defer_dhcp=true
    [ "${4:-}" = "--no-observer" ] && flow_observer=false
    lock
    start_attempt "$flow"
    [ "$flow_observer" = true ] && start_passive_observer
    set_state preflight
    require_no_competing_owner || { set_state failed; capture_attempt; exit 1; }
    disable_all
    case "$flow" in
        ATC_DHCP|ATC_DHCP3)
            set_state switching
            ready_device="$(wait_for_atc_ready)" || { set_state failed; capture_attempt; exit 1; }
            selected_device="$ready_device"
            printf '%s\n' "$selected_device" > "$DEVICE_FILE"
            uci set network.wan_fm350_atc.device="$selected_device"
            uci set network.wan_fm350_atc.apn="$flow_apn"
            uci set network.wan_fm350_atc.pdp="$flow_pdp_type"
            uci set network.wan_fm350_atc.pdptype="$flow_pdp_type"
            uci set network.wan_fm350_atc.auto=0
            uci commit network
            ifup wan_fm350_atc || {
                if [ "$flow_keep_after_run" = true ]; then
                    set_state debug_keep
                    capture_attempt
                    echo "Flow left active for AT debugging (--keep-after-run)" >&2
                    exit 0
                fi
                set_state failed
                capture_attempt
                exit 1
            }
            if [ "$flow_defer_dhcp" = true ]; then
                set_state connected_deferred_dhcp
                capture_attempt
                echo "started=$flow defer_dhcp=1 (ATC active; DHCP/route check deferred)"
                exit 0
            fi
            wait_for_atc_dhcp || {
                if [ "$flow_keep_after_run" = true ]; then
                    set_state debug_keep
                    capture_attempt
                    echo "ATC_DHCP left active for AT debugging (--keep-after-run)" >&2
                    exit 0
                fi
                disable_all
                set_state failed
                capture_attempt
                echo "ATC_DHCP did not reach IPv4/default-route/ping acceptance" >&2
                exit 1
            }
            ;;
        ATC_DHCP2)
            set_state activating_pdp
            require_normal_composition || { set_state failed; capture_attempt; exit 1; }
            wait_for_eth2 || { set_state failed; capture_attempt; exit 1; }
            ready_device="$(wait_for_atc_ready)" || { set_state failed; capture_attempt; exit 1; }
            printf '%s\n' "$ready_device" > "$DEVICE_FILE"
            uci set network.wan_fm350_atc.device="$ready_device"
            uci set network.wan_fm350_atc.apn="$flow_apn"
            uci set network.wan_fm350_atc.pdp="$flow_pdp_type"
            uci set network.wan_fm350_atc.pdptype="$flow_pdp_type"
            uci set network.wan_fm350_atc.auto=0
            uci set network.wan_modem.auto=0
            uci commit network
            activate_pdp "$ready_device" "$flow_apn" "$flow_pdp_type" || {
                set_state failed
                capture_attempt
                exit 1
            }
            ifup wan_modem || {
                set_state failed
                capture_attempt
                exit 1
            }
            set_state connected_dhcp_pending
            capture_attempt
            echo "started=$flow device=$ready_device pdp=$flow_pdp_type dhcp=wan_modem"
            exit 0
            ;;
        L850_MBIM)
            set_state connecting_mbim
            require_l850_mbim || { set_state failed; capture_attempt; exit 1; }
            uci -q get network.wan_fm350_mbim.proto >/dev/null 2>&1 || {
                uci set network.wan_fm350_mbim=interface
                uci set network.wan_fm350_mbim.proto=mbim
            }
            uci set network.wan_fm350_mbim.device=/dev/cdc-wdm0
            uci set network.wan_fm350_mbim.apn="$flow_apn"
            uci set network.wan_fm350_mbim.pdptype=ipv4
            uci set network.wan_fm350_mbim.auto=0
            uci commit network
            ifup wan_fm350_mbim || { set_state failed; capture_attempt; exit 1; }
            if wait_for_mbim_wwan; then
                set_state connected
                capture_attempt
                echo "started=$flow device=/dev/cdc-wdm0 network=wwan0"
                exit 0
            fi
            if [ "$flow_keep_after_run" = true ]; then
                set_state debug_keep
                capture_attempt
                echo "L850_MBIM left active for debugging (--keep-after-run)" >&2
                exit 0
            fi
            ifdown wan_fm350_mbim 2>/dev/null || true
            set_state failed
            capture_attempt
            echo "L850_MBIM did not reach IPv4/default-route/ping acceptance" >&2
            exit 1
            ;;
        FOXCONN_T77W968_MBIM)
            set_state connecting_mbim
            require_foxconn_t77w968_mbim || { set_state failed; capture_attempt; exit 1; }
            uci -q get network.wan_foxconn_mbim.proto >/dev/null 2>&1 || {
                uci set network.wan_foxconn_mbim=interface
                uci set network.wan_foxconn_mbim.proto=mbim
            }
            uci set network.wan_foxconn_mbim.device=/dev/cdc-wdm0
            uci set network.wan_foxconn_mbim.apn="$flow_apn"
            uci set network.wan_foxconn_mbim.pdptype=ipv4
            uci set network.wan_foxconn_mbim.auto=0
            uci commit network
            ifup wan_foxconn_mbim || { set_state failed; capture_attempt; exit 1; }
            if wait_for_mbim_wwan; then
                set_state connected
                capture_attempt
                echo "started=$flow device=/dev/cdc-wdm0 network=wwan0"
                exit 0
            fi
            if [ "$flow_keep_after_run" = true ]; then
                set_state debug_keep
                capture_attempt
                echo "FOXCONN_T77W968_MBIM left active for debugging (--keep-after-run)" >&2
                exit 0
            fi
            ifdown wan_foxconn_mbim 2>/dev/null || true
            set_state failed
            capture_attempt
            echo "FOXCONN_T77W968_MBIM did not reach IPv4/default-route/ping acceptance" >&2
            exit 1
            ;;
        FOXCONN_T77W968_QMI)
            set_state connecting_qmi
            require_foxconn_t77w968_qmi || { set_state failed; capture_attempt; exit 1; }
            set_state waiting_qmi_stop
            wait_for_foxconn_qmi_down || { set_state failed; capture_attempt; exit 1; }
            uci -q get network.wan_foxconn_qmi >/dev/null 2>&1 ||
                uci set network.wan_foxconn_qmi=interface
            uci set network.wan_foxconn_qmi.proto=qmi
            uci set network.wan_foxconn_qmi.device=/dev/cdc-wdm0
            uci set network.wan_foxconn_qmi.apn="$flow_apn"
            uci set network.wan_foxconn_qmi.auth=none
            uci set network.wan_foxconn_qmi.pdptype=ipv4
            uci set network.wan_foxconn_qmi.auto=0
            uci set network.wan_foxconn_qmi.defaultroute=0
            uci set network.wan_foxconn_qmi.peerdns=0
            uci commit network
            if ! ifup wan_foxconn_qmi; then
                ifdown wan_foxconn_qmi 2>/dev/null || true
                set_state failed
                capture_attempt
                echo "FOXCONN_T77W968_QMI ifup failed" >&2
                exit 1
            fi
            set_state waiting_qmi
            capture_attempt
            echo "FOXCONN_T77W968_QMI: waiting for netifd QMI bearer and DHCP IPv4"
            if wait_for_foxconn_qmi_data; then
                echo "FOXCONN_T77W968_QMI: stable QMI/DHCP state reached; default route unchanged"
            elif [ "$flow_keep_after_run" = true ]; then
                set_state debug_keep
                capture_attempt
                echo "FOXCONN_T77W968_QMI left active for debugging (--keep-after-run)" >&2
                exit 0
            else
                ifdown wan_foxconn_qmi 2>/dev/null || true
                set_state failed
                capture_attempt
                echo "FOXCONN_T77W968_QMI did not reach stable DHCP/IPv4 state" >&2
                exit 1
            fi
            ;;
        MBIM|QMI|OFFICIAL_FW_COMPOSITION)
            require_composition "$flow" || { set_state failed; capture_attempt; exit 1; }
            echo "$flow is gated and was not started" >&2
            set_state failed
            capture_attempt
            exit 1
            ;;
        *) echo "Unknown flow: $flow" >&2; exit 2 ;;
    esac
    if [ "$flow_keep_after_run" = true ]; then
        set_state debug_keep
        capture_attempt
        echo "started=$flow keep_after_run=1 (debug mode)"
        exit 0
    fi
    set_state connected
    capture_attempt
    echo "started=$flow"
}

disconnect() {
    lock
    disable_all
    set_state idle
    echo disconnected
}

rollback() {
    lock
    disable_all
    set_state rolled_back
    echo rolled_back
}

[ "$#" -ge 1 ] || usage
ACTION="$1"
case "$ACTION" in
    status) status ;;
    preflight) preflight ;;
    snapshot) snapshot ;;
    select) [ "$#" -eq 2 ] || usage; select_flow "$2" ;;
    connect) [ "$#" -ge 2 ] && [ "$#" -le 5 ] || usage; connect_flow "$2" "${3:-$APN}" "${4:-${FM350_PDP_TYPE:-$PDP_TYPE}}" "${5:-}" ;;
    disconnect) disconnect ;;
    rollback) rollback ;;
    *) usage ;;
esac