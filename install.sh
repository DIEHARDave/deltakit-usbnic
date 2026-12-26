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
# Where DeltaKit's file for plugins' includes exists, the include goes there.
[ ! -f "$CONFIG_DIR/deltakit_plugin_includes.cfg" ] || PRINTER_CFG="$CONFIG_DIR/deltakit_plugin_includes.cfg"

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
# The include must sit before printer.cfg's SAVE_CONFIG block (the trailing
# run of "#*#" lines). DeltaKit Klipper mirrors printer.cfg's [include] lines into
# flsun_klipper_includes.cfg each upstream start, but stops at SAVE_CONFIG, so
# a line appended to the end of the file is silently ignored. Treat any
# existing include as possibly misplaced: drop every copy, then reinsert it
# just above the first "#*#" line (or at the end if there is no SAVE_CONFIG).
INCLUDE_RE='^[[:space:]]*\[include deltakit-usbnic\.cfg\][[:space:]]*$'
# Correctly placed already? (the include appears before any "#*#" line)
if awk '/^#\*#/{exit} /\[include deltakit-usbnic\.cfg\]/{f=1} END{exit !f}' "$PRINTER_CFG" 2>/dev/null; then
	: # include already present ahead of SAVE_CONFIG; nothing to do
else
	tmp_cfg=$(mktemp)
	grep -vE "$INCLUDE_RE" "$PRINTER_CFG" > "$tmp_cfg" || true
	if grep -qE '^#\*#' "$tmp_cfg"; then
		awk 'BEGIN{d=0} /^#\*#/ && !d {print "[include deltakit-usbnic.cfg]"; print ""; d=1} {print}' "$tmp_cfg" > "$tmp_cfg.2"
		cat "$tmp_cfg.2" > "$PRINTER_CFG"
		rm -f "$tmp_cfg.2"
	else
		{ cat "$tmp_cfg"; printf '\n[include deltakit-usbnic.cfg]\n'; } > "$PRINTER_CFG"
	fi
	rm -f "$tmp_cfg"
	echo "deltakit-usbnic: added [include deltakit-usbnic.cfg] to $(basename "$PRINTER_CFG")"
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
