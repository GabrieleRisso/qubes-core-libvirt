# Qubes OS 4.3 Arrow Lake Libvirt Patches

This folder contains everything needed to build patched libvirt packages for Intel Arrow Lake (Core Ultra 200 series) support in Qubes OS 4.3.

## Problem

Intel Arrow Lake processors use PCI bus 0x80 for integrated PCH devices (USB controllers, WiFi, audio, etc.). The complex PCH topology confuses libvirt's parent device detection, causing "Failed to find parent device" errors in **two** places:

1. **ACS checks** during device enumeration (prevents passthrough entirely)
2. **Secondary bus reset** during device attachment (prevents device reset)

Both must be handled for successful PCI passthrough of bus 0x80 devices.

## Solution

The patch (`0019-arrow-lake-usb-fix.patch`) modifies `src/util/virpci.c` in two locations:

1. **`virPCIDeviceIsBehindSwitchLackingACS()`** - Treats bus 0x80 like bus 0x00 for ACS checking purposes
2. **`virPCIDeviceTrySecondaryBusReset()`** - Gracefully handles missing parent bridges for bus 0x80 devices (returns failure without error, allowing fallback to other reset methods)

Additionally, `no-strict-reset=True` is required when attaching bus 0x80 devices since secondary bus reset is not possible without a parent bridge.

## Prerequisites

1. **Qubes OS 4.3** (tested on 4.3-rc4)
2. **Build VM Requirements:**
   - Create a **Standalone VM** based on Fedora 41 or 42 template
   - Set Private Storage to **at least 10 GiB**
   - Set System Storage to **at least 30 GiB**
   - In dom0, increase qrexec timeout:
     ```
     qvm-prefs <builder-vm-name> qrexec-timeout 300
     ```

## Contents

- `qubes-core-libvirt/` - Bloged's patched core-libvirt repository (arrow-lake branch)
- `builder.yml` - Qubes Builder v2 configuration file
- `setup-builder.sh` - Setup script for the build environment
- `build-libvirt.sh` - Build script for the packages
- `install-dom0.sh` - Installation script for dom0 (with verification)
- `verify-pci-dom0.sh` - Comprehensive diagnosis tool for dom0
- `fix-qubes-utils-dom0.sh` - Fix for qvm-pci command (if needed)

## Your Devices (Arrow Lake bus 0x80)

Based on your system's `lspci` output:

| Device | Description | Target VM |
|--------|-------------|-----------|
| 80:14.0 | USB 3.x xHCI Controller | sys-usb |
| 80:14.3 | Arrow Lake-S PCH CNVi WiFi | sys-net |
| 80:14.5 | Non-VGA unclassified device | - |
| 80:15.x | I2C/Serial Controllers | dom0 |
| 80:16.0 | HECI Communication controller | dom0 |
| 80:19.x | I2C Controllers | dom0 |
| 80:1c.0 | PCIe Root Port → SD card reader | - |
| 80:1c.6 | PCIe Root Port → RTL8125 Ethernet | sys-net (already working) |
| 80:1d.0 | PCIe Root Port → NVMe SSD | - |
| 80:1f.3 | Audio | sys-audio (optional) |
| 80:1f.4 | SMBus Controller | dom0 |
| 80:1f.5 | SPI Controller | dom0 |

## Build Instructions

### Step 1: Transfer to Build VM

```bash
# In dom0
qvm-copy-to-vm <builder-vm-name> /path/to/qubes-arrow-lake-build
```

### Step 2: Setup Build Environment

In the builder VM:

```bash
cd ~/QubesIncoming/dom0/qubes-arrow-lake-build
chmod +x *.sh
./setup-builder.sh
```

**Important:** After setup, log out and log back in (or run `newgrp docker`) for docker group changes to take effect.

### Step 3: Build Packages

```bash
./build-libvirt.sh
```

This will take 15-30 minutes. The built RPMs will be copied to `built-rpms/` directory.

### Step 4: Transfer to dom0

```bash
# In dom0, use tar to copy from builder VM:
qvm-run --pass-io <builder-vm> 'tar czf - -C ~/QubesIncoming/dom0/qubes-arrow-lake-build/built-rpms .' > ~/arrow-lake-rpms.tar.gz
mkdir -p ~/arrow-lake-rpms && cd ~/arrow-lake-rpms
tar xzf ~/arrow-lake-rpms.tar.gz
```

### Step 5: Install in dom0

```bash
cd ~/arrow-lake-rpms
sudo rpm -Uvh --force *.rpm
sudo systemctl restart virtxend
```

