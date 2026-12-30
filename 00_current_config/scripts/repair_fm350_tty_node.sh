#!/bin/sh

# Repair only the /dev node for Fibocom USB serial ports.
# This hook never opens a tty and never sends modem commands.

[ "${DEVNAME#ttyUSB}" != "$DEVNAME" ] || exit 0
[ "$ACTION" = add ] || [ "$ACTION" = remove ] || exit 0

TTY_SYSFS="/sys/class/tty/$DEVNAME"
TTY_DEVICE="$(readlink -f "$TTY_SYSFS/device" 2>/dev/null || true)"
[ -n "$TTY_DEVICE" ] || exit 0

USB_DEVICE="$TTY_DEVICE"
found_fibocom=0
depth=0
while [ "$depth" -lt 8 ] && [ "$USB_DEVICE" != / ]; do
    if [ -r "$USB_DEVICE/idVendor" ]; then
        [ "$(cat "$USB_DEVICE/idVendor" 2>/dev/null)" = 0e8d ] || exit 0
        product="$(cat "$USB_DEVICE/idProduct" 2>/dev/null || true)"
        [ "$product" = 7126 ] || [ "$product" = 7127 ] || exit 0
        found_fibocom=1
        break
    fi
    USB_DEVICE="$(dirname "$USB_DEVICE")"
    depth=$((depth + 1))
done
[ "$found_fibocom" -eq 1 ] || exit 0

NODE="/dev/$DEVNAME"
if [ "$ACTION" = remove ]; then
    [ -f "$NODE" ] && rm -f "$NODE"
    exit 0
fi

[ -r "$TTY_SYSFS/dev" ] || exit 0
DEV_NUM="$(cat "$TTY_SYSFS/dev")"
MAJOR="${DEV_NUM%:*}"
MINOR="${DEV_NUM#*:}"
case "$MAJOR:$MINOR" in
    ''|*[!0-9:]*|*:*:*|*:) exit 0 ;;
esac

[ -c "$NODE" ] || {
    [ -e "$NODE" ] && {
        cp "$NODE" "/tmp/${DEVNAME}.stale.$$.evidence" 2>/dev/null || true
        rm -f "$NODE"
    }
    mknod "$NODE" c "$MAJOR" "$MINOR" || exit 0
}
chown root:dialout "$NODE" 2>/dev/null || true
chmod 660 "$NODE" 2>/dev/null || true
logger -t fm350-device-node "repaired $NODE as character device $MAJOR:$MINOR"