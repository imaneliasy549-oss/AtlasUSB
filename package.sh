#!/bin/sh
set -eu
cd "$(dirname "$0")"
version=$(python3 atlasusb --version)
stage=$(mktemp -d)
chmod 755 "$stage"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/DEBIAN"
install -Dm755 atlasusb "$stage/usr/bin/atlasusb"
cat > "$stage/DEBIAN/control" <<CONTROL
Package: atlasusb
Version: $version
Architecture: all
Maintainer: AtlasUSB <285795882+imaneliasy549-oss@users.noreply.github.com>
Depends: python3 (>= 3.9), util-linux, mount, udev, parted, dosfstools, wimtools
Section: utils
Priority: optional
Description: Interactive Windows x64 UEFI installer USB builder
CONTROL
dpkg-deb --root-owner-group -Zxz --build "$stage" "atlasusb_${version}_all.deb"
