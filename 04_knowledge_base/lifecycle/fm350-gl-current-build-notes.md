# FM350-GL Current Build Notes

## Purpose

This document records the verified behavior of the current FM350-GL + Vertell
VT-STATION-BLUE + GL.iNet MT3000/OpenWrt build. Read it before changing USB
modes, enabling ATC, installing packages, or flashing firmware.

This is a behavior record, not a claim that the current build has working
internet.

## Router tooling added on 2026-09-16

The router was temporarily connected as a Wi-Fi client to `Netcraze-5929` so
OpenWrt feeds could be reached. The router clock was corrected from 2026-07-28
to 2026-09-16; otherwise HTTPS package downloads failed certificate validation.
The Wi-Fi client received `192.168.1.68` and a default route via `192.168.1.1`.

Installed packages and purpose:

- `openssh-sftp-server 9.9_p2-r1`: SFTP support for reliable script/package transfer.
- `rsync 3.4.3-r1`: incremental transfer of scripts and evidence artifacts.
- `coreutils-base64 9.7-r1`: portable encoding/transfer fallback.
- `usbutils 019-r1`: `lsusb` USB composition and descriptor diagnostics.
- `uqmi 2025.07.30~7914da43-r2` and `qmi-utils 1.34.0-r2`: QMI capability and data-path probes.
- `kmod-usb-net-qmi-wwan 6.6.141-r1`: QMI USB network driver for this exact kernel ABI.
- `kmod-usb-serial-option 6.6.141-r1`: Fibocom serial-port driver coverage.

Already-installed supporting tools confirmed during the same check:
`socat`, `umbim`, `kmod-usb-net-cdc-mbim`, `kmod-usb-net-rndis`, `cdc_wdm`,
`option`, and PPP packages. The installed SFTP endpoint is `/usr/lib/sftp-server`.

Deferred deliberately:

- `modemmanager`: not installed or started; it could compete with ATC/netifd and
  change modem ownership while the current flow is being diagnosed.
- MBIM/QMI activation: not attempted; the current `0e8d:7127` composition still
  exposes RNDIS plus serial ports, with no `/dev/cdc-wdm*` device.
- Firmware or USB-composition changes: deferred because they are disruptive and
  require a separate matched-firmware/recovery experiment.
- Final ATC internet acceptance: deferred until RNDIS survives enumeration and
  produces DHCP, a default route, and received traffic.

## Hardware and firmware identity

- Modem: Fibocom FM350-GL, 5G Sub-6/eSIM capable.
- Carrier: Vertell VT-STATION-BLUE, USB 3.0 Type-A, optional 12 V / 1-2 A input.
- Router: GL.iNet GL-MT3000, OpenWrt 24.10.7, mediatek/filogic, aarch64.
- Firmware: `81600.0000.00.29.21.24`, SVN `07`.
- Reported USB mode values: `40`, `41`.
- Normal runtime USB IDs observed: `0e8d:7127`; `0e8d:7126` also appeared after recovery.
- Preloader USB ID observed after modem reset: `0e8d:2000`, product `MT65xx Preloader`.
- Current modem data composition: RNDIS `rndis_host` plus `option` serial ports.
- Current normal USB 3 speed: `5000`; USB 2 extender speed: `480`.
- Regulatory/OEM data: Lenovo FRU P/N `5W11H85423`, EC `6159905`, FCC ID
  `ZMOFM350GL`, IC `21374-FM350GL`.
- Full IMEI, serial number, and barcode are intentionally excluded from this
  repository. Use the private backup/request workflow for those values.

## USB lifecycle behavior

### Normal boot sequence

A normal modem boot can expose RNDIS and serial devices before the modem is
actually stable. Typical sequence:

1. `rndis_host` registers and `eth2` appears.
2. `ttyUSB0..ttyUSB7` may appear.
3. The entire USB device may disconnect during the early post-enumeration
  readiness window; the delay is variable, not a fixed interval.
4. The modem re-enumerates, sometimes through additional USB events.
5. It eventually returns as `0e8d:7127` with RNDIS and serial ports.

