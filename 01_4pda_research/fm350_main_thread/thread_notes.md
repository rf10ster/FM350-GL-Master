# FM350-GL Main Thread — заметки

Централизованные заметки по основной ветке 4PDA по FM350-GL.

## Ключевые наблюдения

- 4PDA topic: https://4pda.to/forum/index.php?showtopic=1057776
- Post #1 contains a custom FM350 firmware section; the thread edit identifies
	a custom build `29.24.02` with pacman, not an official Fibocom package.
- Post #2122 (14.06.24): a user reports that the new firmware is installed
	only through `Firmware Upgrade`, deletes IMEI, and then produces `+CME ERROR:
	phone failure`. Treat this as a hard warning, not a recovery procedure.
- Post #342 discusses download mode, firmware update, and Test Point as
	different flashing paths, but explicitly notes that the bootloader is not
	unlocked and the information is partly from memory.
- No 4PDA file was promoted to a candidate firmware for this device. Exact SKU,
	checksum, NVRAM/calibration backup, and recovery path remain unverified.
- The module label later supplied by the operator identifies OEM FRU P/N
	`5W11H85423` and EC `6159905`; firmware searches must include this OEM FRU,
	not only the generic `FM350-GL` model name.

## Ссылки на полезные сообщения

- (добавлять ссылки на посты с работающими решениями)
