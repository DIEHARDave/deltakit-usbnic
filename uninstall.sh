#!/bin/sh
# deltakit-usbnic uninstaller. Run by DeltaKit Updater on removal, or by hand.
# Hands eth0 back to the stock netplan DHCP; leaves Wi-Fi as it is.
set -u

if [ "$(id -u)" -eq 0 ]; then
	SUDO=""
elif [ -n "${SUDO_ASKPASS:-}" ]; then
	SUDO="sudo -A"
else
	SUDO="sudo"
fi

CONFIG_DIR="$HOME/printer_data/config"
[ -d "$CONFIG_DIR" ] || CONFIG_DIR="$HOME/klipper_config/printer_1"
PRINTER_CFG="$CONFIG_DIR/printer.cfg"

# stop the boot service
$SUDO systemctl disable --now deltakit-usbnic.service 2>/dev/null || true

# find the adapter before we remove its profile, to reconfigure it afterwards
ETH=""
for d in /sys/class/net/*; do
	[ -e "$d" ] || continue
	drv=$(readlink -f "$d/device/driver" 2>/dev/null) || continue
	[ "${drv##*/}" = r8152 ] && { ETH=$(basename "$d"); break; }
done

$SUDO rm -f \
	/etc/systemd/network/05-deltakit-usbnic-eth0.network \
	/etc/sysctl.d/99-deltakit-usbnic.conf \
	/etc/systemd/system/deltakit-usbnic.service \
	/etc/sudoers.d/deltakit-usbnic \
	/usr/local/sbin/deltakit-usbnic-net \
	/usr/local/sbin/deltakit-usbnic-config \
	/usr/local/sbin/deltakit-usbnic-status

$SUDO systemctl daemon-reload 2>/dev/null || true

# remove the Klipper include + cfg (leave gcode_shell_command.py: other plugins may use it)
for cfg in "$PRINTER_CFG" "$CONFIG_DIR/deltakit_plugin_includes.cfg"; do
	[ -f "$cfg" ] || continue
	sed -i '/^\s*\[include deltakit-usbnic\.cfg\]\s*$/d' "$cfg" 2>/dev/null || true
done
rm -f "$CONFIG_DIR/deltakit-usbnic.cfg"

# back to stock netplan DHCP for the adapter
$SUDO networkctl reload 2>/dev/null || true
[ -n "$ETH" ] && $SUDO networkctl reconfigure "$ETH" 2>/dev/null || true

$SUDO systemctl restart klipper 2>/dev/null || true

echo "deltakit-usbnic: removed. The USB adapter falls back to stock DHCP (metric 1024)."
