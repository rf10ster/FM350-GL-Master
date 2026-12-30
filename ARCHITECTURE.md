# FM350-GL Architecture (v2.0)

RU: Каноничная модель проекта для воспроизводимой настройки с нуля.
EN: Canonical project model for reproducible zero-to-online setup.

## 1. Canonical Profiles

- `ATC_DHCP`: preserved near-working ATC + RNDIS/DHCP flow.
- `ATC_DHCP2`: USB/RNDIS first, manual AT/PDP activation, then `wan_modem`
  DHCP; deliberately does not start netifd ATC.
- `ATC_DHCP3`: USB/RNDIS first, continuity-biased dynamic AT port, then netifd
  ATC performs PDP activation and the normal RNDIS/DHCP acceptance gate.
- `L850_MBIM`: Dell/Fibocom L850-GL (`413c:81d9`) via `/dev/cdc-wdm0`,
  `cdc_mbim`, and `wwan0`; isolated from FM350 ATC/RNDIS flows.
- `FOXCONN_T77W968_MBIM`: Foxconn T77W968.03 / Dell DW5821e (`413c:81d7`)
  via `/dev/cdc-wdm0`, `cdc_mbim`, and `wwan0`; isolated from the other modem
  profiles.
- `FOXCONN_T77W968_QMI`: the same modem in verified USB configuration 1 via
  `/dev/cdc-wdm0`, `qmi_wwan`, and `wwan0`; netifd owns QMI throughout startup.
- `MBIM`: netifd + MBIM, available only with `/dev/cdc-wdm*` and `cdc_mbim`.
- `QMI`: netifd + QMI, available only with `qmi_wwan`, `uqmi`, and `/dev/cdc-wdm*`.
- `OFFICIAL_FW_COMPOSITION`: Lenovo/Fibocom firmware composition flow,
  host-gated and never automatic.

Use `/usr/bin/fm350-flow` to select or inspect a flow. Exactly one flow may own
the modem; all flows are disabled unless explicitly connected or started by an
explicit boot policy.

Exactly one profile may own the modem control and serial ports at a time. All
profiles remain disabled until their required USB composition is detected.
The Foxconn QMI boot selector runs from `rc.local`, selects configuration 1,
waits for `qmi_wwan` to settle, then starts the QMI profile through netifd.
The profile stays `auto=0` to prevent startup races and `defaultroute=0` to
preserve the Wi-Fi route. The runtime flow waits on netifd's parent and
DHCP-child state plus an IPv4 lease; it does not issue standalone QMI requests
after `ifup`.

## 2. Interface Naming Rules

- Logical interfaces: `wan_fm350_mbim`, `wan_fm350_qmi`, `wan_fm350_mm`,
  `wan_foxconn_mbim`, `wan_foxconn_qmi`
- ATC_DHCP interfaces: `wan_fm350_atc`, `wan_modem`
- Resolve `/dev/cdc-wdm*`, network devices, and AT ports after every enumeration.
- Never assume static `eth2`, `wwan0`, or `ttyUSB*` indexes.

RU: В документации используем именно эти имена, чтобы избежать расхождений.
EN: These names are mandatory in docs to avoid drift.

## 3. PDP Policy (Critical)

- Required for ATC flow: `pdptype='IP'`
- APN is a flow input: pass it explicitly to `fm350-flow connect`; examples are
  `internet` for MegaFon and `internet.beeline.ru` for Beeline. Do not reuse an
  operator APN without matching the installed SIM/tariff.

RU: Если `pdptype` не задан, возможен `SESSION_FAILED` из-за пустого типа PDP при `CGDCONT`.
EN: Missing `pdptype` can cause `SESSION_FAILED` due to empty PDP type in `CGDCONT`.

## 4. AT Port Drift Policy

- Do not assume static AT port index.
- Re-check active port after reconnect/reboot:
  - `ls -la /dev/ttyUSB*`
  - `dmesg | tail -30`

RU: При смене ttyUSB-порта сначала подтверждайте рабочий порт, затем выполняйте AT-шаги.
EN: Always re-identify the active AT port before running AT commands.

## 5. Ownership And Switching Gates

Before starting a profile:

1. Stop every other modem profile and its retry loop.
2. Stop ModemManager before direct `umbim`, `uqmi`, or `gcom` access.
3. Verify the expected USB composition and require character control devices.
4. Start one owner only and roll back on enumeration or connection timeout.

Current verified baseline: firmware `81600.0000.00.29.21.24`, USB mode `41`,
VID:PID `0e8d:7127`, RNDIS + serial ports, no `/dev/cdc-wdm*`.

## 6. Evidence Artifacts Per Stage

Collect and attach at each checkpoint:

1. `uci show network | grep -E 'wan_fm350_(mbim|qmi|mm|atc)|wan_modem'`
2. `ubus call network.interface.<active-profile> status`
3. `ip addr` and control-device inventory
4. `ip route`
5. Relevant `logread` and `dmesg` snippets

RU: Артефакты обязательны для воспроизводимости и сравнения экспериментов.
EN: Artifacts are mandatory for reproducibility and experiment comparison.

## 7. Host Compatibility

- OpenWrt: validate MBIM, QMI, and ModemManager independently.
- macOS: prefer a vendor-supported CDC-ECM composition for native networking.
- Linux VM: use USB passthrough for MBIM, QMI, and ModemManager tooling.
- Firmware flashing: use the official matched package and Windows x86-64 tool.

Do not flash firmware merely to test a mode. First map the two modes reported by
`AT+GTUSBMODE=?` (`40`, `41`) and skip flashing if they provide the required
compositions.
