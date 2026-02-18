#!/bin/bash
set -e

echo "========================================"
echo "Building Libvirt with Arrow Lake Patch"
echo "========================================"
echo ""

cd ~/qubes-builder

# Clean any previous build
echo "Cleaning previous build..."
./qb package clean libvirt 2>/dev/null || true

# Create artifacts directory structure
mkdir -p artifacts/sources/core-libvirt

# Copy our patched source to the builder
echo "Copying patched source to builder..."
rm -rf artifacts/sources/core-libvirt/*
cp -r ~/qubes-arrow-lake-build/qubes-core-libvirt/* artifacts/sources/core-libvirt/

# Skip git fetch by marking as already fetched
echo "Configuring builder to use local source..."
mkdir -p artifacts/components/libvirt
touch artifacts/components/libvirt/.fetch-sources

# Build prep (apply patches)
echo ""
echo "Running prep (applying patches)..."
./qb package prep libvirt

# Build the packages
echo ""
echo "Building packages (this will take 15-30 minutes)..."
./qb package build libvirt

# Copy built RPMs
echo ""
echo "Copying built RPMs..."
mkdir -p ~/qubes-arrow-lake-build/built-rpms
cp artifacts/components/libvirt/10.5.0-*/host-fc41/rpm/*.rpm ~/qubes-arrow-lake-build/built-rpms/

echo ""
echo "========================================"
echo "Build Complete!"
echo "========================================"
echo ""
echo "Built RPMs are in: ~/qubes-arrow-lake-build/built-rpms/"
ls -lh ~/qubes-arrow-lake-build/built-rpms/
echo ""
echo "RPM count: $(ls ~/qubes-arrow-lake-build/built-rpms/*.rpm 2>/dev/null | wc -l)"
