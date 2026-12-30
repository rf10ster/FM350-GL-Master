# Experiment Record: EXP-045 Firmware and USB Baseline

## Metadata

- Date: 2026-09-14
- Router: GL.iNet MT3000, OpenWrt 24.10.7
- Modem: Fibocom FM350-GL
- Adapter: Vertell VT-STATION-BLUE
- OEM FRU P/N: `5W11H85423`
- EC: `6159905`
- FCC ID: `ZMOFM350GL`
- IC: `21374-FM350GL`

## Read-Only Results

- Firmware: `81600.0000.00.29.21.24`
- SVN: `07`
- IMEI: captured live but intentionally redacted from repository artifacts
- Serial number and 8S barcode: captured from module label but intentionally
	redacted from repository artifacts
- USB mode: `41`
- Reported mode values: `40`, `41`
- USB VID:PID: `0e8d:7127`
- USB speed: 5000 Mb/s
- Network driver: `rndis_host`
- Network device: `eth2`
- Serial driver: `option`, ports `ttyUSB0` through `ttyUSB7`
- MBIM/QMI control device: absent (`/dev/cdc-wdm*` not present)

## Safety Finding

`/dev/ttyUSB3` was a 16-byte regular file containing `AT+CFUN=1,1` while sysfs
reported the real port as major/minor `188:3`. The previous mode-switch helper
accepted non-character paths and could create such a file through shell output
redirection. Scripts were changed to require character devices and bounded
response checks.

## Decision

Do not flash yet. First repair the stale device node and map mode `40` with a
controlled rollback to the verified mode `41`. Firmware flashing remains gated
on an official package matched to this exact modem build and hardware SKU.

## Follow-up Safety Finding

After recreating `/dev/ttyUSB3` as `188:3`, a bounded `AT` probe caused the modem
to disconnect from PID `7127` and enumerate as MediaTek `0e8d:7101` with only
CDC control/data classes. The original mode-41 interface backing `ttyUSB3` was
vendor class/subclass/protocol `ff/42/01`; it is now excluded from automatic AT
port probing. The modem subsequently returned to PID `7127`; `/dev/ttyUSB3` was
then a character device and the safe detector selected `/dev/ttyUSB4` for AT.

## OpenWrt Package Audit

- Installed: `kmod-usb-net-cdc-mbim`, `kmod-usb-net-cdc-ncm`,
	`kmod-usb-wdm`, `umbim`, and `luci-proto-mbim`.
- Official 24.10.7 userspace feed: `modemmanager 1.22.0-r20`, `libmbim
	1.30.0-r2`, `libqmi 1.34.0-r2`, and `luci-proto-modemmanager` are available.
- The exact `6.6.141-1-43cbcde0affaaf16309bb4ab09799e9a` kmods index returned
	HTTP 404 during the audit. Do not install QMI or ACM kernel packages from a
	different ABI; preserve matching packages or upgrade the complete OpenWrt
	image as one tested unit.

## Mode 40 Probe

- Preconditions: external 12 V connected; DHCP fallback retry stopped.
- `AT+GTUSBMODE=40` returned `OK`; after `AT+CFUN=1,1`, the modem still
  enumerated as `0e8d:7127` with `rndis_host`, `eth2`, and no `cdc-wdm`/`wwan`.
- Mode 40 therefore did not expose MBIM or QMI on this firmware.
- Attempted restoration with `AT+GTUSBMODE=41` could not write because the
  AT port disappeared during re-enumeration. Current state requires physical
  power-cycle before further modem commands; mode 41 restoration is pending.

## Recovery After Power-Cycle

- Physical 12 V and USB power-cycle completed.
- `AT+GTUSBMODE=41` was accepted through `/dev/ttyUSB1`, followed by a
	controlled modem reset.
- The modem returned as `0e8d:7126` with RNDIS/`eth2` and five `ttyUSB` nodes;
	`/dev/cdc-wdm*` and `wwan*` remain absent.
- The post-reset safe collector did not receive an AT response yet. The
	vendor `ff/42/01` endpoint remains excluded from automatic probing.
- Internet was not brought up; `wan_modem` remains disabled after the test.

## Manual PDP Diagnostic

- A responsive AT port was recovered as `/dev/ttyUSB1`; `/dev/ttyUSB0` timed
	out and other ports were not usable for this probe.
- Read-only checks confirmed `CPIN: READY`, `CEREG: 0,1`, and `CSQ: 10,99`.
- `AT+CGDCONT=1,"IP","internet"` and `AT+CGACT=1,1` both returned `OK`.
- `AT+CGPADDR=1` returned modem address `10.241.204.199`, proving that SIM,
	registration, APN, and PDP activation work outside netifd ATC.
- One `wan_modem` DHCP attempt still received no lease on `eth2`; it was
	stopped afterward. No default route or internet connectivity was created.
- Conclusion: the remaining blocker is the RNDIS/Ethernet data path or its
	DHCP handoff, not radio registration or APN activation.

## RNDIS DHCP Experiment

