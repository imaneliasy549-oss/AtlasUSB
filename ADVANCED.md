# AtlasUSB 0.0.1 — Windows USB builder for Linux

AtlasUSB is an independent Python 3 CLI for creating and checking Windows x64 UEFI installation media on Linux. It uses GPT, FAT32, `wimlib-imagex`, explicit filesystem mounting, a SHA-256 manifest, and guarded block-device operations. It has no telemetry, no network downloader, and no automatic Windows installation.

## Partition layout

Using an EFI System Partition (ESP) for the entire installer can hide the source volume from Windows Setup.

Version 0.0.1 now defaults to a **single GPT + FAT32 + Microsoft Basic Data** partition. The FAT32 volume remains the removable-media boot filesystem and contains `\EFI\BOOT\BOOTX64.EFI`. Microsoft’s Windows USB guide calls for FAT32 and copying the installation media; UEFI implementations may also boot conforming FAT partitions that do not use the ESP GUID. Firmware compatibility still varies, so real boot must be tested on the target PC.

`--partition-type esp` remains available for advanced testing, but is not recommended for a Windows Setup payload volume because Windows may not expose it as a normal data volume.

### Repair an existing AtlasUSB ESP flash without copying or formatting files

If an existing AtlasUSB flash has one GPT FAT32 partition whose type is ESP, use this command from Linux after closing the file manager and unmounting the USB:

```sh
sudo atlasusb diagnose --device /dev/sdb
sudo atlasusb repair-type --device /dev/sdb --to basic-data
sudo atlasusb verify --device /dev/sdb
```

`repair-type` changes only the GPT partition type GUID between ESP and Microsoft Basic Data (`--to basic-data` is the default; `--to esp` can restore ESP if the target firmware cannot boot Basic Data FAT32). It does **not** format the filesystem or rewrite files. It requires the user to type a confirmation phrase. The operation refuses mounted devices, non-USB disks, multi-partition layouts, non-FAT32 filesystems, and unknown partition types. Afterward, test boot on the target firmware; if that firmware refuses to boot a Basic Data FAT32 removable partition, recreate media with `--partition-type esp` as a compatibility fallback, understanding that Windows Setup may not mount the ESP as a normal volume.

## Install

```sh
sudo apt install ./atlasusb_0.0.1_all.deb
atlasusb --version
atlasusb doctor
atlasusb list
```

Dependencies: Python 3.9+, util-linux, mount, udev, parted, dosfstools, and wimtools (`wimlib-imagex`). No third-party Python packages are required.

## Typical workflow

```sh
ISO='/path/to/windows.iso'
atlasusb list
sudo atlasusb inspect "$ISO" --verify-wim --show-answers --list-images
sudo atlasusb plan "$ISO" --device /dev/sdb --bypass --offline --debloat all --keep-app xbox --timezone 'Iran Standard Time'
sudo atlasusb write "$ISO" --device /dev/sdb --bypass --offline --debloat all --keep-app xbox --timezone 'Iran Standard Time'
sudo atlasusb verify --device /dev/sdb
```

`write` erases the entire selected USB disk and creates a new GPT. It requires typing `ERASE /dev/sdb` interactively; no `--yes` or force flag exists. `--reuse` is only for a single empty FAT32 partition and still requires an explicit confirmation. It does not preserve existing files. For an existing populated ESP flash, use `repair-type`, not `write --reuse`.

Always verify the device path immediately before writing. `/dev/sdX` letters can change after reconnecting devices; `atlasusb list` now also displays `/dev/disk/by-id` aliases when available, and these stable symlinks are accepted by `--device`. Back up the USB first. No safeguards can eliminate all hardware races or user-selection errors.

## Commands

- `list` — list USB disks, partition-table type, mount state, and stable by-id aliases.
- `doctor` — check required host tools and boot mode.
- `inspect ISO` — inspect Windows ISO structure, answer files, and SHA-256.
- `inspect ISO --verify-wim` — verify the boot and install WIM/ESD/SWM archives with wimlib.
- `inspect ISO --list-images` — show edition/index metadata from the install image (including split SWM media).
- `plan ISO --device DEVICE` — perform preflight and hash checks without writing to USB.
- `write ISO --device DEVICE` — create media and verify the resulting files.
- `verify --device DEVICE` — check GPT layout, FAT32, filesystem integrity, manifest hashes, generated XML, and driver payload structure.
- `diagnose --device DEVICE` — explain the GPT partition type and Windows visibility.
- `repair-type --device DEVICE` — change an existing single FAT32 GPT ESP to Microsoft Basic Data without formatting.
- `hash ISO [--sha256 HEX]` — calculate or compare SHA-256.
- `apps` — list the exact optional Windows app groups AtlasUSB can target.
- `preview` — preview generated Autounattend XML or PowerShell cleanup script without touching disks.

