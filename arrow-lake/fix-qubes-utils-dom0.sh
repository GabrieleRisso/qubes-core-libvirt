#!/bin/bash
# Fix for qvm-pci failing on Arrow Lake systems
# Run this in dom0 AFTER installing the patched libvirt
#
# This script patches /usr/lib/python3.13/site-packages/qubes/utils.py
# to handle the Arrow Lake bus 0x80 topology
#
# BACKUP is created automatically

set -e

# Find the qubes utils.py file
UTILS_FILE=""
for pyver in 3.13 3.12 3.11; do
    candidate="/usr/lib/python${pyver}/site-packages/qubes/utils.py"
    if [ -f "$candidate" ]; then
        UTILS_FILE="$candidate"
        break
    fi
done

echo "========================================"
echo "Arrow Lake qvm-pci Fix for Qubes utils.py"
echo "========================================"
echo ""

if [ -z "$UTILS_FILE" ]; then
    echo "ERROR: Cannot find qubes/utils.py"
    echo "Searched in /usr/lib/python3.{11,12,13}/site-packages/qubes/"
    exit 1
fi

echo "Found: $UTILS_FILE"
echo ""

# Check if already patched
if grep -q "ARROW_LAKE" "$UTILS_FILE" 2>/dev/null; then
    echo "File appears to already be patched (contains ARROW_LAKE reference)"
    echo "Skipping patch."
    exit 0
fi

# Create backup
BACKUP_FILE="${UTILS_FILE}.backup-$(date +%Y%m%d%H%M%S)"
echo "Creating backup: $BACKUP_FILE"
sudo cp "$UTILS_FILE" "$BACKUP_FILE"

# Check for sbdf_to_path function
echo ""
echo "Checking for sbdf_to_path function..."
if grep -q "def sbdf_to_path" "$UTILS_FILE"; then
    echo "Found sbdf_to_path function"
else
    echo "WARNING: sbdf_to_path function not found"
    echo "This fix may not be needed for your version of Qubes."
    echo "Try attaching the device first without this fix."
    exit 0
fi

echo ""
echo "This fix will modify the sbdf_to_path function to handle Arrow Lake's"
echo "bus 0x80 as a root bus (similar to bus 0x00)."
echo ""
echo "Apply fix? (y/N)"
read -r answer
if [ "$answer" != "y" ] && [ "$answer" != "Y" ]; then
    echo "Fix cancelled. Backup preserved at: $BACKUP_FILE"
    exit 0
fi

# Apply the fix using Python - note: unquoted heredoc so $UTILS_FILE expands
echo ""
echo "Applying fix..."

sudo python3 << PYTHON_SCRIPT
import re

utils_file = "$UTILS_FILE"

with open(utils_file, 'r') as f:
    content = f.read()

# Arrow Lake fix: Add root bus list constant and modify bus check
arrow_lake_fix = '''
    # Arrow Lake (Intel Core Ultra 200 series) fix:
    # Bus 0x80 is a second PCIe Root Complex for PCH devices
    # These devices have no parent bridge, similar to bus 0x00
    ARROW_LAKE_ROOT_BUSES = [0x00, 0x80]
'''

modified = False

# Check if we can find the function
if 'def sbdf_to_path' in content:
    # Try to add the fix after the function docstring
    pattern = r'(def sbdf_to_path\([^)]*\)[^:]*:)'
    match = re.search(pattern, content)
    if match:
        # Find where to insert - after any docstring
        func_start = match.end()
        docstring_pattern = r'"""[^"]*"""'
        docstring_match = re.search(docstring_pattern, content[func_start:], re.DOTALL)
        if docstring_match:
            insert_pos = func_start + docstring_match.end()
        else:
            insert_pos = func_start

        if 'ARROW_LAKE_ROOT_BUSES' not in content:
            content = content[:insert_pos] + arrow_lake_fix + content[insert_pos:]
            modified = True
            print("Added Arrow Lake root bus constant")

# Fix bus_offset assertion to handle bus 0x80
old_assertion = 'assert int(bridge_match["bus"], 16) >= bus_offset'
new_assertion = """# Arrow Lake fix: skip assertion for root-like buses (0x00, 0x80)
    if int(bridge_match["bus"], 16) not in ARROW_LAKE_ROOT_BUSES:
        assert int(bridge_match["bus"], 16) >= bus_offset"""

if old_assertion in content:
    content = content.replace(old_assertion, new_assertion)
    modified = True
    print("Fixed bus_offset assertion")

# Also fix any 'if bus == 0:' pattern to include 0x80
old_bus_check = 'if bus == 0:'
new_bus_check = 'if bus in ARROW_LAKE_ROOT_BUSES:'

if old_bus_check in content and 'ARROW_LAKE_ROOT_BUSES' in content:
    content = content.replace(old_bus_check, new_bus_check, 1)
    modified = True
    print("Fixed bus == 0 check to include bus 0x80")

if modified:
    with open(utils_file, 'w') as f:
        f.write(content)
    print("File updated successfully")
else:
    print("WARNING: Could not find expected patterns to modify")
    print("The file structure may have changed. Manual editing may be required.")
    print("Look for 'if bus == 0:' in the sbdf_to_path function")
    print("and change it to include bus 0x80")
PYTHON_SCRIPT

echo ""
echo "========================================"
echo "Fix Applied"
echo "========================================"
echo ""
echo "Backup saved at: $BACKUP_FILE"
echo ""
echo "To restore original file:"
echo "  sudo cp $BACKUP_FILE $UTILS_FILE"
echo ""
echo "Restart qubesd to apply changes:"
echo "  sudo systemctl restart qubesd"
echo ""
echo "Then verify:"
echo "  qvm-pci list"
echo ""