- `AT+CGCONTRDP=1` returned PDP address `10.97.52.77` and DNS `10.97.52.68`.
- `tcpdump` is not installed on the router, so kernel interface counters were
	used instead.
- One bounded `udhcpc` run sent three Discover attempts; `eth2` counters rose
	from `tx_packets=10` to `20` and `tx_bytes=2212` to `4464`, while
	`rx_packets` and `rx_bytes` remained `0`.
- No lease, IPv4 address, or default route was received. `eth2` was returned
	to down/idle afterward.
- This isolates the immediate failure below netifd DHCP: the modem's RNDIS
	data path returns no frames while PDP is active.

## Official Lenovo Package Audit

- Downloaded without installation: `n3xqv02w.zip` from Lenovo DS568880.
- Archive SHA-256: `b95ec1b27e0fe13ca50f82a19b38df19852568010e7df8b5c06515e82df36b4c`.
- Contains Lenovo tool `2.0.25` and Fibocom payload
	`81600.6002.99.29.23.11`.
- Payload includes `FwPackage.zip`, preloader/download-agent, OTA images, and
	multiple OEM/region switch tables.
- Inspected metadata did not explicitly match FRU `5W11H85423`, EC `6159905`,
	or USB IDs `0e8d:7126/7127`; package is retained as an official candidate,
	not approved for flashing.
- Flash-service strings show checks for Lenovo BIOS SKU, subsystem ID, IMEI,
  MCC/MNC, current firmware versions, and fastboot state, plus recovery-thread
  handling. The tool is therefore not approved for execution on OpenWrt or a
  non-Lenovo host; Ubuntu ThinkPad detection-only testing is the next gate.

## Delayed ATC Configuration

- The historical ATC path used `/dev/ttyUSB3` after USB enumeration settled;
	the current protocol snapshot supports an explicit `delay` option but the
	project profile had not set it.
- The MegaFon profile now persists `apn='internet'`, `pdptype='IP'`,
	`delay='8'`, and `auto='0'` on the router.
- `atc_loop_breaker.sh` now waits up to 30 seconds for a character device and
	refuses `ifup` while the configured path is missing or a regular file.
- Current sysfs maps `ttyUSB3` to major/minor `188:3` and USB endpoint
	`ff/42/01`; this endpoint previously triggered re-enumeration when probed.
	It remains excluded from automatic probing until a fresh, stable enumeration
	proves it is the intended AT port for this composition.

## Hardened ATC Bring-Up Attempt

- Installed the hardened snapshot on the router after saving the previous live
	script; installed script MD5: `5b4e71a8088fece5929be29210779da2`.
- The new wait logic reached `Initiate modem with interface eth2` after the
	configured delay and stable tty check.
- During the first `AT+CMEE=2` transaction the modem USB device disconnected;
	the command timed out and the ATC path entered netifd re-setup again.
- No IPv4/default route/ping success resulted. The loop was stopped and
	`wan_fm350_atc.auto='0'` restored.
- The post-success router backup was intentionally not refreshed because this
	attempt did not achieve internet connectivity.

## Preloader Safety Gates

- `prepare_atc_dynamic.sh` now requires a normal FM350 USB product (`7126` or
	`7127`) and refuses to scan ports while the modem is absent or in preloader
	`2000`.
- `fm350-flow` now applies the same normal-composition gate before selecting or
	connecting `ATC_DHCP`.
- The Fibocom hotplug node repair only repairs nodes under normal products
	`7126/7127`; it does not create tty nodes in preloader state.
- `capture_modem_baseline.sh` now emits `USB_STATE=normal|preloader|absent`.
- No Ubuntu/Lenovo detection-only or firmware operation was run; that remains
	the deferred item.

## Dynamic AT Port And PDP Retry

- Added and deployed `/usr/bin/prepare_atc_dynamic.sh`; it ignores regular
	files and `ff/42/01`, probes bounded `AT`, requires 5 seconds of stability,
	and writes the responsive port to UCI.
- It selected `/dev/ttyUSB1` successfully instead of static `/dev/ttyUSB3`.
- Added the missing `pdp='IP'` UCI value required by this ATC script; the
	previous profile had only `pdptype='IP'`, producing an empty EIAAPN.
- The retry reached `SIMcard ready` and generated the correct
	`AT+EIAAPN="internet",0,"IP","IP",,"",""`, but no WAN address or route
	followed. The bounded attempt was stopped and `auto='0'` restored.
- Current live state is safe idle with device `/dev/ttyUSB1`, APN `internet`,
	`pdp/pdptype=IP`, and hardened ATC script MD5
	`9783874a2b2ebc4583a7f35f8b24d7a1`.

## Explicit PDP Lifecycle Retry

- Added explicit `AT+CGACT=1,1` after `AT+CGDCONT` and an initial
	`AT+CGPADDR=1` request; CFUN transitions remain disabled.
- Dynamic preparation again selected `/dev/ttyUSB1`; the script reached SIM
	ready and the corrected EIAAPN string.
- The modem/USB path timed out during `AT+CGDCONT`/`AT+CGACT`; no address,
	route, or ping success resulted.
