# FM350 Named Flows

## ATC_DHCP

Preserved near-working flow for the current RNDIS composition:

- modem control: netifd `atc.sh`;
- data path: RNDIS `eth2` plus DHCP;
- APN: `internet`;
- PDP: `IP`;
- AT port: selected dynamically by ATI, never fixed to `ttyUSB3`;
- acceptance: modem PDP, IPv4, default route, DNS, and ping.

The flow remains a diagnostic/fallback path until the full internet acceptance
test passes. Current evidence proves PDP activation but zero RNDIS RX frames.

## ATC_DHCP2

Alternative flow that keeps AT commands explicit and does not start netifd ATC.
Its sequence is:

1. require normal FM350 USB composition (`7126/7127`);
2. wait for the RNDIS network device `eth2`;
3. dynamically find and stabilize one safe FM350 AT port;
4. run `AT+CGDCONT=1,"<pdp_type>","<apn>"` and `AT+CGACT=1,1` via `gcom`;
5. run `ifup wan_modem` for DHCP on `eth2`.

Start it with:

```sh
/usr/bin/fm350-flow connect ATC_DHCP2 internet IPV4V6
```

`wan_fm350_atc` remains disabled and `ifup wan_fm350_atc` is never called by
this flow. The selected AT port is recorded in `atc_device` only for evidence;
DHCP itself uses `eth2`. PDP activation is considered successful only when both
AT commands return `OK`; DHCP acceptance is a separate data-plane result.

## ATC_DHCP3

Variant B with netifd ATC ownership:

```text
USB composition -> eth2 -> dynamic AT port -> ifup wan_fm350_atc -> ATC/PDP -> DHCP acceptance
```

Start it with:

```sh
/usr/bin/fm350-flow connect ATC_DHCP3 internet IPV4V6
```

`ATC_DHCP3` uses the same hardened readiness gate and continuity-biased port
selection as the current ATC path. It writes the ready port directly to UCI,
does not run `prepare_atc_dynamic.sh` a second time, then starts netifd ATC.
The ATC protocol owns PDP activation; `wan_modem` is used only for the normal
RNDIS/DHCP acceptance check. This flow is separate from `ATC_DHCP` so its
results can be compared without changing the existing profile contract.

## L850_MBIM

Separate branch for the second modem, Dell/Fibocom L850-GL (`413c:81d9`):

```text
USB composition -> /dev/cdc-wdm0 -> netifd MBIM -> wwan0 -> IPv4/route/ping
```

Start it with:

```sh
/usr/bin/fm350-flow connect L850_MBIM internet ipv4
```

The flow requires the L850 VID:PID, `cdc-wdm0`, the `cdc_mbim` driver, and
`wwan0`. It never scans FM350 `ttyUSB*`, never calls ATC, and is mutually
exclusive with all FM350 owners. Its current purpose is to test the clean MBIM
data path exposed by the second modem without changing the FM350 baseline.

For registration troubleshooting, use the read-only staged probe:

```sh
/usr/bin/l850_mbim_diagnose.sh /dev/cdc-wdm0
```

It records separate bounded results for `caps`, `pinstate`, `subscriber`, and
`registration` in `/tmp/l850-mbim-diagnose.log`. It does not attach, connect a
bearer, change UCI, or start a network interface.

The first live probe on 2026-09-17 returned `caps=0` and `subscriber=0` with
the L850 identity/ICCID visible. `pinstate` reported required PIN2 with three
attempts remaining, while `registration` reported `deregistered`. Therefore
the current L850 blocker is SIM PIN2/network registration, not missing MBIM
USB support or a missing subscriber identity.

## FOXCONN_T77W968_MBIM

Independent profile for the Foxconn T77W968.03 / Dell DW5821e (`413c:81d7`):

```text
USB composition -> /dev/cdc-wdm0 -> cdc_mbim -> netifd MBIM -> wwan0
```

Start it with an APN appropriate for the SIM:

```sh
/usr/bin/fm350-flow connect FOXCONN_T77W968_MBIM internet ipv4
```

The profile requires this exact USB ID, a character `/dev/cdc-wdm0`, `cdc_mbim`
bound to an interface of that device, and `wwan0`. Its UCI interface is
`wan_foxconn_mbim`; it does not reuse the L850 profile's `wan_fm350_mbim` or
the FM350 ATC/RNDIS interfaces. It requires USB configuration 2 and does not
switch the modem's USB composition.

Verified on OpenWrt 24.10.7 with firmware `T77W968.F1.0.0.5.2.VZ.013`:
MBIM capability and SIM/subscriber queries completed, but the SIM requested
PUK2 and network registration was denied. No bearer or successful data path
was tested with that SIM.

## FOXCONN_T77W968_QMI

Independent QMI profile for USB `413c:81d7`. Do not confuse the USB
configuration number with `AT+USBSWITCH`.

At boot, `/etc/rc.local` launches `/root/foxconn-qmi-boot.sh`. The selector
waits for this exact modem, selects USB configuration 1 through sysfs if needed,
then requires three consecutive checks of `qmi_wwan`, `/dev/cdc-wdm0`, and
`wwan0` before calling `ifup wan_foxconn_qmi` through netifd. It does not send
AT commands, reset the modem, restart the whole network, or run a separate QMI
client. The old FM350-specific `/root/restore_modem.sh` is no longer called at
boot.

The runtime flow still requires configuration 1 to be selected and bound to
`qmi_wwan`; it checks readiness but does not switch USB configurations.

```sh
/usr/bin/fm350-flow connect FOXCONN_T77W968_QMI internet ipv4
```

