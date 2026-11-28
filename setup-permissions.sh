#!/bin/bash
# setup-permissions.sh - Set correct permissions for Linux scripts
# Run this after cloning on Linux: bash setup-permissions.sh

echo "Setting executable permissions for Linux scripts..."

chmod +x install-linux.sh
chmod +x app/start-hotspot.sh
chmod +x app/stop-hotspot.sh
chmod +x fsd-mitm 2>/dev/null || true

echo "✓ Permissions set"
echo ""
echo "You can now run:"
echo "  sudo ./install-linux.sh      # Install system"
echo "  sudo make install            # Or use Makefile"
