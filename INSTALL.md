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

The installer checks your router, downloads the latest release, explains what it will change, and asks before changing anything.

**Write down the password** it prints (`Pi-hole dashboard password: ...`).

## 3. Open the dashboard

Go to the address the installer printed, for example **http://192.168.1.1:8080/admin/**, and log in.

Blocking starts on its own once the blocklist has downloaded, about a minute after installing. Your devices need nothing set up, because the router already gives them its DNS. Devices pick up the change the next time they reconnect, or straight away if you toggle their Wi-Fi.

---

## Update

Run the same command again. It installs the newest release and keeps your settings.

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
| Websites stop loading | Run `/etc/init.d/pihole restart`, then `logread -e pihole` to see why it stopped |
| The installer says "Could not reach GitHub" | Check that the router itself is online: `ping -c 3 github.com` |
| The dashboard doesn't open | Make sure you used port **8080**, not 80 (that's LuCI) |
| You forgot the password | `pihole setpassword` |
| You want everything back as it was | Run the uninstall command above |

Still stuck? [Open an issue](https://github.com/Froggbite/pihole-openwrt/issues) and include the output of `logread -e pihole`.