The flow gives `netifd` sole ownership of `/dev/cdc-wdm0` and never runs
standalone `uqmi` during or after `ifup`. Before starting, it waits for the
previous QMI parent/child state and IPv4 address to clear. It then waits for
the parent QMI interface, its dynamic DHCP child, and an IPv4 address to remain
ready across four consecutive status checks, two seconds apart. The default
readiness deadline is 180 seconds (`FOXCONN_QMI_TIMEOUT`, minimum 7); the
stop-settle deadline is 30 seconds (`FOXCONN_QMI_STOP_TIMEOUT`, minimum 3).
The background observer records the USB configuration, `wwan0`, netifd status,
routes, and kernel logs. State transitions are written to the flow state file
and syslog tag `fm350-flow`; follow them with `logread -f | grep fm350-flow`.
The reference UCI profile is
`00_current_config/configs/uci-foxconn-t77w968-qmi-profile.conf`.

The profile keeps `auto=0` so netifd cannot race USB composition selection;
the boot selector explicitly calls `ifup` after QMI is ready. `defaultroute=0`
and `peerdns=0` keep the Wi-Fi default route and DNS unchanged. A ready result
confirms a bearer and DHCP address, not Internet access; test traffic separately
with a temporary host route that is removed afterward. On 2026-12-31, after
allowing startup callbacks to settle, the replacement MegaFon SIM obtained a
DHCP lease and a 5/5 ICMP test passed through QMI.

Boot selector verification on 2026-12-30: after reboot the modem initially
enumerated in USB configuration 2, was switched to configuration 1, and bound
to `qmi_wwan`. The QMI parent and DHCP child became ready with lease
`10.3.224.17/30` after approximately 154 seconds of readiness polling. The
default route remained on Wi-Fi (`192.168.1.1` via `phy0-sta0`); UCI remains
`auto=0` and `defaultroute=0`. This verifies boot selection and DHCP readiness,
not Internet reachability.

## MBIM

Requires `/dev/cdc-wdm*`, `cdc_mbim`, and the installed `umbim` stack. Current
mode 41 does not expose the required control device, so the flow must report
unavailable rather than fall back silently.

## QMI

Requires `/dev/cdc-wdm*`, `qmi_wwan`, and `uqmi` from the matching OpenWrt
kernel ABI. No cross-ABI kernel package installation is allowed.

## OFFICIAL_FW_COMPOSITION

Uses the official Lenovo/Fibocom payload only after host detection, identity
backup, checksum, and recovery gates. It is not runnable from OpenWrt and does
not change USB mode automatically.

## Controller

```sh
/usr/bin/fm350-flow status
/usr/bin/fm350-flow preflight
/usr/bin/fm350-flow snapshot
/usr/bin/fm350-flow select ATC_DHCP
/usr/bin/fm350-flow connect ATC_DHCP internet
# Beeline example:
/usr/bin/fm350-flow connect ATC_DHCP internet.beeline.ru
/usr/bin/fm350-flow disconnect
/usr/bin/fm350-flow rollback
```

Only one flow may own the modem. Every flow is disabled by default and failed
connections roll back to idle.

Each `connect` starts a scoped passive observer by default. It writes
`observer.log` and `observer.pid` inside that attempt directory and samples USB
VID:PID, tty nodes, `eth2`, routes, and recent kernel messages. It never opens
`ttyUSB*` or `/dev/cdc-wdm*`, sends AT/QMI/MBIM commands, changes UCI, or calls
`ifup`/`ifdown`, so it may run alongside the active flow. The observer is
stopped automatically when the flow exits. Use `--no-observer` only for a
controlled A/B run where passive evidence is intentionally excluded:

```sh
/usr/bin/fm350-flow connect ATC_DHCP internet IPV4V6 --no-observer
```

Active AT, QMI, MBIM, and ModemManager probes remain explicit operations and
must take modem ownership exclusively; they must not run in parallel with
ATC_DHCP. `snapshot` remains an explicit one-shot read-only capture.

`snapshot` is read-only: it records UCI, interface state, routes, USB VID:PID,
USB interface classes/drivers, control devices, and recent logs under the flow
evidence directory. It does not change `GTUSBMODE`, reset the modem, or bring a
flow up.

After a modem reset or USB re-enumeration, `connect` uses a true 120-second
overall readiness budget. It finds a safe AT port (excluding USB interface
`ff/42/01`), confirms FM350 identity once with `ATI`, then requires 60 seconds
of continuous normal USB composition and character-device presence. A
disconnect discards the candidate and restarts the search; one final `ATI`
check is made before startup. This covers the observed early disconnect window
without polling the modem every second. The delay is not fixed: the latest
captured boot showed approximately 42.8 seconds from USB enumeration to
disconnect.

Port selection is continuity-biased: a previously selected port is tried first
when it is not `ttyUSB1`; otherwise the scan order is `ttyUSB6` down to
`ttyUSB2`, then `ttyUSB0`, with `ttyUSB1` deliberately last. This treats
`ttyUSBN` as a volatile enumeration label while preserving the previous
 working endpoint when it survives re-enumeration. The same order is used by
 `prepare_atc_dynamic.sh`, including explicit `select` and loop-breaker paths.

The readiness-selected port is written directly to UCI for `connect`. The flow
does not run `prepare_atc_dynamic.sh` a second time after readiness, because a
second scan can reopen every serial port and remain stuck in `switching` while
the modem is already stable.

Flow selection and connection fail closed if `ModemManager` is already running.
This preserves ATC ownership and prevents a background modem owner from
opening serial or MBIM/QMI control ports during a diagnostic run.