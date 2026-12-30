# Official FM350-GL Firmware Request

## Verified device baseline

- Module: Fibocom FM350-GL
- OEM FRU P/N: `5W11H85423`
- EC: `6159905`
- FCC ID: `ZMOFM350GL`
- IC: `21374-FM350GL`
- CMIT ID: `2020CP14874`
- ANATEL: `09197-21-09038`
- Current firmware: `81600.0000.00.29.21.24`
- SVN: `07`
- USB mode values reported by the modem: `40`, `41`
- Current tested composition: mode `41`, RNDIS plus serial ports
- Current observed USB IDs: `0e8d:7127` and, after recovery, `0e8d:7126`
- Adapter: Vertell VT-STATION-BLUE, USB 3.0, external 12 V / 1-2 A supply
- Host targets: OpenWrt 24.10.7 and Apple Silicon macOS 26.6.2

## Request to Fibocom/OEM

Please provide the official Lenovo/OEM firmware package and recovery procedure
matching this exact Fibocom FM350-GL module, Lenovo FRU P/N `5W11H85423`, EC
`6159905`, and current revision. Please include:

1. The signed firmware image and checksum.
2. The supported Windows x86-64 or Linux flashing tool and drivers.
3. A modem NVRAM/calibration/identity backup procedure.
4. The exact meaning of `AT+GTUSBMODE` values `40` and `41` for this build.
5. Supported MBIM, QMI, ECM, and RNDIS USB compositions for this SKU.
6. A documented recovery/download-mode procedure after an interrupted flash.
7. Release notes describing any fix for RNDIS DHCP/data-path failures.
8. Confirmation that the package preserves IMEI, calibration, and carrier data.

## Evidence of the current failure

The modem registers on LTE and manually activates PDP with APN `internet`,
returning an address through `AT+CGPADDR=1`. In mode 41/RNDIS, OpenWrt sends
DHCP Discover frames on `eth2`, but receives zero frames and no lease. Mode 40
was tested with a controlled reset and produced the same RNDIS composition;
MBIM/QMI control devices did not appear.

## Public-source status

- Official Lenovo Windows package candidate:
  - page: `https://support.lenovo.com/us/en/downloads/ds556771`
  - file: `https://download.lenovo.com/pccbbs/mobiles/nz8wn08w.exe`
  - package version: `3.0.4.10`, released 2026-04-13
  - README lists Fibocom FM350 WWAN flash components, including 5G Solution
    5000 firmware/flash-driver components, but does not publish a modem image
    version or explicitly list FRU `5W11H85423`.
- Official Lenovo Ubuntu tool candidate:
  - page: `https://support.lenovo.com/us/en/downloads/ds568880`
  - file: `https://download.lenovo.com/pccbbs/mobiles/n3xqv02w.zip`
  - The firmware package is not stored in this repository; download it from
    the official Lenovo link above.
  - tool version: `2.0.25`, released 2026-06-18
  - supports Ubuntu 24.04/26.04 according to the README; this is the most
    relevant official tool for Linux testing, but it is not confirmed to run
    on OpenWrt or to match FRU `5W11H85423`.
- Offline inspection of `n3xqv02w.zip` found the actual Fibocom payload
  `81600.6002.99.29.23.11` and Lenovo/Fibocom flash services. Archive SHA-256:
  `b95ec1b27e0fe13ca50f82a19b38df19852568010e7df8b5c06515e82df36b4c`.
- The payload includes a preloader/download-agent, multiple OEM/region switch
  tables, and OTA images. Its inspected metadata did not explicitly contain
  FRU `5W11H85423`, EC `6159905`, or USB IDs `0e8d:7126/7127`; do not flash
  until Lenovo confirms this FRU mapping and the tool's backup/recovery behavior.
- Offline strings inspection of the Lenovo flash service shows internal checks
  for BIOS SKU, subsystem ID, IMEI, MCC/MNC, current full firmware versions,
  and fastboot port state. It also contains recovery-thread and fastboot
  recovery paths. This strongly indicates that the tool targets a Lenovo
  ThinkPad/Ubuntu host and should not be run on OpenWrt or an arbitrary Linux
  host before its detection-only behavior is tested.
- Fibocom product/support pages expose contact entry points but no public
  matching firmware image or mode table for this exact revision.
- Vertell lists FM350-GL compatibility and hardware/power instructions, but is
  not a public source for FM350-GL firmware.
- 4PDA topic `showtopic=1057776` mentions a custom `29.24.02` build and
  describes `Firmware Upgrade` behavior that can erase IMEI and lead to
  `+CME ERROR: phone failure`. This is explicitly rejected as a firmware
  source until exact SKU compatibility, checksum, identity backup, and recovery
  are verified.

Do not use a firmware image for another FM350 variant, carrier SKU, or forum
mirror without written confirmation of exact hardware compatibility.