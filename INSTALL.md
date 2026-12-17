# Install Pi-hole on your OpenWrt router

This guide takes you from nothing to a working Pi-hole in about 10 minutes. You don't need any experience: each step says where to type, what to paste and what you should see.

**Already comfortable with SSH?** Run this on the router, then go to [step 4](#step-4-choose-your-own-password):

```sh
wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh | sh
```

**On this page:** [Before you start](#before-you-start) · [Install](#step-1-open-a-terminal-on-your-computer) · [Everyday tasks](#everyday-tasks) · [Update](#update) · [Firmware upgrades](#after-a-firmware-upgrade) · [Uninstall](#uninstall) · [If something goes wrong](#if-something-goes-wrong)

## Before you start

You need:

- **A router that already runs OpenWrt 25.12**, with a working internet connection. This guide does not cover putting OpenWrt on a router.
- **Its password**, the same one you use for the router's own web pages (LuCI).
- **About 15 MB of free storage and 128 MB of memory** on the router. The installer checks this for you. With 64 MB it asks first, because Pi-hole may run out of memory there.
- **A computer** connected to the router, by cable or Wi-Fi.

Only the `mipsel_24kc` CPU family (such as the Linksys EA6350 v4) has been tested on a real router so far. Others are built and tested automatically, and the installer tells you if yours is one of them.

**Two rules for pasting:**

1. Paste **one grey box at a time**, press Enter, and wait until the router is ready for the next command. It is ready when the last line ends in `#`.
2. Paste everything in the box, and nothing else. The button at the right of each box copies it.

## Step 1: Open a terminal on your computer

A terminal is a window where you type commands instead of clicking.

- **Windows:** press the Start button, type `Terminal` and open it (on older versions, type `PowerShell`).
- **Mac:** press Cmd + Space, type `Terminal` and press Enter.
- **Linux:** open the app called Terminal or Console.

To paste: **Ctrl + V** on Windows, **Cmd + V** on Mac, **Ctrl + Shift + V** on Linux. On Windows, a right click also works.

## Step 2: Connect to the router

**On your computer**, paste this and press Enter:

```sh
ssh root@192.168.1.1
```

`192.168.1.1` is the usual address. If you open your router's web pages at another address, use that one instead.

- **The first time**, it asks `Are you sure you want to continue connecting`. Type `yes` and press Enter.
- **Then it asks for the password.** Nothing shows while you type or paste it, not even dots. That is normal. Press Enter when you are done.

**You should see** the word OpenWrt in large letters, and a last line like this:

```text
root@OpenWrt:~#
```

Everything you type in this window now runs **on the router**. Keep it open.

<details>
<summary>It doesn't connect, or I don't know the address</summary>

Find the address **on your computer**, in a new terminal window.

Windows (look for "Default Gateway"):

```sh
ipconfig
```

Mac (look for "gateway"):

```sh
route -n get default
```

Linux (the address after "via"):

```sh
ip route show default
```

Then connect with `ssh root@` followed by that address.

- **`Permission denied`:** the password is wrong. It is the router's password, not your Wi-Fi password.
- **`Connection refused` or `timed out`:** the address is wrong, your computer is on another network (such as a guest network), or SSH is switched off. In LuCI, see **System → Administration → SSH Access**.

</details>

## Step 3: Run the installer

**On the router**, paste this line **by itself** and press Enter:

```sh
wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh | sh
```

The installer first checks your router, picks settings that fit it and shows what it will change. **You should see** something like this:

```text
==> Checking this router
    ✓ Linksys EA6350 v4, OpenWrt 25.12.6 (mipsel_24kc)
    ✓ 115 MB RAM, 21 MB free flash: full profile
    ✓ Main network: lan (192.168.1.1)
```

A router with 128 MB shows a little less, because the system keeps some for itself. Lines with `!` are remarks; lines with `✗` mean it stopped, and say why.

Then it asks:

```text
Install Pi-hole now? [y/N]
```

Type `y` and press Enter. Any other answer stops here: Pi-hole is not installed and your DNS stays as it was. Installing takes a few minutes, and websites may pause for a moment near the end. It is finished when you see `==> Done` with the address of your dashboard.

**Are you asked something else?**

- **`Try it anyway?`** Your router has less than 128 MB of memory. Pi-hole may run out of it, so answer `y` only if you accept that.
- **`Which network do your devices use?`** The installer found several networks. Type the name of your normal one from the list above the question (usually `lan`).

## Step 4: Choose your own password

The installer made a random password for the Pi-hole dashboard and printed it among its messages. Replace it with your own. **On the router:**

```sh
pihole setpassword
```

Type the new password, press Enter, and type it again. Nothing shows while you type. Don't leave it empty: then anyone on your network can open the dashboard.

## Step 5: Check that it works

The blocklists download by themselves, which takes about a minute. **On the router:**

```sh
pihole status
```

**You should see** `FTL is listening on port 53` and `Pi-hole blocking is enabled`. Now look up a known advertising server:

```sh
nslookup googlesyndication.com 127.0.0.1
```

**You should see** `Address: 0.0.0.0`. That is Pi-hole blocking it. If you see a real address, the blocklists are not ready yet: wait a minute and try again.

Your phones and computers need no changes. If one still shows ads, turn its Wi-Fi off and on once, so it picks up the new setting.

## Step 6: Open the dashboard

**On your computer**, open the address the installer printed in your browser, for example **https://192.168.1.1:8443/admin/**, and log in with the password from step 4.

The browser warns that the connection is not private. That is expected the first time, because your router made its own certificate. Choose **Advanced**, then **Continue** (or **Accept the risk**).

**You're done.** Type `exit` to close the connection to the router.

---

## Everyday tasks

The easiest place is your router's own web pages (LuCI): open your router's address in the browser and go to **Services → Pi-hole**. If it isn't in the menu, log out of LuCI and back in. The grey boxes do the same **on the router**, for when you prefer commands or have no LuCI.

### Pause blocking

A website doesn't work? Pause blocking to find out if Pi-hole is the reason.

**Services → Pi-hole → Overview → Pause blocking**. Choose a time; blocking comes back by itself.

### Allow or block a website

On the same **Overview** page, type the website's name and choose **Allow** or **Block**. Or use a command, with the name you want instead of `example.com`:

```sh
pihole allow example.com
```

```sh
pihole deny example.com
```

### Update the blocklists

This happens by itself every Sunday night. To do it now, click **Update blocklists now** on the **Overview** page, or:

```sh
pihole -g
```

### Change a setting

**Services → Pi-hole → Settings**, then **Save & Apply**. DNS pauses for a few seconds.

By command, for example to stop sending every device's DNS to Pi-hole (`0` is off, `1` is on):

```sh
uci set pihole.main.force_dns=0
uci commit pihole
/etc/init.d/pihole restart
```

All options are in the [README](README.md#settings): open **Settings** under "Technical details". Blocklists and upstream DNS servers are changed in the Pi-hole dashboard.

### Switch Pi-hole off and on

**Services → Pi-hole → Overview → Turn Pi-hole off**. The router answers DNS itself and nothing is blocked, until you turn it on again. By command:

```sh
uci set pihole.main.enabled=0
uci commit pihole
/etc/init.d/pihole restart
```

Use `enabled=1` in the first line to switch it back on.

### Different blocking for some devices

For example stricter blocking for a child's tablet, or none for a work laptop.

1. Open **Services → Pi-hole → Groups** and choose a starting point, such as **Strict** or **Unfiltered**.
2. Click **Add group** and tick the devices.
3. Click **Save & Apply**.

Devices in no group keep the normal blocking.

<details>
<summary>The same by command</summary>

First list your devices. The second column is the MAC address, which identifies the device:

```sh
cat /tmp/dhcp.leases
```

This makes a group called Kids that also blocks adult websites. Put your device's MAC address in place of `AA:BB:CC:DD:EE:FF` **before** you paste it:

```sh
uci set pihole.kids=group
uci set pihole.kids.name='Kids'
uci set pihole.kids.enabled='1'
uci set pihole.kids.normal_lists='1'
uci add_list pihole.kids.extra='adult'
uci add_list pihole.kids.device='AA:BB:CC:DD:EE:FF'
uci commit pihole
/usr/libexec/pihole/groups apply
```

Then download the group's extra blocklist:

```sh
pihole -g
```

</details>

### Keep Pi-hole's data on a USB drive

With a USB drive in the router, much larger blocklists fit, and the query history is kept for 30 days and survives restarts.

**The whole drive is erased**, so use one with nothing on it that you need.

1. Plug the drive into the router and open **Services → Pi-hole → Settings**.
2. Under **USB storage**, click **Install USB support**.
3. Click **Erase and use for Pi-hole** next to the drive.

To unplug it later, click **Stop using and eject** there first. If the drive is ever missing, Pi-hole carries on with the blocklists it had before.

<details>
<summary>The same by command</summary>

Install USB support, then list the drives:

```sh
apk update && apk add pihole-usb
```

```sh
/usr/libexec/pihole/usb list
```

Find your drive's name in the list, for example `sda`. Put it in place of `sdX` in both commands. **The first one erases the drive without asking:**

```sh
/usr/libexec/pihole/usb format sdX
```

```sh
/usr/libexec/pihole/usb use sdX
```

To stop using the drive and unplug it:

```sh
/usr/libexec/pihole/usb release --eject
```

</details>

---

## Update

[Connect to the router](#step-2-connect-to-the-router) and run the installer again. Your settings, blocklists and password are kept:

```sh
wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh | sh
```

Answer `y` to `Update Pi-hole now? [y/N]`. Then check the version:

```sh
apk list -I pihole
```

<details>
<summary>Update without the installer</summary>

```sh
apk update && apk upgrade pihole pihole-ftl pihole-web luci-app-pihole
```

Leave out `luci-app-pihole` if your router has no LuCI, and add `pihole-usb` if you use a USB drive for Pi-hole. Don't run `apk upgrade` without package names: that also upgrades all of OpenWrt's own packages, which OpenWrt advises against on small routers.

</details>

## After a firmware upgrade

Upgrading OpenWrt itself removes Pi-hole's programs. Choose to **keep settings** during the upgrade (the default). Your Pi-hole settings, blocklists and password are then kept, and the router answers DNS without blocking until you reinstall. A full firmware upgrade has not been tried on a real router yet.

[Connect to the router](#step-2-connect-to-the-router) again (it shows a reminder) and run:

```sh
wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh | sh
```

## Uninstall

```sh
wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh | sh -s -- uninstall
```

It asks two questions:

1. **`Remove Pi-hole and give DNS back to dnsmasq?`** Answer `y`. dnsmasq is the router's own DNS program, so your internet keeps working.
2. **`Also delete Pi-hole's settings and blocklists?`** Answer `n` if you may come back later, or `y` to remove everything.

## If something goes wrong

Find your problem below. Commands are for the router, after [connecting to it](#step-2-connect-to-the-router).

### During the install

| What you see | What to do |
|---|---|
| `apk not found` | The router runs an older OpenWrt. Pi-hole needs OpenWrt 25.12 |
| `Only ... MB free on flash` | There is not enough storage. Remove packages you don't use, then try again |
| `Could not download ...`, or nothing happens after pasting | The router may be offline. Run `ping -c 3 raw.githubusercontent.com`; it should show replies |
| `UNTRUSTED` for the Pi-hole repository | The signing key is missing. Run the installer again |
| `Say which one it is: add --lan NAME` | Run the installer with your network's name, see [Installer options](#installer-options) |

### Websites stop loading

Wait about 4 minutes: if Pi-hole doesn't answer, the router takes over by itself. Then restart Pi-hole:

```sh
/etc/init.d/pihole restart
```

If it happens again, see why it stopped:

```sh
logread -e pihole
```

### Other problems

| Problem | What to do |
|---|---|
| I forgot the dashboard password | Run `pihole setpassword` |
| The dashboard doesn't open | The address must start with **https://** and contain **:8443**, and your device must be on your normal network. Just after a restart of the router, wait a minute |
| Ads are back everywhere | Pi-hole may have stopped, so the router took over; it switches back by itself. `logread -e pihole-failsafe` shows when |
| Ads show on one device only | Turn its Wi-Fi off and on. If that doesn't help, turn off "secure DNS" in its browser, which can go around Pi-hole |
| A website or app doesn't work | Pause blocking. If it works then, allow the website on the **Overview** page |
| **Services → Pi-hole** is missing, or its numbers stay "–" | Log out of LuCI and back in. If it shows "Stopped", run `/etc/init.d/pihole restart` |
| I want everything back as it was | [Uninstall](#uninstall), and answer `y` twice |

**Still stuck?** [Open an issue](https://github.com/Froggbite/pihole-openwrt/issues) and include the output of these two commands. Read it through first: it can contain names of your devices and websites they visit.

```sh
/usr/libexec/pihole/detect
```

```sh
logread -e pihole | tail -n 50
```

---

## For experienced users

### Installer options

| To | Run |
|---|---|
| Install without questions | `wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh \| sh -s -- -y` |
| The same with less than 128 MB of memory | `wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh \| sh -s -- -y --low-memory` |
| Name the main network (here `home`) | `wget -qO- https://raw.githubusercontent.com/Froggbite/pihole-openwrt/main/install.sh \| sh -s -- --lan home` |

**Careful:** `uninstall -y` answers yes to both questions, so it also deletes your Pi-hole settings and blocklists.

<details>
<summary><b>seccomp filter: limit which system calls Pi-hole may make</b></summary>

### seccomp filter

A seccomp filter limits which system calls Pi-hole may make, which makes a security hole in it much harder to use. It is on by default where a list of allowed calls has been recorded and tested: so far **x86_64** (recorded in CI); **mipsel_24kc** follows once a recording from a real router is in. Other CPU families run without it. The log says `seccomp filter active` when Pi-hole starts with it.

If Pi-hole hits a call that is not on the list, it is stopped (the DNS failsafe keeps the internet working, without blocking) and the kernel log names the call:

```sh
dmesg | grep type=1326                       # syscall=<number> is the blocked call
uci set pihole.main.seccomp=0 && uci commit pihole && /etc/init.d/pihole restart   # run without the filter
```

Please report the line in an issue. The switch is also in LuCI: **Services → Pi-hole → Settings → Restrict system calls**.

#### Record a list (new CPU family, or to complete one)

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

</details>
