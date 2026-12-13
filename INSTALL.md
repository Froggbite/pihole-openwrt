# Install Pi-hole on your OpenWrt router

About 5 minutes. You need:

- A router running **OpenWrt 25.12 or newer** with an internet connection. These packages are built for the `mipsel_24kc` CPU, such as the Linksys EA6350 v4; to check yours, run `apk --print-arch` on the router.
- About **15 MB free flash** and **128 MB RAM**.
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

The installer checks your router, adds the signed Pi-hole package repository, explains what it will change, and asks before changing anything.

**Write down the password** it prints (`Pi-hole dashboard password: ...`).

## 3. Open the dashboard

Go to the address the installer printed, for example **http://192.168.1.1:8080/admin/**, and log in.

Blocking starts on its own once the blocklist has downloaded, about a minute after installing. Your devices need nothing set up, because the router already gives them its DNS. Devices pick up the change the next time they reconnect, or straight away if you toggle their Wi-Fi.

---

## Update

```sh
apk update && apk upgrade pihole pihole-ftl pihole-web
```

Running the installer again does the same. Your settings are kept.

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
| Turn blocking off for 5 minutes | `pihole disable 5m` |
| Restart Pi-hole | `/etc/init.d/pihole restart` |
| Install without being asked | add `-s -- -y` after `sh` |

## If something goes wrong

| Problem | Try |
|---|---|
| Websites stop loading | Within 3 minutes the router answers DNS itself until Pi-hole recovers. Run `/etc/init.d/pihole restart`, then `logread -e pihole` to see why it stopped |
| Ads show up again for a while | Pi-hole stopped answering and the failsafe took over. `logread -e pihole-failsafe` shows when; it switches back on its own |
| The installer can't download the signing key or package lists | Check that the router itself is online: `wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/keys/pihole-openwrt.pem` should print a key |
| `apk update` says UNTRUSTED for the Pi-hole repository | The signing key is missing; run the installer again |
| The dashboard doesn't open | Make sure you used port **8080**, not 80 (that's LuCI) |
| You forgot the password | `pihole setpassword` |
| You want everything back as it was | Run the uninstall command above |

Still stuck? [Open an issue](https://github.com/Froggbite/pihole-openwrt/issues) and include the output of `logread -e pihole`.
