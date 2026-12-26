# deltakit-usbnic

> **Parts:** the printers, boards, readers and other gear that go with this project are listed at [projects.die-hard.net/gear](https://projects.die-hard.net/gear) (Amazon affiliate links).

Wired Ethernet for the **FLSun V400 (Speeder Pad)** through a USB adapter based on the
Realtek **RTL8152/8153/8156** family, preferred over Wi-Fi with automatic failover. Wi-Fi
keeps working alongside it.

Unlike the Creator 5 version ([C5_USBNIC](https://github.com/DIEHARDave/C5_USBNIC)), **no kernel
module is built**: the V400's stock kernel already has the driver built in
(`CONFIG_USB_RTL8152=y`), and `systemd-networkd` already brings the adapter up by DHCP. This
plugin adds what the stock image does not: Ethernet is made the preferred link, Wi-Fi is the
automatic fallback, a fixed address can be set, and two console commands show and change the
settings.

Tested on a FLSun V400 (Speeder Pad image V1.4, kernel 4.9.191, Ubuntu 20.04 armhf) running
DeltaKit.

## Requirements

- A FLSun V400 running [DeltaKit](https://github.com/DIEHARDave/deltakit-updater) (DeltaKit
  Klipper, Moonraker and Updater).
- An RTL8152/8153/8156-based USB Ethernet adapter. The driver is built into the V400 kernel,
  so the adapter works as soon as it is plugged in; nothing else is needed. Adapters based on
  other chips (ASIX AX88179, CDC-ECM, etc.) are **not** supported: those drivers are not built
  into the V400 kernel.

## Install

The V400 is the only printer this plugin is offered on. Add it from Mainsail or Fluidd by
running `ENABLE_PLUGIN NAME=deltakit_usbnic` in the console, or edit
`deltakit_plugins.cfg` and set `deltakit_usbnic: yes`. DeltaKit Updater clones the repo, runs
`install.sh`, and the adapter is ready; plug a cable in and it takes over as the primary link.

`DISABLE_PLUGIN NAME=deltakit_usbnic` removes it and hands `eth0` back to the stock netplan
DHCP (so a cable still works, just without the preferred-link/static behaviour).

## Console commands

- `USBNIC` shows the adapter's link, speed, address and mode.
- `USBNIC_SET MODE=static ADDRESS=10.0.1.50/24 GATEWAY=10.0.1.1 DNS=10.0.1.1,1.1.1.1`
  gives Ethernet a fixed address. The prefix defaults to `/24`; `GATEWAY` and `DNS` are
  optional. `USBNIC_SET MODE=dhcp` goes back to DHCP. The setting is written to
  `/etc/systemd/network/05-deltakit-usbnic-eth0.network` and applied right away; if your
  browser is connected through Ethernet, reconnect at the new address (Wi-Fi keeps its own
  address throughout).

## How it behaves

- **Ethernet is preferred while its cable is connected.** `systemd-networkd` gives the
  Ethernet default route metric 100; a small boot service raises the Wi-Fi default route to
  metric 600 whenever Ethernet has a carrier, so Ethernet wins.
- **Automatic failover.** `net.ipv4.conf.all.ignore_routes_with_linkdown=1` is enabled, so
  unplugging the cable (or Wi-Fi dropping) falls back to the other link instead of sending
  traffic into a dead one.
- **One subnet, two links.** `arp_ignore=1` / `arp_announce=2`: each address is answered only
  on its own interface. Give the adapter a DHCP reservation, or a static address, for a
  predictable IP.
- **DNS** is handled by `systemd-resolved`, which merges the servers from both links; nothing
  edits `/etc/resolv.conf`.
- Moonraker, Mainsail, Fluidd and the HelixScreen remote screen all listen on every address,
  so they are reachable over Ethernet with no port forwarding.

## How the console commands reach the system

Klipper has no way to run a shell command on its own, so the plugin ships the community
`gcode_shell_command` extra (`klipper/gcode_shell_command.py`, GPL-3.0) and copies it into the
running Klipper's `klippy/extras/`. `USBNIC` runs a read-only status script as the Klipper
user. `USBNIC_SET` has to write a network file and reconfigure the link, which needs root, so
`install.sh` adds a `sudoers` drop-in (`/etc/sudoers.d/deltakit-usbnic`) that lets the Klipper
user run **only** `/usr/local/sbin/deltakit-usbnic-config` as root, with no password. That
script validates every argument (address, gateway and DNS must be well-formed) before writing
anything.

## What it installs

| Path | Purpose |
| --- | --- |
| `/etc/systemd/network/05-deltakit-usbnic-eth0.network` | networkd profile for the adapter (DHCP, route metric 100, or a static address) |
| `/etc/sysctl.d/99-deltakit-usbnic.conf` | `ignore_routes_with_linkdown`, `arp_ignore`, `arp_announce` |
| `/etc/systemd/system/deltakit-usbnic.service` + `/usr/local/sbin/deltakit-usbnic-net` | boot service: sysctls, Wi-Fi deprioritised while Ethernet is up |
| `/usr/local/sbin/deltakit-usbnic-config`, `deltakit-usbnic-status` | the helpers behind `USBNIC_SET` / `USBNIC` |
| `/etc/sudoers.d/deltakit-usbnic` | lets the Klipper user run the config helper as root |
| `<klipper>/klippy/extras/gcode_shell_command.py` | the shell-command extra |
| `<config>/deltakit-usbnic.cfg` + `[include ...]` in `printer.cfg` (or `deltakit_plugin_includes.cfg`) | the `USBNIC` / `USBNIC_SET` macros |

Log: `/var/log/deltakit-usbnic.log` on the printer.

## Notes

- Use at your own risk; this changes a printer with heaters and moving parts, and it changes
  how the printer is reached on the network. Load or change it while the printer is idle.
- Only the RTL815x adapter is supported, because only its driver is in the V400 kernel. A
  different chip would need its driver compiled for the 4.9.191 kernel, like the Creator 5
  build does.

## License

GPL-3.0-only. The bundled `gcode_shell_command.py` is the community Klipper extra, under the
same license as Klipper.
