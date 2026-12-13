# Pi-hole for OpenWrt (Linksys EA6350 v4)

OpenWrt packages that run [Pi-hole](https://pi-hole.net) v6 directly on a router. They are built for the **Linksys EA6350 v4** (MediaTek MT7621, `mipsel_24kc`) on **OpenWrt 25.12.6**, and should also work on other `mipsel_24kc` routers running 25.12.x that have enough RAM.

[![Latest release](https://img.shields.io/github/v/release/Froggbite/pihole-openwrt)](https://github.com/Froggbite/pihole-openwrt/releases/latest)

**[Download the latest release](https://github.com/Froggbite/pihole-openwrt/releases/latest)**, or install it with one command (see [Install](#install)).

| Package | Version | Contents |
|---|---|---|
| `pihole-ftl` | FTL v6.9 | The DNS engine, query database, and web/API server (`/usr/bin/pihole-FTL`) |
| `pihole-web` | web v6.6.1 | The dashboard, served by FTL itself (no PHP and no separate web server) |
| `pihole` | core v6.6 | The `pihole` command, the gravity blocklist updater, and the OpenWrt integration |

## How it works

- **DNS and DHCP:** Pi-hole answers DNS on port 53. dnsmasq keeps doing DHCP with its DNS turned off (`port=0`), and tells clients that the router is their DNS server (DHCP option `6,0.0.0.0`). A DHCP hotplug hook writes client hostnames to `/tmp/hosts/pihole-dhcp`, so names like `laptop.lan` still resolve.
- **Dashboard:** `http://<router>:8080/admin/`. LuCI keeps ports 80 and 443.
- **Storage:** settings (`pihole.toml`) and blocklists (`gravity.db`) live in `/etc/pihole` on flash. Query history (`/tmp/pihole/pihole-FTL.db`, 1 day by default) and logs are in RAM, which spares the flash and is cleared on reboot. Writing queries to `pihole.log` is off by default, because that file is never rotated here; the dashboard's query log reads FTL's database instead.
- **Privileges:** procd runs FTL as the `pihole` user inside a ujail. It gets only four Linux capabilities: binding to low ports, raw sockets, setting its own priority, and changing file ownership. The jail can write only to `/etc/pihole`, `/tmp/pihole`, `/var/log/pihole`, the PID file and `/dev/shm`.
- **Blocklists:** StevenBlack's unified list (~150k domains), updated weekly by cron (Sunday 01:59). Very large lists can exhaust the router's 128 MB of RAM.
- **Upstream DNS:** Quad9 (9.9.9.9) and Cloudflare (1.1.1.1). Change them in the dashboard under Settings → DNS.
- **Updates:** versions are fixed per package release. `pihole -up`, `pihole -r`, `pihole checkout` and `pihole uninstall` print how to use `apk` instead.

## Build

GitHub Actions builds the packages on every push (see [.github/workflows/build.yml](.github/workflows/build.yml)). The `.apk` files appear under the workflow run's **Artifacts**, and are attached to the release when you push a `v*` tag.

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

To install by hand instead, download the `.apk` files from the [latest release](https://github.com/Froggbite/pihole-openwrt/releases/latest) and run `apk add --allow-untrusted ./*.apk`. The first blocklist download starts about 20 seconds after Pi-hole comes up. Its log is `/var/log/pihole/pihole_updateGravity.log`.

## Configure

`/etc/config/pihole` holds the OpenWrt-side settings; run `/etc/init.d/pihole restart` after changing it:

| Option | Default | Meaning |
|---|---|---|
| `enabled` | `1` | Start at boot |
| `web_port` | `8080` | Dashboard port |
| `query_db_days` | `1` | Days of query history kept (in RAM) |
| `dnsmasq_takeover` | `1` | Move DNS from dnsmasq to Pi-hole at install |

Everything else is set in the dashboard or with `pihole-FTL --config`.

## Uninstall

```sh
apk del pihole pihole-web pihole-ftl
```

Removing the packages gives DNS back to dnsmasq and removes the cron job. `/etc/pihole` is left in place; delete it yourself if you no longer want it.

## Untested on hardware

These packages have not been run on the router yet. Check these first:

1. **The FTL build:** Pi-hole doesn't build for MIPS/musl, so the first CI run may hit compile errors.
2. **The jail:** if FTL won't start, `logread -e pihole` shows the error. A missing mount is the most likely cause. To rule out the jail, comment out the `procd_add_jail` and `jail_*` lines in `/etc/init.d/pihole`. Running that way is less secure.
3. **BusyBox tools:** gravity and the `pihole` command were written for GNU tools. `mktemp` is covered by `coreutils-mktemp`. `pihole -t` uses `grep --line-buffered`, which BusyBox lacks. `pihole status` gets `ss` from the `ss` package; `tput` is optional.
4. **Memory:** check `free` after the blocklist download.