### Step 6: Verify the patch is compiled in

```bash
# This is the DEFINITIVE test - checks if the patch is in the binary
strings /usr/lib64/libvirt.so.0* | grep "Arrow Lake"
```

If you see output like `Arrow Lake bus 0x80 device, treating as root bus for ACS check`, the patch is active. If no output, the patch was not compiled in and you need to rebuild.

### Step 7: Attach devices

```bash
# Attach WiFi to sys-net (MUST use no-strict-reset for bus 0x80 devices)
qvm-pci attach sys-net dom0:80_14.3 -o no-strict-reset=True

# Attach USB controller to sys-usb
qvm-pci attach sys-usb dom0:80_14.0 -o no-strict-reset=True

# For persistent attachment (survives reboot):
qvm-pci attach --persistent sys-net dom0:80_14.3 -o no-strict-reset=True
qvm-pci attach --persistent sys-usb dom0:80_14.0 -o no-strict-reset=True
```

## Critical Package: libvirt-libs

The `libvirt-libs` package contains `libvirt.so` where the ACS fix lives. **This is the most important package to install.** Without it, the patch has no effect even if other libvirt packages are updated.

## RPMs to Install

All built RPMs should be installed, but the critical ones are (matching Bloged's forum post):

- **`libvirt-libs-*.rpm`** (CRITICAL - contains the ACS/reset fix)
- `libvirt-daemon-common-*.rpm`
- `libvirt-daemon-driver-interface-*.rpm`
- `libvirt-daemon-driver-libxl-*.rpm`
- `libvirt-daemon-driver-nodedev-*.rpm`
- `libvirt-daemon-lock-*.rpm`
- `libvirt-daemon-plugin-lockd-*.rpm`
- `libvirt-daemon-proxy-*.rpm`
- `libvirt-daemon-xen-*.rpm`
- `libvirt-daemon-*.rpm`
- `libvirt-client-*.rpm`
- `python3-libvirt-*.rpm`

## Troubleshooting

### "Failed to find parent device" still appears after installing

1. **Verify the patch is compiled in:**
   ```bash
   strings /usr/lib64/libvirt.so.0* | grep "Arrow Lake"
   ```
   If no output → the patch was NOT compiled in. Rebuild with the corrected patch.

2. **Verify libvirt-libs is the patched version:**
   ```bash
   rpm -q libvirt-libs
   ```
   The version should be newer than the stock Qubes package (e.g., `2.1.fc41` vs `2.fc41`).

3. **Run the full diagnostic:**
   ```bash
   ./verify-pci-dom0.sh
   ```

### qvm-pci fails with assertion error

If `qvm-pci` fails with an assertion in `sbdf_to_path`, run:
```bash
./fix-qubes-utils-dom0.sh
sudo systemctl restart qubesd
```

### Device attachment fails even with patch

Bus 0x80 devices cannot be reset via secondary bus reset (no parent bridge). You **must** use `no-strict-reset=True`:
```bash
qvm-pci attach sys-net dom0:80_14.3 -o no-strict-reset=True
```

### "Active devices on bus" error during reset

If you see errors like `Active 0000:80:19.1 devices on bus with 0000:80:14.0, not doing bus reset`, this is because other devices (I2C controllers, etc.) share bus 0x80 with your target device. This is expected on Arrow Lake. The `no-strict-reset=True` flag bypasses this.

### Alternative: Hide PCI devices from dom0 at boot

Instead of using `no-strict-reset`, you can hide bus 0x80 USB controllers from dom0 at boot using the kernel parameter:
```
rd.qubes.hide_pci=80:14.0
```
Add this to your GRUB/Xen kernel command line. This prevents dom0 from loading drivers for the device, so no reset is needed when passing it through. **Warning:** If your keyboard/mouse is on that USB controller, you will lose input until sys-usb starts.

### Docker permission denied

Run `newgrp docker` or log out and back in after setup.

## References

- [Qubes OS Forum Discussion](https://forum.qubes-os.org/t/arrow-lake-igpu-support-external-monitors-usb-c-not-working/)
- [Bloged's Repository](https://github.com/Bloged/qubes-core-libvirt/tree/arrow-lake)
- [Qubes Issue #10393](https://github.com/QubesOS/qubes-issues/issues/10393)

## Credits

- **Bloged** - Original patch author and forum contributor
- Forum contributors: weird_pci, bertrand, topperharly, remedy

## License

Patches follow the same license as libvirt (LGPL v2.1+).
