#!/bin/sh
set -eu

WAIT_SECONDS="${AT_WAIT_SECONDS:-30}"
STABLE_SECONDS="${AT_STABLE_SECONDS:-5}"
APN="${APN:-internet}"
PDP_TYPE="${PDP_TYPE:-IPV4V6}"

normal_fm350_usb() {
    for device in /sys/bus/usb/devices/*; do
        [ -r "$device/idVendor" ] || continue
        [ "$(cat "$device/idVendor")" = 0e8d ] || continue
        product="$(cat "$device/idProduct" 2>/dev/null || true)"
        [ "$product" = 7126 ] || [ "$product" = 7127 ] || continue
        return 0
    done
    return 1
}

is_safe_port() {
    port="$1"
    tty_path="$(readlink -f "/sys/class/tty/${port##*/}/device" 2>/dev/null || true)"
    interface_path="${tty_path%/*}"
    subclass="$(cat "$interface_path/bInterfaceSubClass" 2>/dev/null || true)"
    protocol="$(cat "$interface_path/bInterfaceProtocol" 2>/dev/null || true)"
    [ "$subclass:$protocol" != "42:01" ]
}

probe_port() {
    port="$1"
    [ -c "$port" ] || return 1
    is_safe_port "$port" || return 1
    COMMAND=ATI gcom -d "$port" -s /etc/gcom/getrun_at.gcom 2>/dev/null |
        grep -q 'FM350-GL'
}

elapsed=0
selected=""
while [ "$elapsed" -lt "$WAIT_SECONDS" ] && [ -z "$selected" ]; do
    normal_fm350_usb || {
        sleep 1
        elapsed=$((elapsed + 1))
        continue
    }
    previous_device=""
    previous_device="$(uci -q get network.wan_fm350_atc.device 2>/dev/null || true)"
    if [ -n "$previous_device" ] && [ "$previous_device" != /dev/ttyUSB1 ] &&
        probe_port "$previous_device"; then
        selected="$previous_device"
    else
        for port in /dev/ttyUSB6 /dev/ttyUSB5 /dev/ttyUSB4 /dev/ttyUSB3 \
            /dev/ttyUSB2 /dev/ttyUSB0 /dev/ttyUSB1 /dev/ttyACM0; do
            [ "$port" = "$previous_device" ] && continue
            if probe_port "$port"; then
                selected="$port"
                break
            fi
        done
    fi
    [ -n "$selected" ] || {
        sleep 1
        elapsed=$((elapsed + 1))
    }
done

[ -n "$selected" ] || {
    echo "No responsive safe AT port found" >&2
    exit 1
}

stable=0
while [ "$stable" -lt "$STABLE_SECONDS" ]; do
    probe_port "$selected" || {
        echo "AT port lost stability: $selected" >&2
        exit 1
    }
    stable=$((stable + 1))
    sleep 1
done

uci set network.wan_fm350_atc.device="$selected"
uci set network.wan_fm350_atc.apn="$APN"
uci set network.wan_fm350_atc.pdptype='IP'
uci set network.wan_fm350_atc.delay='8'
uci set network.wan_fm350_atc.auto='0'
uci commit network
echo "Prepared ATC device=$selected apn=$APN stable=${STABLE_SECONDS}s"