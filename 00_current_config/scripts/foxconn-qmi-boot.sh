#!/bin/sh
set -u

PATH="/usr/sbin:/usr/bin:/sbin:/bin"

MODEM_VID="413c"
MODEM_PID="81d7"
TARGET_CONFIG="1"
INTERFACE="wan_foxconn_qmi"
POLL_INTERVAL=2
USB_TIMEOUT=180
BIND_TIMEOUT=180
DATA_TIMEOUT=180
STABLE_CHECKS=3
LOG_TAG="foxconn-qmi-boot"
STATE_FILE="/tmp/foxconn-qmi-boot.state"

log() {
	message="$*"
	printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$message" >> "$STATE_FILE"
	logger -t "$LOG_TAG" "$message"
}

fail() {
	log "ERROR: $*"
	exit 1
}

find_modem() {
	for candidate in /sys/bus/usb/devices/*; do
		[ -r "$candidate/idVendor" ] || continue
		[ "$(cat "$candidate/idVendor" 2>/dev/null)" = "$MODEM_VID" ] || continue
		[ "$(cat "$candidate/idProduct" 2>/dev/null)" = "$MODEM_PID" ] || continue
		printf '%s\n' "$candidate"
		return 0
	done

	return 1
}

wait_for_modem() {
	elapsed=0
	while [ "$elapsed" -lt "$USB_TIMEOUT" ]; do
		if MODEM_SYSFS="$(find_modem)"; then
			return 0
		fi
		sleep "$POLL_INTERVAL"
		elapsed=$((elapsed + POLL_INTERVAL))
	done

	return 1
}

qmi_driver_bound() {
	device="$1"
	for interface in "$device":*; do
		[ -L "$interface/driver" ] || continue
		driver="$(readlink "$interface/driver" 2>/dev/null || true)"
		[ "${driver##*/}" = "qmi_wwan" ] && return 0
	done

	return 1
}

qmi_usb_ready() {
	device="$1"
	[ "$(cat "$device/bConfigurationValue" 2>/dev/null)" = "$TARGET_CONFIG" ] || return 1
	qmi_driver_bound "$device" || return 1
	[ -c /dev/cdc-wdm0 ] || return 1
	[ -e /sys/class/net/wwan0 ]
}

wait_for_qmi_usb() {
	elapsed=0
	stable=0
	while [ "$elapsed" -lt "$BIND_TIMEOUT" ]; do
		if MODEM_SYSFS="$(find_modem)" && qmi_usb_ready "$MODEM_SYSFS"; then
			stable=$((stable + 1))
			if [ "$stable" -ge "$STABLE_CHECKS" ]; then
				log "USB configuration 1 and qmi_wwan are stable"
				return 0
			fi
		else
			stable=0
		fi

		sleep "$POLL_INTERVAL"
		elapsed=$((elapsed + POLL_INTERVAL))
	done

	return 1
}

interface_up() {
	status="$(ifstatus "$1" 2>/dev/null)" || return 1
	up="$(printf '%s\n' "$status" | jsonfilter -e '@.up' 2>/dev/null | tail -n 1)"
	[ "$up" = "true" ]
}

wait_for_qmi_data() {
	elapsed=0
	stable=0
	last_state=""
	while [ "$elapsed" -lt "$DATA_TIMEOUT" ]; do
		parent="down"
		child="down"
		ipv4="no"
		interface_up "$INTERFACE" && parent="up"
		interface_up "${INTERFACE}_4" && child="up"
		ip -4 addr show dev wwan0 2>/dev/null | grep -q 'inet ' && ipv4="yes"

		state="parent=$parent child=$child ipv4=$ipv4"
		if [ "$state" != "$last_state" ]; then
			log "$state"
			last_state="$state"
		fi

		if [ "$parent" = "up" ] && [ "$child" = "up" ] && [ "$ipv4" = "yes" ]; then
			stable=$((stable + 1))
			if [ "$stable" -ge "$STABLE_CHECKS" ]; then
				log "QMI data interface is ready"
				return 0
			fi
		else
			stable=0
		fi

		sleep "$POLL_INTERVAL"
		elapsed=$((elapsed + POLL_INTERVAL))
	done

	return 1
}

log "Starting Foxconn T77W968 QMI boot selection"

[ "$(uci -q get network.$INTERFACE.proto 2>/dev/null || true)" = "qmi" ] ||
	fail "network.$INTERFACE must use proto=qmi"
[ "$(uci -q get network.$INTERFACE.device 2>/dev/null || true)" = "/dev/cdc-wdm0" ] ||
	fail "network.$INTERFACE must use /dev/cdc-wdm0"
[ "$(uci -q get network.$INTERFACE.auto 2>/dev/null || true)" = "0" ] ||
	fail "network.$INTERFACE auto must remain 0 to prevent a USB-mode startup race"
[ "$(uci -q get network.$INTERFACE.defaultroute 2>/dev/null || true)" = "0" ] ||
	fail "network.$INTERFACE defaultroute must remain 0"

wait_for_modem || fail "USB modem 413c:$MODEM_PID did not appear within ${USB_TIMEOUT}s"
log "Found modem at $MODEM_SYSFS"

current_config="$(cat "$MODEM_SYSFS/bConfigurationValue" 2>/dev/null || true)"
if [ "$current_config" != "$TARGET_CONFIG" ]; then
	[ -w "$MODEM_SYSFS/bConfigurationValue" ] ||
		fail "USB configuration attribute is not writable"
	log "Selecting USB configuration $TARGET_CONFIG (current=$current_config)"
	printf '%s\n' "$TARGET_CONFIG" > "$MODEM_SYSFS/bConfigurationValue" ||
		fail "Could not select USB configuration $TARGET_CONFIG"
fi

wait_for_qmi_usb || fail "QMI USB functions did not settle within ${BIND_TIMEOUT}s"

if ! ifup "$INTERFACE"; then
	fail "ifup $INTERFACE failed"
fi
log "Requested $INTERFACE through netifd"

wait_for_qmi_data || fail "QMI DHCP/IPv4 did not become ready within ${DATA_TIMEOUT}s"
exit 0
