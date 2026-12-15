#!/bin/sh
# deltakit-usbnic-config: write the systemd-networkd profile for the USB Ethernet
# adapter and apply it. Installed as /usr/local/sbin/deltakit-usbnic-config and run
# as root (through the sudoers drop-in) by the USBNIC_SET macro.
#
# Usage:
#   deltakit-usbnic-config dhcp
#   deltakit-usbnic-config static <ADDRESS/prefix> [GATEWAY|-] [DNS,csv|-]
#
# Every argument is validated before anything is written.
set -eu

NETFILE=/etc/systemd/network/05-deltakit-usbnic-eth0.network
METRIC=100

fail() { echo "USBNIC_SET: $1" >&2; exit 1; }

is_ipv4() {
	# a.b.c.d, each octet 0-255
	case "$1" in
		*[!0-9.]* | *..* | .* | *.) return 1 ;;
	esac
	oldifs=$IFS; IFS=.; set -- $1; IFS=$oldifs
	[ $# -eq 4 ] || return 1
	for o in "$@"; do
		[ -n "$o" ] || return 1
		[ "$o" -ge 0 ] 2>/dev/null && [ "$o" -le 255 ] || return 1
	done
	return 0
}

is_cidr() {
	case "$1" in
		*/*) ;;
		*) return 1 ;;
	esac
	ip=${1%/*}; pfx=${1#*/}
	is_ipv4 "$ip" || return 1
	case "$pfx" in
		*[!0-9]* | "") return 1 ;;
	esac
	[ "$pfx" -ge 0 ] && [ "$pfx" -le 32 ] || return 1
	return 0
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

MODE=${1:-}
[ -n "$MODE" ] || fail "no mode given (use dhcp or static)"

ETH=$(eth_iface) || fail "no RTL815x USB Ethernet adapter found (is it plugged in?)"

tmp=$(mktemp) || fail "could not create a temp file"
trap 'rm -f "$tmp"' EXIT

case "$MODE" in
	dhcp)
		cat > "$tmp" <<-EOF
			# Managed by deltakit-usbnic. Edit with the USBNIC_SET macro.
			[Match]
			Driver=r8152

			[Network]
			DHCP=ipv4
			LLDP=no
			IPv6AcceptRA=no

			[DHCPv4]
			RouteMetric=$METRIC
			UseDomains=yes

			[Link]
			RequiredForOnline=no
		EOF
		;;
	static)
		ADDRESS=${2:-}
		GATEWAY=${3:--}
		DNS=${4:--}
		[ -n "$ADDRESS" ] || fail "static mode needs ADDRESS=a.b.c.d/nn"
		is_cidr "$ADDRESS" || fail "bad ADDRESS '$ADDRESS' (want a.b.c.d/nn)"
		gw_line=
		if [ "$GATEWAY" != "-" ] && [ -n "$GATEWAY" ]; then
			is_ipv4 "$GATEWAY" || fail "bad GATEWAY '$GATEWAY'"
		else
			GATEWAY=
		fi
		dns_lines=
		if [ "$DNS" != "-" ] && [ -n "$DNS" ]; then
			oldifs=$IFS; IFS=,; set -- $DNS; IFS=$oldifs
			for s in "$@"; do
				[ -n "$s" ] || continue
				is_ipv4 "$s" || fail "bad DNS server '$s'"
				dns_lines="${dns_lines}DNS=$s
"
			done
		fi
		{
			echo "# Managed by deltakit-usbnic. Edit with the USBNIC_SET macro."
			echo "[Match]"
			echo "Driver=r8152"
			echo
			echo "[Network]"
			echo "Address=$ADDRESS"
			[ -n "$GATEWAY" ] && echo "Gateway=$GATEWAY"
			printf '%s' "$dns_lines"
			echo "LLDP=no"
			echo "IPv6AcceptRA=no"
			echo
			echo "[Link]"
			echo "RequiredForOnline=no"
			if [ -n "$GATEWAY" ]; then
				echo
				echo "[Route]"
				echo "Gateway=$GATEWAY"
				echo "Metric=$METRIC"
			fi
		} > "$tmp"
		;;
	*)
		fail "unknown mode '$MODE' (use dhcp or static)"
		;;
esac

install -m 0644 "$tmp" "$NETFILE"
networkctl reload 2>/dev/null || systemctl reload systemd-networkd 2>/dev/null || true
networkctl reconfigure "$ETH" 2>/dev/null || true

echo "USB NIC set to $MODE on $ETH."
if [ "$MODE" = static ]; then
	echo "  address $ADDRESS${GATEWAY:+ gateway $GATEWAY}"
	echo "  if your browser is on Ethernet, reconnect at the new address."
fi