The first `eth2` appearance is not a readiness guarantee. Wait for a stable
normal composition and validate an AT port with `ATI`.

### Modem reset behavior

`AT+CFUN=1,1` is not a harmless soft reset for this build. It can produce:

- USB disconnect;
- disappearance of RNDIS and every tty;
- temporary `0e8d:2000 MT65xx Preloader` enumeration;
- later spontaneous return to normal `0e8d:7127`.

A `gcom` timeout after sending `AT+CFUN=1,1` is expected because the port may
disappear before the final response. Do not send another AT command while the
preloader is present. Do not run the Lenovo flash tool from OpenWrt.

### Power observations

- USB-only and external 12 V both reproduced the early USB disconnect class in
  controlled observations. The exact delay varied; the latest captured boot
  showed approximately 42.8 seconds from enumeration to disconnect.
- USB-only is the current experiment baseline.
- Add external 12 V only for a controlled A/B test if a reset/disconnect
  dependency on external power is demonstrated.
- The adapter's optional 12 V input remains recommended for flash/soak work,
  but is not proven necessary for enumeration.

## Device-node behavior

### Stale `/dev/ttyUSB3`

After USB re-enumeration, sysfs can show a live tty:

```text
/sys/class/tty/ttyUSB3/dev = 188:3
```

while `/dev/ttyUSB3` is a regular file instead of a character device. The old
file has contained stale direct-write payloads such as:

```text
AT+GTUSBMODE=41
AT+CFUN=1,1
```

This was caused by the retired direct shell/socat workflow writing to a path
before device enumeration was complete. Current active scripts do not write
AT commands using shell redirection.

A regular file is not proof that the kernel tty is absent. Check both:

```sh
ls -l /dev/ttyUSB3
test -c /dev/ttyUSB3
cat /sys/class/tty/ttyUSB3/dev
```

### Automatic repair

The installed `/etc/hotplug.d/tty/40-fm350-device-node` hook is node-only:

- only Fibocom vendor `0e8d`;
- only normal products `7126/7127`;
- only `ttyUSB*`;
- uses sysfs major/minor and `mknod` if a regular file blocks the node;
- removes a regular stale file on remove;
- never opens a serial port and never sends AT commands;
- does not repair or create nodes for preloader `2000`.

If a diagnostic reads a character tty as a regular file, it can block. Never use
`cat` or `hexdump` on `/dev/ttyUSB*`; use metadata/sysfs checks instead.

## Port roles and selection

Static tty numbers are not stable modem identities.

- `ttyUSB3` is an unsafe endpoint in this build when its interface reports
  `ff/42/01`; it has repeatedly caused re-enumeration or failed to answer ATI.
- `ttyUSB1`, `ttyUSB4`, and other ports have answered AT at different boots.
- A port that answers plain `AT` may still be GPS/auxiliary; require `ATI` output
  containing `FM350-GL`.
- The supported selector is `/usr/bin/prepare_atc_dynamic.sh`.
- It rejects non-character devices and endpoint `42:01`, requires `ATI` with
  `FM350-GL`, and requires a stability window before writing UCI.
- The selector writes the chosen port to `network.wan_fm350_atc.device`.

Safe selection:

```sh
AT_WAIT_SECONDS=30 AT_STABLE_SECONDS=5 APN=internet \
  /usr/bin/prepare_atc_dynamic.sh
```

## Current ATC_DHCP flow

The named `ATC_DHCP` flow means netifd ATC control plus RNDIS `eth2` DHCP.
Use `/usr/bin/fm350-flow`; do not call old experiment runners for normal work.

Expected configuration:

```text
apn=internet              # MegaFon example
pdp=IP
pdptype=IP
delay=8
auto=0                   # default safe state
```

For Beeline, pass the APN explicitly to the flow command, for example:

```sh
/usr/bin/fm350-flow connect ATC_DHCP internet.beeline.ru
```

For MegaFon:

```sh
/usr/bin/fm350-flow connect ATC_DHCP internet
```

The controller is intended to:

1. stop all modem owners;
2. select/validate one modem AT port;
3. run one bounded ATC attempt;
4. require IPv4, default route, and ping;
5. roll back to idle on failure.

