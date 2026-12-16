#!/bin/bash
set -e

REPO="No1-design/MacPilot"
APP_NAME="MacPilot.app"
INSTALL_DIR="/Applications"
TMP_DIR=$(mktemp -d)

echo "Downloading MacPilot..."
curl -fsSL "https://github.com/$REPO/releases/latest/download/MacPilot.dmg" -o "$TMP_DIR/MacPilot.dmg"

echo "Mounting installer..."
MOUNT_POINT=$(hdiutil attach "$TMP_DIR/MacPilot.dmg" -nobrowse | grep "/Volumes/" | awk -F'\t' '{print $NF}')

echo "Installing to $INSTALL_DIR..."
rm -rf "$INSTALL_DIR/$APP_NAME"
cp -R "$MOUNT_POINT/$APP_NAME" "$INSTALL_DIR/$APP_NAME"

echo "Unmounting and cleaning up..."
hdiutil detach "$MOUNT_POINT" -quiet
rm -rf "$TMP_DIR"

# Remove Gatekeeper quarantine attribute so it opens cleanly without right-clicking
xattr -cr "$INSTALL_DIR/$APP_NAME"

echo "MacPilot installed! Launching..."
open "$INSTALL_DIR/$APP_NAME"
