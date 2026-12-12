# Pi-hole v6 on OpenWrt (Linksys EA6350 v4, ipq40xx/generic)

Untested on hardware. Only the router-side installer has been exercised (stubbed sqlite, see "Verified").

## Layout
- `pihole-ftl/`  FTL v6.9 daemon, init script, first-boot config, `pihole-gravity-install`
- `pihole-web/`  Web UI v6.6.1 (static + Lua pages, served by FTL)
- `tools/pihole-gravity-sync`  runs on a *host* with Pi-hole; builds and pushes gravity.db

## Build
Use the SDK matching your running release (target ipq40xx/generic).
    cp -r pihole-ftl pihole-web <sdk>/package/
    make menuconfig                      # Network > IP Addresses and Names > pihole-ftl, pihole-web
    make package/pihole-ftl/compile V=s
    make package/pihole-web/compile V=s
    make package/pihole-ftl/check FIXUP=1 ; make package/pihole-web/check FIXUP=1   # pins PKG_HASH
Install the resulting .ipk/.apk files (opkg or apk, depending on release).

## After install
- Web UI: http://<router>:8080/admin/ (port = `web_port` in /etc/config/pihole). LuCI stays on 80.
- Set the admin password: `pihole-FTL --config webserver.api.password 'your-password'`
- DNS: FTL listens on 53; dnsmasq moves to 127.0.0.1:5335 (DHCP unchanged) and is FTL's upstream.
- Put `data_dir` on USB (e.g. /mnt/sda1/pihole) before first start if you can.

## Blocklists (gravity.db)
The router never runs `pihole -g`. The web UI's "Update Gravity" button will fail; use the host instead.
1. Run Pi-hole (Docker or native) on a PC/NAS and manage adlists, groups and allow/deny entries THERE.
   The router's gravity.db is overwritten on every push, including any lists edited on the router.
2. Install `tools/pihole-gravity-sync` on that host, copy the .conf.example to /etc/pihole-gravity-sync.conf.
3. Give the host an SSH key on the router (`ssh-copy-id root@router`), then test:
       pihole-gravity-sync --dry-run
       pihole-gravity-sync
4. Cron: `17 4 * * * /usr/local/bin/pihole-gravity-sync`

Safeguards: integrity_check, minimum entry count, sha256 over the wire, schema-version match,
previous DB kept as gravity.db.prev and restored if FTL fails to start. Each push restarts FTL
(a few seconds without DNS). Keep host and router on the same FTL version.

## Verified vs. not
Verified: shell syntax; installer logic for good file, wrong checksum, corrupt file, too few entries,
version mismatch (+ --force), bad option.
Not verified: the FTL/web compile, `pihole-FTL --config` key names, `no-daemon`, ssh push end to end,
FTL restart/rollback on real hardware, web UI page behaviour without Core scripts.

## Recovery if DNS is down
    uci delete dhcp.@dnsmasq[0].port && uci commit dhcp && /etc/init.d/dnsmasq restart
