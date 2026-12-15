# Pi-hole for OpenWrt

OpenWrt packages that run [Pi-hole](https://pi-hole.net) v6 directly on a router running **OpenWrt 25.12**. They are built for every CPU family OpenWrt 25.12 supports (see [CPU families](#cpu-families)), and tested on a **Linksys EA6350 v4** (MediaTek MT7621, `mipsel_24kc`).

[![Latest release](https://img.shields.io/github/v/release/Froggbite/pihole-openwrt)](https://github.com/Froggbite/pihole-openwrt/releases/latest)

**[Download the latest release](https://github.com/Froggbite/pihole-openwrt/releases/latest)**, or install it with one command (see [Install](#install)).

| Package | Version | Contents |
|---|---|---|
| `pihole-ftl` | FTL v6.9 | The DNS engine, query database, and web/API server (`/usr/bin/pihole-FTL`) |
| `pihole-web` | web v6.6.1 | The dashboard, served by FTL itself (no PHP and no separate web server) |
| `pihole` | core v6.6 | The `pihole` command, the gravity blocklist updater, and the OpenWrt integration |

## How it works

- **DNS and DHCP:** Pi-hole answers DNS on port 53. dnsmasq keeps doing DHCP with its DNS turned off (`port=0`), and tells clients that the router is their DNS server (DHCP option `6,0.0.0.0`). A DHCP hotplug hook writes client hostnames to `/tmp/hosts/pihole-dhcp`, so names like `laptop.lan` still resolve. IPv6 devices are named too: odhcpd writes DHCPv6 lease names to `/tmp/hosts/odhcpd.hosts.<interface>`, and Pi-hole gives addresses a device made up itself (SLAAC, privacy addresses) the name of its IPv4 lease, matched by MAC address through the neighbour table (`resolver.networkNames`). Confirmed on the EA6350 v4: a PC's two self-made IPv6 addresses carried its IPv4 hostname.
- **Dashboard:** `https://<router>:8443/admin/` (self-signed certificate; the browser warns once). `http://<router>:8080/admin/` redirects there. It answers only on the LAN address and localhost. LuCI keeps ports 80 and 443.
- **Storage:** settings (`pihole.toml`) and blocklists (`gravity.db`) live in `/etc/pihole` on flash. Query history (`/tmp/pihole/pihole-FTL.db`, 1 day by default) and logs are in RAM, which spares the flash and is cleared on reboot. Writing queries to `pihole.log` is off by default, because that file is never rotated here; the dashboard's query log reads FTL's database instead. With a USB drive, the blocklists and history move to the drive instead (see USB storage below).
- **Privileges:** procd runs FTL as the `pihole` user inside a ujail. It gets only two Linux capabilities: binding to low ports and setting its own priority. The jail sees only the folders FTL and the blocklist updater need, read-only, and can write only to `/etc/pihole`, `/tmp/pihole`, `/var/log/pihole`, the PID file and `/dev/shm`.
- **System calls (seccomp):** where a list of allowed system calls has been recorded (x86_64 so far, from CI), FTL may make only those; any other call stops it, the DNS failsafe keeps DNS working, and the kernel log names the call. Option `seccomp` turns it off; see [INSTALL.md](INSTALL.md#seccomp-filter).
- **Blocklists:** StevenBlack's unified list (about 91,000 domains), updated weekly by cron (Sunday 01:59). Very large lists can exhaust the router's 128 MB of RAM.
- **Upstream DNS:** Quad9 and Cloudflare over DNS over HTTPS, through `https-dns-proxy` on `127.0.0.1#5053` and `#5054`. DNSSEC is checked. Upstream servers you set in the dashboard (Settings → DNS) are never changed by the package.
- **All LAN DNS through Pi-hole:** the firewall redirects LAN DNS (port 53) to the router, rejects DNS over TLS (port 853) to the internet, and a blocklist of public DNS-over-HTTPS servers ([HaGeZi](https://github.com/hagezi/dns-blocklists)) makes browsers fall back to the router.
- **Update notice:** a daily cron job checks this repository for newer Pi-hole versions; the dashboard shows "update available" when there is one.
- **Updates:** the packages come from a signed apk repository on the `packages` branch (served by raw.githubusercontent.com), so `apk update && apk upgrade pihole pihole-ftl pihole-web` updates Pi-hole (add `luci-app-pihole` if you use the LuCI page). (A bare `apk upgrade` also upgrades all of OpenWrt's packages, which OpenWrt advises against on small routers.) Versions are fixed per release. `pihole -up`, `pihole -r`, `pihole checkout` and `pihole uninstall` print how to use `apk` instead.
- **DNS failsafe:** every minute, a small service (`/etc/init.d/pihole-failsafe`) checks that Pi-hole answers DNS. After 3 failed checks, dnsmasq answers DNS again (without blocking) and Pi-hole keeps running on port 5354. After 5 good checks there, DNS goes back to Pi-hole. Each switch is logged: `logread -e pihole-failsafe`.
- **Firmware upgrades:** a sysupgrade that keeps settings also keeps `/etc/pihole`, the signing key and the repository. On the first boot after it, a hook gives DNS back to dnsmasq and leaves a reinstall reminder at SSH login.

## Build

GitHub Actions builds and tests the packages on every push (see [.github/workflows/build.yml](.github/workflows/build.yml)):

- **Checks:** the scripts' tests on OpenWrt's own tools, in an OpenWrt container. A package whose files changed since the last release must have a new `PKG_RELEASE`, or routers would never be offered it.
- **Build:** the packages all routers share, and one engine per group of compatible CPUs (see [CPU families](#cpu-families)), with the OpenWrt SDK. Each part is cached under a fingerprint of its files and only rebuilt when they change. The parts are then combined and signed, and files, signature and dependencies are checked for every architecture against its own OpenWrt repositories.
- **Install test:** OpenWrt is booted in a container (procd, netifd, dnsmasq, firewall, rpcd), and the x86_64 build is installed there the way a router would: the last release first, then an upgrade to the new build. It checks that Pi-hole answers DNS from its jail as the `pihole` user, blocks a denied domain, serves the dashboard and LuCI status, keeps settings and device groups through the upgrade, hands DNS to dnsmasq when stopped (failsafe) or switched off, and gives DNS back on uninstall. It runs with the seccomp filter enforced, then records the system calls in trace mode and fails if one is missing from the x86_64 list.
- **Release** (a `v*` tag): reuses `main`'s build of the same commit when it passed all of the above, attaches one archive per engine (`pihole-openwrt-<tag>-<engine>.tar.gz`, with `SHA256SUMS`; the release notes say which architecture needs which), and replaces the apk repository on the `packages` branch, which only ever holds the newest release.

To build locally with an OpenWrt 25.12.6 SDK (`ramips/mt7621`), add this repo as a feed:

```sh
echo "src-link pihole /path/to/pihole-openwrt" >> feeds.conf.default
./scripts/feeds update -a && ./scripts/feeds install -a
make package/pihole/compile V=s
```

## Install

On the router, run:

```sh
wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh | sh
```

**[INSTALL.md](INSTALL.md)** walks through it step by step, with updating, uninstalling and troubleshooting.

To install by hand instead, add the repository and key yourself (see `add_repository` in `install.sh`), or download your CPU family's archive from the [latest release](https://github.com/Froggbite/pihole-openwrt/releases/latest), unpack it and run `apk add --allow-untrusted ./*.apk` (unsigned this way, and without updates through `apk upgrade`). The first blocklist download starts about 20 seconds after Pi-hole comes up. Its log is `/var/log/pihole/pihole_updateGravity.log`.

## Configure

### LuCI page

If the router has LuCI, the installer adds `luci-app-pihole`: **Services → Pi-hole** in the router's web interface, with two pages.

- **Overview:** a coloured banner says what Pi-hole is doing (blocking on, paused with a countdown, off, or not answering) and offers the control that fits: pause blocking (30 s, 5 min, 15 min, 1 h, a number of minutes you choose, or until turned back on), turn it back on, turn Pi-hole on, or restart it. Cards show today's queries, the share blocked, the domains on the blocklists and free memory. Allow and Block first look the domain up and show what they found: whether it exists on the internet (asked past Pi-hole, so a blocked name still shows), which blocklists or own-list entries hold it, and whether Pi-hole blocks it today. Then they confirm, or explain why the change would do nothing (e.g. a domain on the allowlist cannot be blocked: the allowlist always wins). **Update blocklists now** shows its progress in a pop-up. A **Today** panel has four views: **Activity** (queries and blocked queries per 10 minutes over 24 hours, with a query scale and hour marks; pointing at a bar shows its blocked, cached and internet counts, and unusual 10-minute slots, with more than 3× the usual traffic or a much higher blocked share, are marked and listed with the reason), **Recently blocked** (the last 10, each with Allow), **Devices** (queries, blocked and share blocked per device) and **How DNS was answered** (blocked, from the router's memory, or asked on the internet, with each internet server's average answer time, rated fast, normal or slow). It also opens the Pi-hole dashboard, and restarts or turns off Pi-hole. Restart and Turn off ask first, because DNS pauses for a few seconds.
- **Groups:** give chosen devices their own blocking, see Device groups below.
- **USB storage:** set up a USB drive for the blocklists and query history, see USB storage below.
- **Settings:** the options below, grouped as Pi-hole and failsafe, Privacy and security, Dashboard access, and History and updates.

The pages talk to Pi-hole through a small rpcd backend (`/usr/libexec/rpcd/luci.pihole`) that logs in to Pi-hole's API on the router with Pi-hole's own CLI password; that password never reaches the browser.

### Hardware detection

The install looks at the router first and sets itself up to match, in two steps like OpenWrt does: it records the facts, then fills in settings from them. It never changes a setting you already have.

- **Memory and flash** choose the `full` or the `small` profile. The small one starts with a shorter blocklist (OISD small, about 69,000 domains).
- **Below 128 MB of RAM** the installer warns and asks first. Pi-hole ran on a bare, emulated 64 MB router, but with 2 to 6 MB of memory to spare during the install and blocklist updates, and once almost none, so on a real one with Wi-Fi it may run out. Without a question (`-y`), it needs `--low-memory`. Updates are not affected.
- **The main network** is found by what it does, not only by the name `lan`. The dashboard address, DNS redirect and firewall rules follow it. If it is not clear which network is yours, the installer asks, or name it with `sh -s -- --lan NAME`.
- **Other networks with DHCP**, such as a guest network, are told to use the router for DNS too.
- **A router that cannot run Pi-hole** (too little memory, or a kernel without process isolation) is refused before anything is changed.
- **A USB drive** is only mentioned. Nothing on it is touched during the install.

`/usr/libexec/pihole/detect` shows what was found (also in LuCI under Settings → This router). After a hardware or network change, `/usr/libexec/pihole/detect apply --again` replaces the detected settings; then run `/etc/init.d/pihole restart`. This does not change your blocklists.

### Settings

`/etc/config/pihole` holds the OpenWrt-side settings. Save & Apply in LuCI applies them; after editing the file by hand, run `/etc/init.d/pihole restart`:

| Option | Default | Meaning |
|---|---|---|
| `enabled` | `1` | Pi-hole on. Off (`0`): the router's dnsmasq answers DNS, without blocking |
| `web_port` | `8080` | Dashboard port |
| `query_db_days` | `1` | Days of query history kept in RAM (without a USB drive) |
| `profile` | detected | `full` or `small`, see Hardware detection above |
| `lan_network` | detected | The main network's name in `/etc/config/network` |
| `usb` | `0` | Blocklists and query history on a USB drive (set up in LuCI; package `pihole-usb`) |
| `usb_history_days` | `30` | Days of query history kept on the USB drive |
| `dnsmasq_takeover` | `1` | Move DNS from dnsmasq to Pi-hole at install |
| `failsafe` | `1` | Let dnsmasq answer DNS while Pi-hole is down |
| `force_dns` | `1` | Redirect LAN DNS to Pi-hole, block DNS over TLS and DNS-over-HTTPS servers |
| `encrypted_dns` | `1` | Ask Quad9 and Cloudflare over HTTPS (https-dns-proxy) |
| `dnssec` | `1` | Check DNSSEC signatures |
| `seccomp` | `1` | Restrict FTL to its recorded system calls (where a list exists) |
| `web_lan_only` | `1` | Dashboard only on the LAN address and localhost |
| `web_https` | `1` | Dashboard over HTTPS on 8443; `web_port` redirects to it |
| `update_notice` | `1` | Daily check for newer packaged Pi-hole versions |

Everything else is set in the dashboard or with `pihole-FTL --config`.

### Device groups

Devices can get their own blocking: stricter lists for children's tablets, or none for a work laptop or a TV whose app breaks. In LuCI, **Services → Pi-hole → Groups**:

- **Add group** offers starting points:
  - **Strict:** the normal lists plus adult and gambling;
  - **Unfiltered:** no blocking;
  - **Guest network:** a whole network; only offered when the router has a network besides LAN;
  - an empty group.
- **Each group** chooses whether the normal blocklists apply, and which extra lists it adds: ready-made Adult content (~77k domains), Gambling (~7k), Social media (~4k) and HaGeZi Pro (~234k; best with a USB drive), plus any blocklist addresses you paste.
- **Members:** devices are ticked from the router's DHCP leases, or added by MAC address. A whole network (for example a guest Wi-Fi network you add later) can be a member too. A device can be in one group; devices in no group keep the normal blocking.

**How it's applied:** Save & Apply stores the groups in `/etc/config/pihole` (`config group` sections) and applies them to Pi-hole through its API, straight away and without a restart. New lists are downloaded with a blocklist update. In Pi-hole they appear as groups named `openwrt-<id>`, and as clients and blocklists with comments starting `OpenWrt:`. They are re-applied on every Pi-hole start, so changes to them in the dashboard are undone. Groups, clients and lists you make in the dashboard yourself are left alone; a list of yours that a LuCI group also uses only gains or loses that group.

**What's matched:** a device is matched by its MAC address, which also covers its IPv6 addresses. A phone that picks a new private Wi-Fi address after a reset has to be ticked again. In an unfiltered group nothing is blocked, not even encrypted-DNS servers or your own block entries.

Without LuCI: edit the `config group` sections (example in `/etc/config/pihole`), then run `/usr/libexec/pihole/groups apply`.

### USB storage

The router's flash has room for the standard blocklist (about 91,000 domains) and a few small extra ones, and the query history lives in RAM for a day. A USB drive removes both limits. In LuCI, **Services → Pi-hole → Settings → USB storage**:

1. **Install USB support:** the `pihole-usb` package, with the USB storage and ext4 drivers and the formatting tool (about 1.5 MB of flash).
2. **Erase and use for Pi-hole:** the drive is erased and formatted as ext4 (whole drive, label `pihole`), mounted at `/mnt/pihole`, and Pi-hole's blocklists (`gravity.db`, its backups and the list cache) and query history move to `/mnt/pihole/pihole`. History is kept for 30 days (`usb_history_days`). Drives holding other data are never reused: choose a drive you can erase.

What happens when:

- **The drive is missing or fails** (unplugged, not detected at boot, or turned read-only after disk errors): Pi-hole starts with the copy of the blocklists on the flash, from before the drive was set up, and keeps history in RAM. Blocklist updates are paused, so large lists cannot fill the flash. The Overview page says so. Allow and block entries made while on the drive are not in that copy.
- **The drive comes back:** within a minute, Pi-hole switches back to it (the DNS failsafe service checks every minute).
- **Stop using:** the blocklists are copied back to the flash if they fit with 2 MB to spare (otherwise the older flash copy stays), and the history moves to RAM if it uses less than a quarter of the free memory. **Stop using and eject** also unmounts the drive, so it can be unplugged safely.
- **Firmware upgrades:** `/etc/config/pihole` and `/etc/config/fstab` are kept, and the installer reinstalls `pihole-usb` when USB storage was in use, so Pi-hole is back on the drive after reinstalling.

Without LuCI: `/usr/libexec/pihole/usb list | status | format sdX | use sdX | release [--eject]`.

## Uninstall

```sh
apk del luci-app-pihole pihole pihole-web pihole-ftl
```

(Leave out `luci-app-pihole` if it isn't installed.)

Removing the packages gives DNS back to dnsmasq and removes the cron jobs. `/etc/pihole` is left in place; delete it yourself if you no longer want it.

## CPU families

The packages work on every package architecture of OpenWrt 25.12 (35 of them, from `aarch64_cortex-a53` to `x86_64`). `pihole`, `pihole-web`, `pihole-usb` and `luci-app-pihole` are the same files for all routers. Only the engine, `pihole-ftl`, is machine code, so it is built for 18 groups of compatible CPUs; [.github/engines](.github/engines) lists which architecture uses which. Each architecture has its own folder in the repository with the right engine in it, and the installer picks the folder from `/etc/apk/arch`.

- **Checked for each architecture:** whenever an engine is built, CI installs it with that architecture's own OpenWrt libraries and runs it under QEMU emulation of such a CPU. If the engine still cannot run on your router, the install says so and leaves DNS with dnsmasq.
- **New architectures:** the list is read from OpenWrt's download server on each build. One that is in no group stops the build until it is added.
- **USB storage:** `pihole-usb` cannot be installed on `arm_cortex-a7_vfpv4` (Microchip SAMA7), whose kernel has no USB storage support.
- **ARMv4 and ARMv5:** these need a small FTL patch, because their atomic operations go through the Linux kernel's helper.

Tested on a real router: **`mipsel_24kc`** (Linksys EA6350 v4). `x86_64` is also installed and used in the install test, but no other family has run on real hardware yet. The installer says so on those routers. Please [open an issue](https://github.com/Froggbite/pihole-openwrt/issues) with how it went on yours.

Pi-hole needs about 15 MB of free flash and 128 MB of RAM, or 64 MB at your own risk (see [INSTALL.md](INSTALL.md)), so many small routers cannot run it yet, whatever their CPU.

## Tested so far

Confirmed on a Linksys EA6350 v4 with OpenWrt 25.12.6: the build, the jail, the DNS takeover, the dashboard, DHCP hostnames, `pihole status`, the signed repository, the DNS failsafe (fallback and recovery), the DNS redirect over IPv4, the encrypted upstream, DNSSEC, the HTTPS dashboard and blocklist updates from the dashboard inside the jail.

Not yet confirmed on hardware:

1. **v1.3.0:** the LuCI page, switching Pi-hole off and on (`enabled`), and the DNS redirect over IPv6.
2. **Firmware upgrades:** `sysupgrade -l | grep -E 'pihole|apk'` shows what would be kept. A real upgrade has not been tried.
3. **`pihole -t`:** uses `grep --line-buffered`, which BusyBox lacks.
4. **Memory:** check `free` after the blocklist download.
