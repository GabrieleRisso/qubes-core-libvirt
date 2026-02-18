#!/bin/bash
# Setup script for building patched libvirt packages for Qubes OS 4.3
# Arrow Lake USB fix - https://github.com/Bloged/qubes-core-libvirt
#
# Prerequisites:
# - Run this in a Standalone VM based on Fedora 41 or 42
# - Increase Private Storage to at least 10 GiB
# - Increase System Storage to at least 30 GiB
# - In dom0: qvm-prefs <vm-name> qrexec-timeout 300

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${HOME}/qubes-builder"

echo "========================================"
echo "Qubes Builder Setup for Arrow Lake Fix"
echo "========================================"
echo ""

# Step 1: Install dependencies
echo "[Step 1/6] Installing dependencies..."
if [ -f /etc/fedora-release ]; then
    # Known dependencies for qubes-builderv2 (from dependencies-fedora.txt)
    DEPS="asciidoc createrepo_c devscripts docker gpg m4 mock openssl pacman podman python3-click python3-docker python3-jinja2-cli python3-lxml python3-packaging python3-pathspec python3-podman python3-pyyaml reprepro rpm rpm-sign rsync sequoia-chameleon-gnupg sequoia-sq sequoia-sqv tree git wget curl"
    
    echo "Installing packages (this may take a while)..."
    sudo dnf install -y $DEPS
    
    # Install qubes-gpg-split if in a Qubes VM
    if [ -f /usr/share/qubes/marker-vm ]; then
        sudo dnf install -y qubes-gpg-split || true
    fi
else
    echo "ERROR: This script is designed for Fedora. Please run in a Fedora-based VM."
    exit 1
fi

# Step 2: Setup Docker
echo ""
echo "[Step 2/6] Setting up Docker..."
sudo systemctl enable docker || true
sudo systemctl start docker || true
sudo usermod -aG docker "$USER"

# Step 3: Clone qubes-builderv2 (note: no hyphen between builder and v2)
echo ""
echo "[Step 3/6] Cloning qubes-builderv2..."
if [ -d "$BUILD_DIR" ]; then
    echo "Directory $BUILD_DIR already exists, updating..."
    cd "$BUILD_DIR"
    git pull || true
else
    git clone https://github.com/QubesOS/qubes-builderv2.git "$BUILD_DIR"
    cd "$BUILD_DIR"
fi

# Step 4: Copy builder configuration
echo ""
echo "[Step 4/6] Setting up builder configuration..."
cp "${SCRIPT_DIR}/builder.yml" "${BUILD_DIR}/builder.yml"

# Step 5: Generate Docker image
echo ""
echo "[Step 5/6] Generating Docker container image..."
echo "This will take several minutes on first run..."

# Check if user is in docker group
if groups | grep -q docker; then
    ./tools/generate-container-image.sh docker
else
    echo "Note: You're not in the docker group yet."
    echo "Trying with newgrp..."
    sg docker -c './tools/generate-container-image.sh docker' || {
        echo ""
        echo "ERROR: Docker permission issue. Please run:"
        echo "  newgrp docker"
        echo "Then re-run this script."
        exit 1
    }
fi

# Step 6: Setup patched core-libvirt
echo ""
echo "[Step 6/6] Setting up patched core-libvirt source..."
ARTIFACTS_DIR="${BUILD_DIR}/artifacts/sources"
LIBVIRT_DIR="${ARTIFACTS_DIR}/core-libvirt"

mkdir -p "$ARTIFACTS_DIR"

# Copy the patched source directly
if [ -d "$LIBVIRT_DIR" ]; then
    echo "Removing existing libvirt source..."
    rm -rf "$LIBVIRT_DIR"
fi

echo "Copying patched libvirt source..."
cp -r "${SCRIPT_DIR}/qubes-core-libvirt" "$LIBVIRT_DIR"

echo ""
echo "========================================"
echo "Setup Complete!"
echo "========================================"
echo ""
echo "IMPORTANT: You need to log out and log back in for docker group changes."
echo "Or run: newgrp docker"
echo ""
echo "After that, run the build:"
echo "  cd ${BUILD_DIR}"
echo "  ./qb -c core-libvirt package fetch prep build"
echo ""
echo "Or simply run: ./build-libvirt.sh"
echo ""
echo "After building, RPMs will be in:"
echo "  ${BUILD_DIR}/artifacts/repository/"
echo ""
