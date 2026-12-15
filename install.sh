#!/bin/sh
# deltakit-usbnic installer. Run by DeltaKit Updater as the Klipper user (with sudo),
# or by hand on the printer. Idempotent: safe to re-run on update.
set -eu

REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

if [ "$(id -u)" -eq 0 ]; then
	SUDO=""
elif [ -n "${SUDO_ASKPASS:-}" ]; then
	SUDO="sudo -A"
else
	SUDO="sudo"
fi

KUSER=$(id -un)

# Where Klipper's extras live (the running upstream Klipper on the V400).
KDIR=$(systemctl show -p WorkingDirectory --value klipper 2>/dev/null || true)
[ -n "${KDIR:-}" ] && [ -d "$KDIR/klippy/extras" ] || KDIR=""
[ -n "$KDIR" ] || { [ -d "$HOME/klipper-upstream/klippy/extras" ] && KDIR="$HOME/klipper-upstream"; }
[ -n "$KDIR" ] || { [ -d "$HOME/klipper/klippy/extras" ] && KDIR="$HOME/klipper"; }
[ -n "$KDIR" ] || { echo "deltakit-usbnic: could not find Klipper's klippy/extras folder" >&2; exit 1; }
EXTRAS="$KDIR/klippy/extras"

# The Klipper config folder.
CONFIG_DIR="$HOME/printer_data/config"
[ -d "$CONFIG_DIR" ] || CONFIG_DIR="$HOME/klipper_config/printer_1"
[ -d "$CONFIG_DIR" ] || { echo "deltakit-usbnic: could not find the Klipper config folder" >&2; exit 1; }
PRINTER_CFG="$CONFIG_DIR/printer.cfg"

echo "deltakit-usbnic: user=$KUSER klipper=$KDIR config=$CONFIG_DIR"

# --- system files (root) ---
$SUDO install -m 0755 "$REPO_DIR/printer/net-up.sh"  /usr/local/sbin/deltakit-usbnic-net
$SUDO install -m 0755 "$REPO_DIR/printer/config.sh"  /usr/local/sbin/deltakit-usbnic-config
$SUDO install -m 0755 "$REPO_DIR/printer/status.sh"  /usr/local/sbin/deltakit-usbnic-status
$SUDO install -m 0644 "$REPO_DIR/net/99-deltakit-usbnic.conf" /etc/sysctl.d/99-deltakit-usbnic.conf
$SUDO install -m 0644 "$REPO_DIR/net/deltakit-usbnic.service"  /etc/systemd/system/deltakit-usbnic.service

# sudoers drop-in for the Klipper user (validated by visudo before installing).
tmp_sudo=$(mktemp)
sed "s/__USER__/$KUSER/" "$REPO_DIR/net/deltakit-usbnic.sudoers" > "$tmp_sudo"
if $SUDO visudo -cf "$tmp_sudo" >/dev/null 2>&1; then
	$SUDO install -m 0440 "$tmp_sudo" /etc/sudoers.d/deltakit-usbnic
else
	rm -f "$tmp_sudo"
	echo "deltakit-usbnic: refusing to install a sudoers file that does not pass visudo" >&2
	exit 1
fi
rm -f "$tmp_sudo"

# apply sysctls now
$SUDO sysctl -p /etc/sysctl.d/99-deltakit-usbnic.conf >/dev/null 2>&1 || true

# --- Klipper extra + macros ---
install -m 0644 "$REPO_DIR/klipper/gcode_shell_command.py" "$EXTRAS/gcode_shell_command.py"
install -m 0644 "$REPO_DIR/usbnic.cfg" "$CONFIG_DIR/deltakit-usbnic.cfg"
if ! grep -qE '^\s*\[include deltakit-usbnic\.cfg\]' "$PRINTER_CFG" 2>/dev/null; then
	printf '\n[include deltakit-usbnic.cfg]\n' >> "$PRINTER_CFG"
	echo "deltakit-usbnic: added [include deltakit-usbnic.cfg] to printer.cfg"
fi

# --- networkd profile (default DHCP, metric 100) unless one is already set ---
if [ ! -f /etc/systemd/network/05-deltakit-usbnic-eth0.network ]; then
	$SUDO /usr/local/sbin/deltakit-usbnic-config dhcp || true
fi

# --- services ---
$SUDO systemctl daemon-reload
$SUDO systemctl enable --now deltakit-usbnic.service || true
$SUDO systemctl restart klipper || true

echo "deltakit-usbnic: installed. Plug an Ethernet cable into the USB adapter; it becomes the"
echo "preferred link. Use USBNIC / USBNIC_SET from the console."
