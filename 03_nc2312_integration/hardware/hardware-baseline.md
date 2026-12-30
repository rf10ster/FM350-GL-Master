# Vertell VT-STATION-BLUE Hardware Baseline (RU/EN)

RU: Минимальный hardware baseline перед интеграцией FM350-GL через VT-STATION-BLUE.
EN: Minimal hardware baseline before integrating FM350-GL via VT-STATION-BLUE.

## Scope

- physical fit and connector compatibility
- power and thermal baseline
- first boot detection checks

## Pre-Install Checklist

1. Adapter revision recorded (board mark/photo).
2. Modem form-factor/key compatibility confirmed.
3. Host USB/M.2 path identified.
4. Stable power source prepared.
5. Antenna paths documented.

## Power Baseline

- avoid weak USB hubs for first bring-up
- prefer direct host USB connection for initial validation
- use the optional 12 V, 1-2 A input for flashing and soak tests
- the specified barrel connector is 5.5 x 2.1 mm
- Current experiment policy: use USB-only as the baseline; add external 12 V
   only if a controlled A/B run shows disconnects or resets depend on it.
- The OpenWrt hotplug repair hook may recreate stale Fibocom tty nodes from
   sysfs major/minor, but it does not initialize the modem or choose an AT port.
- if brownouts suspected: reduce load and retest before software changes

## Thermal Baseline

- ensure airflow around adapter and modem
- avoid enclosed no-vent setup during first soak tests
- record ambient temperature at start/end of test window

## First Detection Procedure

1. Attach hardware with power off where possible.
2. Boot host/router.
3. Verify detection:
   - `lsusb | grep -Ei 'fibocom|2cb7|0e8d'`
   - `ls -la /dev/ttyUSB*`
   - `dmesg | tail -50`

## Baseline Evidence

- clear photo of adapter + modem installation
- detection command outputs
- date/time and host model
- chosen profile target (`wan_fm350_atc` or fallback)

## Stop Conditions

Stop and open incident report if any are true:

1. repeated connect/disconnect loop in `dmesg`
2. no ttyUSB device appears after confirmed USB detection
3. device overheats or reboots under low load
