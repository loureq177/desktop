#!/bin/sh
# With /var/lib/dgpu/mode "off" (written by `dgpu`) this boot has no NVIDIA GPU: the card
# leaves the PCI bus, so no driver loads for it and it sleeps until the next boot with it.
set -eu
[ "$(cat /var/lib/dgpu/mode 2>/dev/null || true)" = off ] || exit 0
# Removing the PCI device stops both udev's PCI alias load and nvidia-modprobe.
for dev in /sys/bus/pci/devices/*; do
    [ "$(cat "$dev/vendor" 2>/dev/null || true)" = 0x10de ] && echo 1 >"$dev/remove"
done
exit 0