## Partition and filesystem options

- `--partition-type basic-data` (default): GPT Microsoft Basic Data GUID + FAT32. This makes the payload partition a normal Windows data volume. UEFI bootability from a Basic Data FAT32 removable partition depends on firmware implementation; UEFI allows some implementations to use conforming FAT partitions without the ESP GUID.
- `--partition-type esp`: GPT EFI System Partition GUID + FAT32. Use only if target firmware refuses Basic Data FAT32. Windows may not assign a normal drive letter to this volume.
- `--label ATLASUSB`: FAT32 volume label, 1–11 simple ASCII characters.
- `--split-size 3800`: split an oversized `install.wim` into SWM parts (valid range 1024–3800 MiB). Existing `install.swm` media is copied as-is.
- FAT32 rejects individual files above 4 GiB; AtlasUSB splits an oversized `install.wim`, and refuses other oversized files it cannot safely split.

## Windows setup customizations

All customizations are opt-in:

- `--bypass` adds experimental LabConfig registry values for TPM, Secure Boot, RAM, and CPU checks. Newer Windows builds may ignore them; CPU instruction requirements and firmware Secure Boot state are not changed.
- `--bypass-check tpm` (repeatable) selects individual checks.
- `--offline` adds experimental BypassNRO/OOBE settings. Disconnect networking during OOBE. Microsoft may change or remove these flows in newer builds.
- `--timezone 'Iran Standard Time'` or `UTC` sets the unattended time zone.
- `--debloat all|balanced|group1,group2` selects the optional app cleanup allowlist; `--keep-app xbox` excludes a group. The cleanup script is best-effort, and packages may be absent, protected, or return after updates. No Defender, Store, Windows Update, Edge, WebView2, core frameworks, services, or user files are targeted.

## Driver injection

`--drivers /path/to/extracted-driver-folder` copies the supplied driver package tree to the root `$WinPEDriver$` folder on the USB. The folder must contain at least one `.inf`; all files are hashed into the manifest. Use extracted, trusted, architecture-appropriate, preferably signed OEM driver packages only.

Important limitation: Microsoft documents `$WinPEDriver$` as a Setup.exe driver-discovery mechanism. It is not a guaranteed solution for a boot-critical storage driver that WinPE needs **before Setup.exe starts**. Such a driver may need to be injected into the appropriate `boot.wim` index or loaded with `drvload`; AtlasUSB 0.0.1 does not modify `boot.wim`.

## Verification and trust

`verify` checks the on-media file inventory and SHA-256 values against the manifest AtlasUSB wrote. This proves that the copied files still match that manifest; it does not prove that the source ISO is authentic, that the manifest is signed, or that firmware can boot the USB. Supply a trusted expected ISO hash with `--sha256` when one is available. Prefer official Microsoft media over third-party AIO images.

## Testing scope

Run unit tests with:

```sh
python3 -m unittest discover -s tests -v
```

The 0.0.1 suite exercises CLI parsing, GPT type selection logic, metadata-repair guardrails, driver collection, XML generation, app allowlists, and file/hash verification. These are unit tests; they do not prove physical USB partitioning, target firmware boot, Windows Setup source discovery, Windows PowerShell execution, or actual installation on a PC. The package must still be field-tested on the target hardware.

## References

- Microsoft: Install Windows from a Flash Drive — FAT32 media and WIM splitting: https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/install-windows-from-a-usb-flash-drive?view=windows-11
- Microsoft: Windows and GPT FAQ — Basic Data GUID and volume visibility: https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/windows-and-gpt-faq?view=windows-11
- UEFI Specification 2.10 — removable FAT media and firmware support for non-ESP FAT partitions: https://uefi.org/specs/UEFI/2.10/13_Protocols_Media_Access.html
- GNU Parted — `msftdata` and `esp` flags: https://www.gnu.org/software/parted/manual/parted.html
- Microsoft: `$WinPEDriver$` driver loading limitations: https://learn.microsoft.com/en-us/troubleshoot/windows-client/setup-upgrade-and-drivers/limitations-dollar-sign-winpedriver-dollar-sign
- Rufus issue log showing GPT + single Microsoft Basic Data + FAT32 Windows media: https://github.com/pbatard/rufus/issues/2093
- wimlib documentation: https://www.wimlib.net/
