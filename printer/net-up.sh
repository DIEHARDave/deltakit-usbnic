#!/bin/sh
# deltakit-usbnic-net: make the USB Ethernet adapter the preferred link, with Wi-Fi as
# the automatic fallback. Installed as /usr/local/sbin/deltakit-usbnic-net and run by
# deltakit-usbnic.service.
#
# systemd-networkd already brings the adapter (driver r8152) up by DHCP with default-route
# metric 100. This script:
#   - keeps the multi-homing sysctls set (fail over on link-down, ARP per interface),
#   - raises the wlan0 default route to metric 600 WHILE Ethernet has a carrier, so the
#     metric-100 Ethernet route wins; when the cable is out it leaves Wi-Fi alone.
set -u

WLAN=wlan0
WLAN_METRIC=600
LOG=/var/log/deltakit-usbnic.log

[ -f "$LOG" ] && [ "$(wc -c < "$LOG" 2>/dev/null || echo 0)" -gt 65536 ] && mv "$LOG" "$LOG.old"
exec >>"$LOG" 2>&1
echo "=== $(date) deltakit-usbnic-net start"

set_sysctls() {
	echo 1 > /proc/sys/net/ipv4/conf/all/ignore_routes_with_linkdown 2>/dev/null || true
	echo 1 > /proc/sys/net/ipv4/conf/all/arp_ignore 2>/dev/null || true
	echo 2 > /proc/sys/net/ipv4/conf/all/arp_announce 2>/dev/null || true
}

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

wlan_gateway() {
	ip -4 route show default dev "$WLAN" 2>/dev/null \
		| sed -n 's/.*via \([0-9.][0-9.]*\).*/\1/p' | head -1
}

deprioritize_wlan() {
	# Nothing to do unless wlan0 has a default route that isn't already at our metric.
	defs=$(ip -4 route show default dev "$WLAN" 2>/dev/null)
	[ -n "$defs" ] || return 0
	n=$(printf '%s\n' "$defs" | grep -c 'default')
	ok=$(printf '%s\n' "$defs" | grep -c "metric $WLAN_METRIC")
	[ "$n" -eq 1 ] && [ "$ok" -eq 1 ] && return 0
	gw=$(wlan_gateway)
	[ -n "$gw" ] || return 0
	i=0
	while ip -4 route show default dev "$WLAN" 2>/dev/null | grep -q 'default'; do
		ip route del default dev "$WLAN" 2>/dev/null || break
		i=$((i + 1))
		[ "$i" -gt 8 ] && break
	done
	ip route add default via "$gw" dev "$WLAN" metric "$WLAN_METRIC" 2>/dev/null \
		&& echo "$(date) wlan0 default route -> metric $WLAN_METRIC (via $gw)"
}

set_sysctls
LAST_ETH=
while true; do
	set_sysctls
	ETH=$(eth_iface || true)
	if [ -n "$ETH" ]; then
		[ "$ETH" != "$LAST_ETH" ] && { echo "$(date) adapter: $ETH"; LAST_ETH=$ETH; }
		ip link set "$ETH" up 2>/dev/null || true
		if [ "$(cat "/sys/class/net/$ETH/carrier" 2>/dev/null || echo 0)" = 1 ]; then
			deprioritize_wlan
		fi
	fi
	sleep 10
done
