# USB режимы FM350-GL

Обзор режимов работы модема по USB.

## Режимы

- **MBIM** – стандартный режим для Windows/Linux, широкая поддержка
- **QMI** – используется в Linux/OpenWrt, гибкая настройка через uqmi/qmicli
- **RNDIS** – эмуляция Ethernet-адаптера, простота настройки
- **ECM** – альтернативный Ethernet-режим, поддерживается не всегда

## Переключение режима

Переключение выполняется через AT-команды производителя (Fibocom) или через утилиты типа AT+GTUSBMODE или аналогичные.

## Verified FM350-GL mode map

The current firmware was queried read-only on a confirmed FM350-GL AT port on
2026-09-16:

```text
AT+GTUSBMODE?  -> +GTUSBMODE: 41
AT+GTUSBMODE=? -> +GTUSBMODE: (40,41)
Firmware       -> 81600.0000.00.29.21.24, SVN 07
```

Only `40` and `41` are advertised by this firmware. Existing controlled records
show that both values returned an RNDIS plus serial composition, with no
`/dev/cdc-wdm*` device. Mode 40 was tested with `0e8d:7127`; after restoring 41
and resetting, `0e8d:7126` was also observed with RNDIS and serial ports. The
PID difference is an enumeration/recovery observation, not evidence of a
separate MBIM or QMI mode.

The installed `cdc_mbim`, `qmi_wwan`, and `cdc_wdm` drivers cannot create a
missing control endpoint. A future MBIM/QMI path therefore requires a different
firmware-provided USB composition or a matched firmware experiment; it cannot
be enabled by installing packages alone.

## Foxconn T77W968.03 / Dell DW5821e

Initial read-only inspection on OpenWrt 24.10.7 identified USB `413c:81d7`,
hardware `DW5821e Snapdragon X20 LTE`, and firmware
`T77W968.F1.0.0.5.2.VZ.013`. The initial composition exposed `cdc_mbim`
(`/dev/cdc-wdm0`, `wwan0`) plus `option` serial interfaces; a serial port also
emits GNSS/NMEA data. `umbim caps` returned data-class mask `0x8000003C`, whose
standard radio class bits include UMTS, HSDPA, HSUPA, and LTE. This is a
reported network capability mask, not a list of selectable USB compositions.

The read-only `AT+GTUSBMODE?` and `AT+GTUSBMODE=?` queries returned `ERROR` on
the modem's AT port. The exact-revision entry in MikroTik's RouterOS
peripherals table lists `T77W968.F1.0.0.5.2.VZ.013 044` as supported with the
MBIM driver from RouterOS v7.4beta4; this confirms MBIM support, not QMI or a
switching command.

A separate OpenWrt community profile for the T77W968 family maps USB
configuration 1 to QMI (RMNET) and configuration 2 to MBIM. Before switching,
this modem reported `bConfigurationValue=2` and `bNumConfigurations=2`,
consistent with its MBIM composition. On the user's request, the host USB
configuration was changed to 1. The same modem then exposed interface 1.0
bound to `qmi_wwan`, `/dev/cdc-wdm0`, and `wwan0`; this verifies that USB
configuration 1 brings up QMI on this VZ.013 device. The router's default
route remained on its Wi-Fi uplink. After a router reboot, the modem returned
to USB configuration 2 with `cdc_mbim`; configuration 1 does not persist
across this reboot. It was selected again manually after the test. This does
not establish behavior across a full modem power cycle.

Do not confuse USB `bConfigurationValue` with `AT+USBSWITCH`'s argument: the
earlier `AT+USBSWITCH=1` trial returned `OK` but did not change the reported
value or USB composition. Returning to MBIM means selecting USB configuration
2, not sending `AT+USBSWITCH=2`.

The user identified the installed SIM as MegaFon. MegaFon's support page lists
APN `internet`; username and password may be `gdata` or left empty. A
dedicated `wan_foxconn_qmi` UCI interface was added with APN `internet`,
`auth=none`, IPv4, autostart disabled, and no default route. With the
replacement MegaFon SIM, the modem registered on home network `250/02`.
After selecting USB configuration 1, a 60-second settling period, and a
single `netifd` start left undisturbed for another 60 seconds, QMI ultimately
came up and DHCP obtained `10.229.229.169` from `10.229.229.170`. Early in
that start, `netifd` logged QMI/SIM errors and attempted to power-cycle the
SIM; it later reported PIN verification disabled, waited for registration,
started the network, and obtained the lease. This recovery after a pause is
consistent with delayed initialization/callbacks, though it does not prove
their exact cause.

