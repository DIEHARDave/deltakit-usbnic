#!/bin/sh
# deltakit-usbnic-status: show the USB Ethernet adapter's link, speed, address and
# mode. Installed as /usr/local/sbin/deltakit-usbnic-status; read-only, runs as the
# Klipper user (no sudo). Shown by the USBNIC macro.
set -u

NETFILE=/etc/systemd/network/05-deltakit-usbnic-eth0.network

eth_iface() {
	for d in /sys/class/net/*; do
		[ -e "$d" ] || continue
		drv=$(readlink -f "$d/device/driver" 2>/dev/null) || continue
		if [ "${drv##*/}" = r8152 ]; then
			basename "$d"
			return 0
		fi
	done
	return 1
}

ETH=$(eth_iface) || { echo "USB NIC: no RTL815x adapter found (not plugged in)."; exit 0; }

carrier=$(cat "/sys/class/net/$ETH/carrier" 2>/dev/null || echo 0)
oper=$(cat "/sys/class/net/$ETH/operstate" 2>/dev/null || echo unknown)
speed=$(cat "/sys/class/net/$ETH/speed" 2>/dev/null || echo "?")

if [ -f "$NETFILE" ]; then
	if grep -q '^Address=' "$NETFILE"; then
		mode="static ($(grep -m1 '^Address=' "$NETFILE" | cut -d= -f2))"
	else
		mode="dhcp"
	fi
else
	mode="dhcp (stock netplan)"
fi

addr=$(ip -4 -o addr show dev "$ETH" 2>/dev/null | awk '{print $4}' | tr '\n' ' ')
[ -n "$addr" ] || addr="(none)"
defr=$(ip -4 route show default dev "$ETH" 2>/dev/null | head -1)
[ -n "$defr" ] || defr="(no default route via $ETH)"
waddr=$(ip -4 -o addr show dev wlan0 2>/dev/null | awk '{print $4}' | tr '\n' ' ')

echo "USB NIC ($ETH):"
if [ "$carrier" = 1 ]; then
	echo "  link: up, ${speed} Mbps"
else
	echo "  link: no cable ($oper)"
fi
echo "  mode: $mode"
echo "  address: $addr"
echo "  default: $defr"
echo "  wi-fi (wlan0): ${waddr:-(none)}"