The current build has not passed this final acceptance gate. PDP activation can
work manually and return a private modem IP, but RNDIS DHCP has repeatedly sent
Discover packets with zero received frames. Do not call this internet success.

## ATC implementation constraints

The repository ATC snapshot is hardened relative to the original vendor script:

- waits for a stable character device;
- bounds readiness and SIM waits;
- does not use `AT+CFUN=4/1` during normal startup;
- does not use rejected `AT+EIAAPN` on this build;
- explicitly uses `CGDCONT`, `CGACT`, and `CGPADDR`;
- fails closed when USB disappears.

Even with these changes, USB/RNDIS can disconnect during PDP activation. This is
currently treated as a firmware/composition or hardware-path blocker, not fixed
by additional retry loops.

## Proven modem/network facts

Read-only/manual AT evidence has shown:

- `CPIN: READY`;
- `CEREG: 0,1`;
- `CSQ` around `10-11,99` in observed runs;
- `CGATT: 1` in an earlier successful registration state;
- `CGCONTRDP=1` can return a private modem address and DNS;
- `CGACT=1,1` can return `OK` manually;
- RNDIS DHCP can still fail with `rx_packets=0` while PDP is active;
- no default route exists unless the selected flow passes its acceptance gate.

Therefore an APN/SIM registration success is not equivalent to internet success.

## Flows available before firmware

### `ATC_DHCP`

Available with current composition. Near-working but currently fails the final
RNDIS DHCP/route/ping acceptance in the tested environment.

### `MBIM`

Not available in current composition: no `/dev/cdc-wdm*` and no `cdc_mbim`
interface. OpenWrt has `kmod-usb-net-cdc-mbim`, `kmod-usb-wdm`, `umbim`, and
LuCI MBIM support installed, but software packages cannot create a missing USB
composition.

### `QMI`

Not available in current composition: no `/dev/cdc-wdm*`, no `qmi_wwan`, and
`uqmi`/matching QMI kernel support were not confirmed installed for the exact
OpenWrt kernel ABI. Do not install a kmod from another ABI.

### ModemManager

Not available as an active owner: ModemManager and its control device are not
installed/available in the current runtime. It must not compete with netifd,
ATC, `gcom`, `umbim`, or `uqmi`.

### `OFFICIAL_FW_COMPOSITION`

The official Lenovo archive has payload `81600.6002.99.29.23.11`, package SHA
`b95ec1b27e0fe13ca50f82a19b38df19852568010e7df8b5c06515e82df36b4c`, and a
Lenovo/Fibocom flash service with preloader/download-agent and recovery logic.
It was inspected but not installed or executed. Ubuntu/ThinkPad detection-only
is deferred.

## Do not do

- Do not use static `/dev/ttyUSB3` as an AT identity.
- Do not run `cat`/`hexdump` on a character tty.
- Do not send AT to `ff/42/01` or preloader `0e8d:2000`.
- Do not use `AT+QCFG` (Quectel command) on Fibocom.
- Do not restore `AT+CFUN=1,1` to normal ATC startup.
- Do not reintroduce `AT+EIAAPN` for this build.
- Do not run simultaneous ATC/RNDIS, MBIM, QMI, or ModemManager owners.
- Do not install QMI kmods from a different OpenWrt kernel ABI.
- Do not flash 4PDA custom firmware `29.24.02`.
- Do not claim internet success without IPv4, default route, and ping.

## Return checklist

1. Confirm power/cabling and wait for normal USB PID `7126/7127`.
2. Confirm `USB_STATE=normal`, not preloader/absent.
3. Run `fm350-flow preflight`.
4. Run `prepare_atc_dynamic.sh` and record the ATI-confirmed port.
5. Choose exactly one flow and record its owner.
6. Capture status/logs before and after every attempt.
7. Stop/rollback on disconnect, timeout, missing IP, or failed ping.
8. Create a checkpoint backup only after a successful acceptance test or an
   intentional configuration checkpoint.
9. Revisit MBIM/QMI only when their required USB control devices exist.
10. Revisit firmware only through the deferred official Lenovo detection gate.
