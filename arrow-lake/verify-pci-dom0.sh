#!/bin/bash
# Arrow Lake PCI Verification & Diagnosis for Qubes OS dom0
# Run this in dom0 to check everything is correct

echo "========================================"
echo "Arrow Lake PCI Diagnosis Tool"
echo "========================================"
echo ""

# ============================
# Step 1: System Info
# ============================
echo "=== System Info ==="
echo "Kernel: $(uname -r)"
grep -m1 "model name" /proc/cpuinfo 2>/dev/null | sed 's/model name\s*: /CPU: /'
cat /etc/qubes-release 2>/dev/null || echo "Qubes version: unknown"
echo ""

# ============================
# Step 2: PCIe Root Complexes
# ============================
echo "=== PCIe Root Complexes ==="
ls -d /sys/devices/pci0000:* 2>/dev/null
echo ""

# ============================
# Step 3: Bus 0x80 Devices
# ============================
echo "=== Bus 0x80 Devices (Arrow Lake PCH) ==="
lspci -nn | grep "^80:" 2>/dev/null
if ! lspci -nn | grep -q "^80:"; then
    echo "  No bus 0x80 devices found - this system may not need the Arrow Lake patch"
fi
echo ""

# ============================
# Step 4: Target Devices
# ============================
echo "=== Target Passthrough Devices ==="
echo "WiFi (80:14.3):"
lspci -vvs 80:14.3 2>/dev/null | head -5 || echo "  Not found"
echo ""
echo "USB (80:14.0):"
lspci -vvs 80:14.0 2>/dev/null | head -5 || echo "  Not found"
echo ""

# ============================
# Step 5: Installed Packages
# ============================
echo "=== Installed libvirt Packages ==="
rpm -qa | grep libvirt | sort
echo ""

echo "=== Key Package Versions ==="
echo "libvirt-libs: $(rpm -q libvirt-libs 2>/dev/null || echo 'NOT INSTALLED')"
echo "libvirt-daemon-driver-libxl: $(rpm -q libvirt-daemon-driver-libxl 2>/dev/null || echo 'NOT INSTALLED')"
echo ""

# ============================
# Step 6: CRITICAL - Verify Patch in Binary
# ============================
echo "=== CRITICAL: Patch Verification ==="
LIBVIRT_SO=$(find /usr/lib64 /usr/lib -name "libvirt.so.0.*.*" -not -type l 2>/dev/null | head -1)
if [ -n "$LIBVIRT_SO" ]; then
    echo "Library: $LIBVIRT_SO"
    echo "Size: $(stat -c%s "$LIBVIRT_SO" 2>/dev/null) bytes"
    echo "Modified: $(stat -c%y "$LIBVIRT_SO" 2>/dev/null)"
    echo ""
    
    # Check for ACS patch
    if strings "$LIBVIRT_SO" | grep -q "Arrow Lake bus 0x80"; then
        echo "  [PASS] ACS patch: Arrow Lake bus 0x80 handling IS compiled in"
    else
        echo "  [FAIL] ACS patch: Arrow Lake bus 0x80 handling NOT found in binary"
        echo "         This is the ROOT CAUSE of 'Failed to find parent device' errors"
        echo "         You need to rebuild and reinstall the patched libvirt-libs package"
    fi
    
    # Check for secondary bus reset patch
    if strings "$LIBVIRT_SO" | grep -q "secondary bus reset unavailable"; then
        echo "  [PASS] Reset patch: Bus 0x80 secondary bus reset handling IS compiled in"
    else
        echo "  [INFO] Reset patch: Bus 0x80 secondary bus reset patch not found"
        echo "         You'll need to use no-strict-reset=True when attaching bus 0x80 devices"
    fi
else
    echo "  [ERROR] Could not find libvirt.so library"
fi
echo ""

# ============================
# Step 7: Recent virtxend errors
# ============================
echo "=== Recent virtxend Errors ==="
echo "Last 20 lines from virtxend journal:"
sudo journalctl -u virtxend -n 20 --no-pager 2>/dev/null || echo "  Could not read journal"
echo ""

echo "=== 'Failed to find parent device' Errors (last 100 lines) ==="
sudo journalctl -u virtxend -n 100 --no-pager 2>/dev/null | grep -i "Failed to find parent" || echo "  None found (GOOD!)"
echo ""

# ============================
# Step 8: Current PCI Attachments
# ============================
echo "=== Current PCI Device Status ==="
qvm-pci list 2>/dev/null | grep -E "80_14\.(0|3)" || echo "  Bus 0x80 target devices not found in qvm-pci"
echo ""

echo "=== All Attached Devices ==="
qvm-pci list 2>/dev/null | grep "attached" || echo "  No attached devices"
echo ""

# ============================
# Step 9: IOMMU Groups
# ============================
echo "=== IOMMU Groups for Bus 0x80 Key Devices ==="
for dev_addr in 80:14.0 80:14.3; do
    dev_path="/sys/bus/pci/devices/0000:${dev_addr}"
    if [ -d "$dev_path" ]; then
        iommu=$(readlink -f "$dev_path/iommu_group" 2>/dev/null | xargs basename 2>/dev/null)
        echo "  0000:${dev_addr} -> IOMMU group ${iommu:-unknown}"
        
        # Show other devices in same group
        if [ -d "/sys/kernel/iommu_groups/$iommu/devices" ]; then
            for gdev in /sys/kernel/iommu_groups/$iommu/devices/*; do
                gdev_name=$(basename "$gdev")
                if [ "$gdev_name" != "0000:${dev_addr}" ]; then
                    echo "    (also in group: $gdev_name)"
                fi
            done
        fi
    fi
done
echo ""

# ============================
# Summary & Recommendations
# ============================
echo "========================================"
echo "Summary & Recommendations"
echo "========================================"
echo ""

# Check if patch is applied
if [ -n "$LIBVIRT_SO" ] && strings "$LIBVIRT_SO" | grep -q "Arrow Lake bus 0x80"; then
    echo "[OK] Arrow Lake ACS patch is installed."
    echo ""
    echo "To attach WiFi device to sys-net:"
    echo "  qvm-pci attach sys-net dom0:80_14.3 -o no-strict-reset=True"
    echo ""
    echo "To attach USB controller to sys-usb:"
    echo "  qvm-pci attach sys-usb dom0:80_14.0 -o no-strict-reset=True"
    echo ""
    echo "For persistent attachment, add --persistent flag:"
    echo "  qvm-pci attach --persistent sys-net dom0:80_14.3 -o no-strict-reset=True"
else
    echo "[FAIL] Arrow Lake ACS patch is NOT installed."
    echo ""
    echo "Action needed:"
    echo "  1. Ensure you have the corrected 0019-arrow-lake-usb-fix.patch"
    echo "  2. Rebuild the libvirt packages in your build VM"
    echo "  3. Transfer and install ALL RPMs (especially libvirt-libs)"
    echo "  4. Run: sudo systemctl restart virtxend"
    echo "  5. Run this script again to verify"
fi
echo ""