- ATC was stopped with `auto='0'`; live script MD5 is
	`402ccad4d95379214bd6226301783591`.
- Internet-success backup was not refreshed because the acceptance check failed.

## GPS-Aware Port Selection And Post-Cycle Retry

- Updated the dynamic detector to require `ATI` output containing `FM350-GL`,
	preventing a GPS/auxiliary port that merely answers `AT` from being selected.
- After the full power-cycle, the detector selected `/dev/ttyUSB1` and the
	port passed `AT`, `CPIN: READY`, and `CEREG: 0,1` checks.
- A bounded ATC attempt reached `Activate modem` but produced no IPv4, route,
	or ping success; `auto='0'` was restored afterward.
- The modem was not backed up again because the internet acceptance test failed.

## Live Script Cleanup

- Removed obsolete live scripts after archiving them under
	`00_current_config/backups/fm350-script-cleanup-2026-09-15/`:
	`/usr/bin/fm350-init.sh`, `/usr/bin/fm350wan-worker.sh`,
	`/etc/init.d/fm350wan`, and `/etc/hotplug.d/usb/50-fm350_driver`.
- These scripts used static `/dev/ttyUSB3`, Beeline APN, direct `socat`, or
	manual `option1 new_id`; none remains enabled or running.
- Retained live initialization surface: netifd `atc.sh` plus
	`/usr/bin/prepare_atc_dynamic.sh`. Standard generic WWAN hotplug scripts were
	not modified.

## USB 2 ATC Attempt

- USB 2 extender negotiated `480 Mbps` on bus `1-1`; the modem enumerated as
	`0e8d:7127` and dynamic ATI-aware detection selected `/dev/ttyUSB1`.
- Read-only checks passed: FM350-GL identity, `CPIN: READY`, and `CEREG: 0,1`.
- A bounded ATC attempt reached `SIMcard ready` and `Activate modem` without a
	new USB disconnect in the captured window, but produced no IPv4, route, or
	ping success.
- USB 2 therefore improves the observed USB link stability window but does not
	by itself fix the ATC/PDP lifecycle. ATC was stopped with `auto='0'`.

## Power Policy Decision

- USB-only power-cycle reproduced the same USB disconnect/re-enumeration class
	observed with external 12 V; the modem still returned to `0e8d:7127`.
- USB-only is now the active baseline for comparable experiments.
- External 12 V remains optional and will be added only after a controlled A/B
	run shows a reset/disconnect dependency on the external supply.

## Named Flow Implementation

- The current path is now named `ATC_DHCP`: netifd ATC control plus RNDIS
	`eth2` DHCP, with MegaFon APN `internet` and dynamic ATI port selection.
- Added `/usr/bin/fm350-flow` with mutually exclusive `status`, `preflight`,
	`select`, `connect`, `disconnect`, and `rollback` actions.
- Added disabled flow registry records for `ATC_DHCP`, `MBIM`, `QMI`, and
	`OFFICIAL_FW_COMPOSITION`.
- The controller reports ATC_DHCP success only after IPv4, default route, and
	ping; MBIM/QMI/firmware flows remain gated and do not alter USB composition.

## Script Replacement And Checkpoint Backup

- Replaced the router's live `atc.sh` with the repository snapshot after the
	failed path; live MD5 is `77db8e298cec4bd2680879d3d14cebfd`.
- Replaced `/usr/bin/prepare_atc_dynamic.sh` with the repository helper; live
	MD5 is `53915dcfb4b746d99ffab08a6be16498`.
- Router owners remain disabled: ATC `auto='0'`, DHCP fallback `auto='0'`.
- Created refreshed backup:
	`00_current_config/backups/router_backup_2026-09-14_23-15-38/`.
- Backup verification passed: current UCI, live ATC script, modem snapshot,
	sysupgrade archive, and redacted IMEI were captured; no internet-success
	claim is made.

## Stale ttyUSB3 Provenance

- The current stale file was 36 bytes and contained the old mutating payload:
	`AT+GTUSBMODE=41` followed by `AT+CFUN=1,1`.
- Read-only audit found no active writer in current OpenWrt configuration:
	`30-3g` only updates netifd availability, `socat` is disabled, and the old
	FM350 init/worker/hotplug scripts are removed.
- Therefore the stale file is residual output from the retired direct-write
	workflow, not a command issued by current `network` or `netifd` startup.
- With live sysfs `188:3` confirmed, the node was repaired as a character
	device again. Dynamic ATI-aware selection remains the supported path.

## Automatic Stale-Node Repair

- Added and deployed `/etc/hotplug.d/tty/40-fm350-device-node` from
	`00_current_config/scripts/repair_fm350_tty_node.sh`.
- The hook is limited to Fibocom USB serial devices (`idVendor=0e8d`) and
	`ttyUSB*`; it uses sysfs major/minor to repair a regular `/dev` file and
	never opens the tty or sends AT commands.
- Manual `ACTION=add DEVNAME=ttyUSB3` validation repaired the current node to
	`crw-rw---- root:dialout 188,3`; `fm350-device-node` logged the repair.