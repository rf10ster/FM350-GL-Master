#!/bin/bash

is_safe_at_candidate() {
	local port="$1"
	local tty_path interface_path subclass protocol

	tty_path="$(readlink -f "/sys/class/tty/${port##*/}/device" 2>/dev/null)"
	interface_path="${tty_path%/*}"
	subclass="$(cat "$interface_path/bInterfaceSubClass" 2>/dev/null)"
	protocol="$(cat "$interface_path/bInterfaceProtocol" 2>/dev/null)"
	[ "$subclass:$protocol" != "42:01" ]
}

detect_at_port() {
	local port

	for port in /dev/ttyUSB*; do
		[ -c "$port" ] || continue
		is_safe_at_candidate "$port" || continue
		if command -v socat >/dev/null 2>&1; then
			if printf 'AT\r' | socat -T2 - "$port,raw,echo=0,crnl" 2>/dev/null | grep -q "OK"; then
				echo "$port"
				return 0
			fi
		fi
	done

	return 1
}

send_at() {
	local port="$1"
	local cmd="$2"

	[ -c "$port" ] || {
		echo "Refusing non-character AT port: $port" >&2
		return 1
	}
	is_safe_at_candidate "$port" || {
		echo "Refusing USB interface subclass/protocol 42:01: $port" >&2
		return 1
	}
	command -v socat >/dev/null 2>&1 || {
		echo "socat is required for bounded AT commands" >&2
		return 1
	}
	printf '%s\r' "$cmd" | socat -T10 - "$port,raw,echo=0,crnl"
}

if ! AT_PORT="$(detect_at_port)"; then
	echo "No ttyUSB AT port detected"
	exit 1
fi

echo "Detected AT port: $AT_PORT"
echo "Querying Fibocom USB mode (read-only)"
send_at "$AT_PORT" 'AT+GTUSBMODE?'
echo "Mode changes are disabled until the firmware-specific GTUSBMODE map is verified."