A temporary host route to `1.1.1.1` through the QMI gateway was used for
traffic tests and then removed. The first three-packet test received one
reply; after a further 30-second wait, the next test received 5/5 replies
(244-475 ms). This verifies basic IPv4 traffic through QMI, not DNS or general
application reliability. The router's default route stayed on Wi-Fi. The
earlier standalone `uqmi --get-data-status` timed out while `netifd` owned
`/dev/cdc-wdm0`, before the link dropped; a later `uqmi --sync` also timed out
with the interface down. Do not run standalone `uqmi` while `netifd` owns the
control device. The current observed composition is configuration 1/`qmi_wwan`;
the QMI and DHCP interfaces are up, with no cellular default route. The
existing Beeline APN setting was left unchanged.

`AT+CNUM` did not return a phone number on the checked serial ports, and
`uqmi --get-msisdn` timed out. The SIM's phone number (MSISDN) is therefore
unknown; ICCID/IMSI were not queried.

The `FOXCONN_T77W968_MBIM` flow is specific to MBIM and does not switch or
manage QMI. The current modem is in configuration 1/QMI, so this MBIM flow
must not be started until configuration 2 is selected again.

Sources:

- [MikroTik RouterOS Peripherals: DW5821e VZ.013 support](https://manual.mikrotik.com/docs/hardware/peripherals/)
- [T77W968 family profile: USB configuration hints](https://github.com/Medvedolog/medvemodem/blob/main/profiles/generic/foxconn-t77w968.json)
- [MegaFon: mobile internet APN settings](https://ks.megafon.ru/help/info/kak_podkluchit_internet_na_android/)

## Hopper 4G+ NC-2312 replacement research (2026-12-30)

The official Netcraze product page identifies Hopper 4G+ as NC-2312, lists its
stock LTE modem as ASR1828, and says the built-in modem is installed in a
standard M.2 slot that can be upgraded. The product page lists RAS, NDIS,
CDC-Ethernet, and QMI support for cellular modems. KeeneticOS documentation
describes these same four connection types; MBIM is not listed there, so
compatibility with the stock Hopper firmware must not be assumed.

### Candidate modes for DW5821e / T77W968

| Mode | Evidence and assessment |
| --- | --- |
| QMI | Best protocol candidate for KeeneticOS because it is a documented mode. USB configuration 1 was verified to bind `qmi_wwan` on this VZ.013 unit. On OpenWrt, after a settling delay the MegaFon QMI session obtained a DHCP lease and passed a 5/5 ICMP test via a temporary route. DNS, application traffic, automatic recovery, and stability on NC-2312 remain unverified. Keenetic Community also has reports of DW5821e QMI timeouts and recovery problems. |
| RAS / PPP over serial | Plausible fallback: RAS is documented by KeeneticOS, and Linux field notes describe PPP over an AT serial port for DW5821e. No test on Hopper or its stock firmware is recorded. |
| NDIS / CDC-Ethernet | Supported connection categories in KeeneticOS, but neither is exposed by the currently inspected T77W968 USB composition. No evidence confirms that this firmware can expose either mode. |
| MBIM | Before the QMI switch, this T77W968 exposed MBIM and worked with the OpenWrt test host. MBIM is not named in the cited KeeneticOS connection-type list; do not treat it as a confirmed Hopper replacement mode. |

The initial OpenWrt inspection on this T77W968 found `413c:81d7`, `cdc_mbim`,
`/dev/cdc-wdm0`, `wwan0`, and `option` serial ports. `AT+GTUSBMODE?` and
`AT+GTUSBMODE=?` returned `ERROR`; these queries did not reveal the module's
supported alternate compositions. A read-only `AT+CLAC` listed `+USBSWITCH`,
but `AT+USBSWITCH?` returned `0` and `AT+USBSWITCH=?` returned only `OK`
without an allowed-value list. `AT^USBTYPE?` returned `USB3.0`, which describes
the USB type and does not identify the MBIM/QMI composition; `AT^SETMODE?`
returned `0` without a documented USB-composition meaning. The Qualcomm
`AT$QCCLAC` query did not provide a documented QMI-composition selector.
As a user-requested trial, `AT+USBSWITCH=1` returned `OK`, but after 15 seconds
the modem still enumerated as `413c:81d7` with `cdc_mbim`, `/dev/cdc-wdm0`,
and `wwan0`; `AT+USBSWITCH?` still returned `0`. No USB disconnect or
re-enumeration was observed in the router log. The command therefore did not
visibly switch this firmware to QMI. No other `USBSWITCH` values have been
tried; a separate `AT^RESET` modem reset did not select a documented USB
composition. Do not infer that `USBSWITCH=1` selects QMI or test guessed
values.

Persistence trial on 2026-12-31, using the exact `T77W968.F1.0.0.5.2.VZ.013`
firmware: the forum-reported `AT^SETMODE=1` returned `OK`, but the immediate
`AT^SETMODE?` readback remained `0`; `AT^SETMODE=?` returned only `OK` without
an allowed-value list. To test persistence independently of the host selector,
`/etc/rc.local` was temporarily changed to a no-op, then the router was
rebooted. The modem still enumerated as `413c:81d7`, USB configuration 2,
with `cdc_mbim`; the QMI profile remained down. Thus this command did not make
configuration 1 the modem's startup selection on this firmware. The original
QMI boot selector was restored and run manually; configuration 1, `qmi_wwan`,
the DHCP child, and lease `10.184.35.204/29` returned, with the Wi-Fi default
route unchanged. No other undocumented `USBSWITCH` or `SETMODE` values were
tried because this firmware reports no supported-value map.

The published M.2 upgrade statement does not certify every M.2 WWAN card.
Before installing this module, verify the slot's card size/key and electrical
interfaces, power requirements, antenna connectors/bands, and modem firmware
compatibility. The tested T77W968 has a carrier-branded `VZ` firmware revision;
carrier/band restrictions have not been determined. The original SIM
diagnostic reported PUK2 required and network registration denied; the
replacement MegaFon SIM later registered and passed a limited QMI ICMP test,
as described above.

The `FOXCONN_T77W968_MBIM` profile in this repository targets the OpenWrt
GL-MT3000 test host only; it is not a Hopper/KeeneticOS profile. The QMI USB
composition, bearer, DHCP lease, and limited ICMP traffic are verified on
this OpenWrt host. DNS, application traffic, automatic recovery, and
KeeneticOS compatibility remain unverified.

Sources:

- [Netcraze Hopper 4G+ NC-2312 specifications](https://netcraze.ru/ru/netcraze-hopper-4g-plus)
- [KeeneticOS modem connection types: RAS, CDC-Ethernet, NDIS, QMI](https://help.keenetic.com/hc/en-us/articles/360002724320-4G-3G-modem-connection-types-RAS-CDC-Ethernet-NDIS-QMI)
- [Keenetic Community: DW5821e (QMI) stability report](https://forum.keenetic.ru/topic/31392-52-beta-2-%D0%BF%D1%80%D0%BE%D0%B1%D0%BB%D0%B5%D0%BC%D1%8B-%D1%81-usb-%D0%BC%D0%BE%D0%B4%D0%B5%D0%BC%D0%BE%D0%BC-dw5821e-qmi/)
- [Linux field notes for Dell DW5821e / Foxconn T77W968](https://freedomcomedelivery.github.io/dell-dw5821e-dw5829e-esim-linux/)

## Safe mode-separation plan

1. Freeze the current mode-41 RNDIS+serial baseline. Keep the Wi-Fi client as
	an out-of-band recovery WAN, save UCI/AT/USB/dmesg snapshots, and do not
	change the modem while the baseline evidence is incomplete.
2. Make the mode registry read-only first. Record `GTUSBMODE?`,
	`GTUSBMODE=?`, VID:PID, interface classes, bound drivers, serial ports,
	`/dev/cdc-wdm*`, and network devices before every transition.
3. Keep `ATC_DHCP` as the primary preserved flow. It owns AT serial plus RNDIS;
	`wan_modem`, ATC retry loops, and every alternative owner remain disabled by
	default. The implemented `select` -> `connect` path does not change
	`GTUSBMODE`, issue `CFUN`, or intentionally trigger USB re-enumeration between
	those operations; it reuses the validated stable composition and dynamically
	checks the selected AT port.
4. Test mode 40 only as a separate bounded A/B experiment, outside the normal
	`select` -> `connect` path. A mode change itself is expected to trigger full
	USB re-enumeration; wait for a stable composition, capture evidence, and
	restore mode 41 before any other experiment. Never assume tty numbers survive
	a mode-switch reset.
5. Gate MBIM/QMI flows on actual `/dev/cdc-wdm*` plus the matching bound driver.
	If the endpoint does not appear, report the flow unavailable and do not
	modify the working RNDIS composition.
6. Treat ModemManager as a separate optional owner. It may be installed but
	must remain stopped and disabled while ATC is active; switching owners first
	requires `ifdown`, process checks, and a fresh composition fingerprint.
7. Only investigate a new cdc-wdm-capable composition through a matched
	firmware/vendor procedure with a modem backup and recovery path. Do not
	guess undocumented GTUSBMODE values or flash from OpenWrt.
8. Promote a new flow only after three cold enumerations, stable USB windows,
	successful PDP/data acceptance, and a tested return to mode 41/RNDIS.

## ⚠️ Зависит от

- версии прошивки
- особенностей хост-системы (драйверы ядра)
- целей использования (роутер, сервер, встраиваемая система)
