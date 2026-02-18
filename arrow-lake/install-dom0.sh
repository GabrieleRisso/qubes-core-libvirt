#!/bin/bash
# Installation script for dom0
# Run this in dom0 after transferring the built RPMs

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "========================================"
echo "Installing Patched Libvirt in dom0"
echo "========================================"
echo ""

# Check if running in dom0
if [ ! -f /etc/qubes-release ]; then
    echo "WARNING: This script should be run in dom0"
    echo "Continue anyway? (y/N)"
    read -r answer
    if [ "$answer" != "y" ] && [ "$answer" != "Y" ]; then
        exit 1
    fi
fi

# Look for RPMs - check both current dir and built-rpms subdir
RPM_DIR=""
if ls "$SCRIPT_DIR"/*.rpm >/dev/null 2>&1; then
    RPM_DIR="$SCRIPT_DIR"
elif ls "$SCRIPT_DIR/built-rpms"/*.rpm >/dev/null 2>&1; then
    RPM_DIR="$SCRIPT_DIR/built-rpms"
fi

if [ -z "$RPM_DIR" ]; then
    echo "ERROR: No RPM files found in $SCRIPT_DIR or $SCRIPT_DIR/built-rpms"
    echo "Make sure you've copied the built RPMs to this directory"
    exit 1
fi

RPM_COUNT=$(ls "$RPM_DIR"/*.rpm 2>/dev/null | wc -l)
echo "Found $RPM_COUNT RPM files in: $RPM_DIR"
echo ""

# CRITICAL: Check for libvirt-libs
if ls "$RPM_DIR"/libvirt-libs-*.rpm >/dev/null 2>&1; then
    echo "[OK] libvirt-libs package found (CRITICAL - contains the ACS fix)"
else
    echo ""
    echo "!!! WARNING: libvirt-libs RPM NOT FOUND !!!"
    echo ""
    echo "The libvirt-libs package contains the compiled ACS fix for bus 0x80."
    echo "Without it, the patch will NOT take effect."
    echo ""
    echo "Please ensure libvirt-libs-*.rpm is in the directory."
    echo "You may need to copy it from the build artifacts."
    echo ""
    echo "Continue without libvirt-libs? (y/N)"
    read -r answer
    if [ "$answer" != "y" ] && [ "$answer" != "Y" ]; then
        exit 1
    fi
fi

echo ""
echo "The following packages will be installed/upgraded:"
ls "$RPM_DIR"/*.rpm | xargs -n1 basename
echo ""

# Show current version
echo "Current libvirt-libs version:"
rpm -q libvirt-libs 2>/dev/null || echo "  (not installed)"
echo ""

# Backup current packages list
echo "Creating backup of current package versions..."
rpm -qa | grep libvirt > /tmp/libvirt-packages-backup.txt 2>/dev/null || true
echo "Backup saved to /tmp/libvirt-packages-backup.txt"
echo ""

echo "Proceed with installation? (y/N)"
read -r answer
if [ "$answer" != "y" ] && [ "$answer" != "Y" ]; then
    echo "Installation cancelled"
    exit 0
fi

echo ""
echo "Installing packages..."
sudo rpm -Uvh --force "$RPM_DIR"/*.rpm

echo ""
echo "========================================"
echo "Installation Complete!"
echo "========================================"
echo ""

# Verify the patch is compiled in
echo "=== VERIFICATION ==="
echo ""

echo "New libvirt-libs version:"
rpm -q libvirt-libs 2>/dev/null || echo "  (not found!)"
echo ""

echo "Checking if Arrow Lake patch is compiled into libvirt.so..."
LIBVIRT_SO=$(find /usr/lib64 /usr/lib -name "libvirt.so.0*" -not -type l 2>/dev/null | head -1)
if [ -n "$LIBVIRT_SO" ]; then
    if strings "$LIBVIRT_SO" | grep -q "Arrow Lake bus 0x80"; then
        echo "  [OK] Arrow Lake bus 0x80 patch IS present in $LIBVIRT_SO"
    else
        echo "  [FAIL] Arrow Lake patch NOT found in $LIBVIRT_SO"
        echo ""
        echo "  The patch was not compiled into the binary!"
        echo "  This means the build did not properly apply the patch."
        echo "  You need to rebuild the packages."
    fi
else
    echo "  WARNING: Could not find libvirt.so to verify"
fi

echo ""
echo "Restarting libvirt services..."
sudo systemctl restart virtxend 2>/dev/null || echo "  virtxend restart failed (may need reboot)"
sudo systemctl restart libvirtd 2>/dev/null || echo "  libvirtd restart (optional)"

echo ""
echo "=== POST-INSTALL STEPS ==="
echo ""
echo "1. Verify no more 'Failed to find parent device' errors:"
echo "   sudo journalctl -u virtxend --since '1 min ago' | grep -i 'parent device'"
echo ""
echo "2. Attach WiFi to sys-net (use no-strict-reset for bus 0x80 devices):"
echo "   qvm-pci attach sys-net dom0:80_14.3 -o no-strict-reset=True"
echo ""
echo "3. Attach USB controller to sys-usb:"
echo "   qvm-pci attach sys-usb dom0:80_14.0 -o no-strict-reset=True"
echo ""
echo "4. If errors persist, check full verification:"
echo "   strings /usr/lib64/libvirt.so.0* | grep 'Arrow Lake'"
echo "   sudo journalctl -u virtxend -n 50"
echo ""
