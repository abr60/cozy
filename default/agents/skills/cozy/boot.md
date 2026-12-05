# Boot Stack (Cozy)

Cozy uses a Limine + LUKS + Plymouth + Btrfs + snapper boot stack, inspired by Omarchy's mechanism but kept Cozy-branded.

## Files / ownership

- `install/login/limine.sh` — canonical boot mechanism apply script. Validates `/etc/kernel/cmdline`, writes `/etc/default/limine` from `default/limine/default.conf`, deploys `default/limine/limine.conf`, installs/configures `limine`, `limine-mkinitcpio-hook`, `limine-snapper-sync` and `snapper` (btrfs root), enables `limine-snapper-sync.service`, rebuilds UKIs/entries via `limine-update`/`limine-mkinitcpio`, verifies the generated entries, and registers the UEFI entry. `--repair-efi` explicitly backs up NVRAM and removes only Limine entries whose ESP no longer exists.
- `install/login/plymouth.sh` — installs the Cozy Plymouth theme, writes `/etc/plymouth/plymouthd.conf`, maintains mkinitcpio drop-ins (`cozy_hooks.conf`, `cozy_resume.conf`), rebuilds UKIs.
- `default/limine/default.conf` — source template for `/etc/default/limine`. Cozy-branded: `TARGET_OS_NAME=Cozy`, `CUSTOM_UKI_NAME=cozy`, snapshots enabled, UEFI fallback kept current, `UEFI_BOOT_ORDER=first`. It must never define `KERNEL_CMDLINE`.
- `default/limine/limine.conf` — deployed to `/boot/limine.conf` header; boot entries are generated below it.
- `default/snapper/root` — Cozy-managed snapper root config for pre-update recovery snapshots (`NUMBER_LIMIT=5`, timeline off).
- `bin/libexec/cozy/maintenance/refresh-limine` — runs the canonical limine apply script; forwards `--repair-efi`.
- `bin/libexec/cozy/maintenance/refresh-plymouth` — refreshes the Plymouth theme and rebuilds boot artifacts.

## Command flow

- Setup: `setup.sh` runs `login/limine.sh` then `login/plymouth.sh`, then `system/acpi-loglevel.sh`.
- Update: `update.sh` re-applies the same step list (`install/lib/steps.sh`), including the Limine and Plymouth scripts.
- Manual refresh: `cozy refresh limine` / `cozy refresh plymouth`.
- Stale UEFI entry repair: `cozy refresh limine --repair-efi` (backs up `efibootmgr -v` first; removes only entries whose ESP partition is gone).

## Config model

- `/etc/kernel/cmdline` is the **single source of truth** for kernel arguments. limine-entry-tool embeds it into the generated UKIs and `/boot/limine.conf` entries.
- Never define `KERNEL_CMDLINE` in `/etc/default/limine` or in `/etc/limine-entry-tool.d/*.conf`. When `KERNEL_CMDLINE` is present, limine-entry-tool ignores `/etc/kernel/cmdline`; this once produced a rootless entry and an emergency shell. `limine.sh` aborts if it finds one.
- `/etc/default/limine` holds Limine settings only: OS name, `ESP_PATH`, UKI/fallback names, boot order, and snapshot limits.
- `/etc/limine-entry-tool.d/*.conf` drop-ins are loaded natively by limine-entry-tool. Legacy `cozy-defaults.conf` and `cozy-uki.conf` are retired on the next refresh; any remaining `KERNEL_CMDLINE` lines are migrated into `/etc/kernel/cmdline` and stripped.
- Hibernation (`resume=`, `resume_offset=`, `rtc_cmos.use_acpi_alarm=1`) and ACPI log level are edited directly in `/etc/kernel/cmdline`, never via drop-ins.
- `install/login/limine.sh` refuses to run from a snapshot and validates `root=`, `rootflags=subvol=`, `rw`, and `rootfstype=` against the mounted root before writing anything.

## Snapshots

- Root btrfs systems get `snapper -c root` config from `default/snapper/root`.
- `limine-snapper-sync` is installed/enabled when available; snapshot boot entries appear under `Snapshots` in the Limine menu.
- Snapshot restore path remains `cozy snapshot restore` -> `limine-snapper-restore`.
- `limine.sh` disables btrfs quota (`btrfs quota disable /`) because full qgroup accounting is a performance drag and snapper works without it.

## Resilience

- `ENABLE_LIMINE_FALLBACK=yes` keeps `/boot/EFI/BOOT/BOOTX64.EFI` current, so the machine can still boot if the firmware loses the `Limine` NVRAM entry.
- `UEFI_BOOT_ORDER=first` puts a newly created Limine entry first in `BootOrder`.
- `limine-install` skips registration when an entry with the same ESP PARTUUID and loader path already exists; it does not repair a stale device path. Use `--repair-efi` for that case.
- Never delete NVRAM entries automatically. The repair path only removes Limine entries whose referenced ESP partition no longer exists on the machine.

## Safety

- Boot changes are risky. Test on a non-critical machine/VM first.
- Do not remove active EFI fallback entries before confirming the new Limine/Cozy entry and generated boot entries.
- After changes, validate: `sudo cat /etc/kernel/cmdline`, `sudo cat /etc/default/limine`, `sudo cat /boot/limine.conf`, `sudo ls /boot/EFI/Linux`, `efibootmgr -v`, and `systemctl is-enabled limine-snapper-sync.service`.
- To confirm a UKI embeds the root command line: `sudo objcopy -O binary --only-section=.cmdline /boot/EFI/Linux/cozy_linux.efi /tmp/cmdline && grep -o 'root=[^ ]*' /tmp/cmdline`.
