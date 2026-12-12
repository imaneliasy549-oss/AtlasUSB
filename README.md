# AtlasUSB · Create a bootable Windows USB on Linux or Windows

**0.0.2** · x64 UEFI · GPT / FAT32 · Keyboard navigation · [راهنمای فارسی](README.fa.md)

Turn a local Windows 10 or Windows 11 x64 ISO into a USB installer. Pick a drive, choose the ISO and preview the layout. AtlasUSB can split an oversized install.wim and check copied files with SHA-256.

> **Creating media erases every partition on the selected disk.** Back it up, unplug unrelated drives and keep the ISO and AtlasUSB on the computer. External USB hard drives may also appear. Use a trusted ISO. Test boot on your target PC.

## Start here

Download the source with **Code → Download ZIP** and extract it first.

### Windows 10 / 11 (experimental)

Double-click **AtlasUSB.exe** and accept the administrator prompt. Uses Windows PowerShell 5.1 and DISM. If Windows blocks the downloaded script, review its contents and check the file's Properties for an Unblock option only if you trust it. Keep space for a temporary copy of large WIM files.

### Linux (Debian / Ubuntu)

With the packaged installer, open a terminal in its folder and run:

```sh
sudo apt install ./atlasusb_0.0.2_all.deb
sudo atlasusb
```

From a source ZIP, open a terminal inside the extracted folder:

```sh
sudo apt install python3 util-linux mount udev parted dosfstools wimtools
sudo python3 atlasusb
```

In Disks, unmount each USB volume while keeping the device connected. Disable automatic mounting temporarily if the desktop mounts fresh partitions during creation.

## Make your first installer

1. Connect a spare USB drive (16 GB recommended). Use **↑ ↓** and **Enter**. **Esc** returns to the previous menu or home.
2. Select **Preview USB plan**. Match the size, model and serial, then choose your ISO. Linux starts in Downloads and supports browsing folders. Windows opens the system file picker.
3. Choose **Create Windows USB**, repeat the selection and review the erase warning. **Cancel** is selected by default. Choose **ERASE** only after checking the drive.
4. Keep the terminal open through copying and verification. Wait for **SUCCESS**. If interrupted, treat the USB as incomplete.
5. Safely eject the drive and select its UEFI entry in the target PC's boot menu. Reaching Setup is enough for a boot check. Exit before installing if you're only testing.

## Platform differences

| Feature | Linux | Windows |
| --- | --- | --- |
| Preview, create, ISO SHA-256 | Yes | Yes |
| Large install.wim | wimlib | DISM staging before erase |
| FAT32 volume | Uses available drive | Up to 30 GiB, remainder unallocated |
| Verification | Remount and read manifest | Compare each copy to source |
| Later manifest check, GPT repair, driver folder | [Advanced Linux guide](ADVANCED.md) | Unavailable |

Windows requires a USB serial and unique ID. Both paths require at least 8 GB and sufficient free capacity. Large ESD files at or above 4 GiB are unsupported. Linux distributions as installer images, legacy BIOS and ARM64 are outside this release.

## Testing and feedback

Linux tests run with `python3 -m unittest discover -s tests -v`. Build the Debian package with `sh package.sh`. Windows filter tests use `.\AtlasUSB.ps1 -SelfTest`. CI checks use simulated disks. Windows execution and physical USB boot are pending validation.

When reporting a problem, include host OS, ISO edition, USB capacity, failure stage and exact error. Redact serial numbers and personal file paths. Never attach a Windows ISO.
