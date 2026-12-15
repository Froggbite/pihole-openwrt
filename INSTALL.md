# Install Pi-hole on your OpenWrt router

About 5 minutes. You need:

- A router running **OpenWrt 25.12 or newer** with an internet connection. The packages work on every CPU family OpenWrt 25.12 supports; only `mipsel_24kc` (such as the Linksys EA6350 v4) is tested on a real router so far, and the installer tells you when yours is not.
- About **15 MB free flash** and **128 MB RAM**. On a 64 MB router the installer asks first, because Pi-hole may run out of memory there.
- An SSH connection to the router (on Windows, use the Terminal app or PuTTY).

## 1. Connect to the router

```sh
ssh root@192.168.1.1
```

Use your router's address if it isn't `192.168.1.1`.

## 2. Run the installer

```sh
wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh | sh
```

The installer checks your router (memory, flash, network layout) and picks settings that fit, adds the signed Pi-hole package repository, explains what it will change, and asks before changing anything.

**Write down the password** it prints (`Pi-hole dashboard password: ...`).

## 3. Open the dashboard

Go to the address the installer printed, for example **https://192.168.1.1:8443/admin/**, and log in. The router makes its own certificate, so the browser warns the first time ("Your connection is not private" or similar): choose **Advanced → Continue**. The old address with port 8080 forwards there.

In the router's own web interface (LuCI), **Services → Pi-hole** shows the status and lets you pause blocking, update the blocklists and change settings without SSH.

Blocking starts on its own once the blocklist has downloaded, about a minute after installing. Your devices need nothing set up, because the router already gives them its DNS. Devices pick up the change the next time they reconnect, or straight away if you toggle their Wi-Fi.

### Optional: different blocking for some devices

In LuCI, open **Services → Pi-hole → Groups**, choose for example **Strict** or **Unfiltered**, click **Add group**, tick the devices, and click **Save & Apply**. Devices in no group keep the normal blocking.

### Optional: keep Pi-hole's data on a USB drive

With a USB drive in the router's USB port, much larger blocklists fit and the query history is kept for 30 days, also across restarts. In LuCI, open **Services → Pi-hole → Settings**, click **Install USB support**, then **Erase and use for Pi-hole** next to the drive. The drive is erased, so use one without anything you need on it. If the drive is ever missing, Pi-hole carries on with the blocklists it had before.

---

## Update

Run the install command from step 2 again. Your settings are kept. By hand:

```sh
apk update && apk upgrade pihole pihole-ftl pihole-web luci-app-pihole
```

(Leave out `luci-app-pihole` if your router has no LuCI. Add `pihole-usb` if you use a USB drive for Pi-hole.)

## After a firmware upgrade

Upgrading OpenWrt removes Pi-hole's packages. If you keep settings during the upgrade (the default), your Pi-hole settings, blocklists and password are kept, and the router answers DNS itself until you reinstall. When you next log in over SSH, it reminds you to run the install command again.

## Uninstall

```sh
wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh | sh -s -- uninstall
```

The router goes back to handling DNS itself. The installer asks whether to keep your Pi-hole settings.

## Handy commands

| To | Run |
|---|---|
| See if it's working | `pihole status` |
| Change the dashboard password | `pihole setpassword` |
| Refresh blocklists now | `pihole -g` |
| Turn blocking off for 5 minutes | LuCI: Services → Pi-hole → Pause blocking |
| Switch Pi-hole off (router answers DNS) | `uci set pihole.main.enabled=0 && uci commit pihole && /etc/init.d/pihole restart` |
| Restart Pi-hole | `/etc/init.d/pihole restart` |
| See what was detected about the router | `/usr/libexec/pihole/detect` |
| Install on a main network not called `lan` | add `-s -- --lan NAME` after `sh` (only if the installer cannot tell) |
| Install without being asked | add `-s -- -y` after `sh` |

## seccomp filter

A seccomp filter limits which system calls Pi-hole may make, which makes a security hole in it much harder to use. It is on by default where a list of allowed calls has been recorded and tested: so far **x86_64** (recorded in CI); **mipsel_24kc** follows once a recording from a real router is in. Other CPU families run without it. The log says `seccomp filter active` when Pi-hole starts with it.

If Pi-hole hits a call that is not on the list, it is stopped (the DNS failsafe keeps the internet working, without blocking) and the kernel log names the call:

```sh
dmesg | grep type=1326                       # syscall=<number> is the blocked call
uci set pihole.main.seccomp=0 && uci commit pihole && /etc/init.d/pihole restart   # run without the filter
```

Please report the line in an issue. The switch is also in LuCI: **Services → Pi-hole → Settings → Restrict system calls**.

### Record a list (new CPU family, or to complete one)

Recording needs the `procd-seccomp` package (`apk add procd-seccomp`; it does not exist for every CPU family).

```sh
/etc/init.d/pihole trace          # Pi-hole restarts and records its system calls
```

Then use Pi-hole normally for about a day:
- open the dashboard, browse its pages, and run **Tools → Update Gravity** once;
- in LuCI, open Pi-hole's Overview, Settings and Groups pages and save a group;
- run `pihole deny example.org` and `pihole allow example.org`;
- let a device connect (a new DHCP lease).

Then stop the recording and look at the file:

```sh
/etc/init.d/pihole restart        # back to normal; the recording is saved
cat /etc/pihole/seccomp-trace.json
```

Send that file's contents (it only lists system call names) in an issue. While recording, Pi-hole runs without its jail and as root, so don't leave it in trace mode longer than needed.

## If something goes wrong

| Problem | Try |
|---|---|
| Websites stop loading | Within 3 minutes the router answers DNS itself until Pi-hole recovers. Run `/etc/init.d/pihole restart`, then `logread -e pihole` to see why it stopped |
| Ads show up again for a while | Pi-hole stopped answering and the failsafe took over. `logread -e pihole-failsafe` shows when; it switches back on its own |
| The installer can't download the signing key or package lists | Check that the router itself is online: `wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/keys/pihole-openwrt.pem` should print a key |
| `apk update` says UNTRUSTED for the Pi-hole repository | The signing key is missing; run the installer again |
| The dashboard doesn't open | Use **https://** and port **8443** from a device on the LAN (not 80 or 443, which are LuCI). Just after a reboot, wait a minute: Pi-hole restarts once the LAN is up |
| A device ignores Pi-hole (ads still show on it) | It may use encrypted DNS to a server not on the blocklist yet; turn off "secure DNS" in its browser or settings |
| Services → Pi-hole is missing in LuCI, or its numbers stay "–" | Log out of LuCI and back in. If it still shows "Stopped", run `/etc/init.d/pihole restart`, then `logread -e pihole` |
| You want the old behaviour back for one feature | Set its option to `0` in `/etc/config/pihole` (see the README), then `/etc/init.d/pihole restart` |
| You forgot the password | `pihole setpassword` |
| You want everything back as it was | Run the uninstall command above |

Still stuck? [Open an issue](https://github.com/Froggbite/pihole-openwrt/issues) and include the output of `logread -e pihole`.
