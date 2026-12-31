# DualShock 4 Bluetooth reconnect fix for Linux

A small kernel patch for DualShock 4 controllers that pair over Bluetooth but won't reconnect after being switched off.

> **This is a workaround, not an upstream fix.** It relaxes a security check in the kernel's Bluetooth code and has not been reviewed by the kernel's Bluetooth maintainers. Read [Security](#security) before you install it.

## Is this your problem?

- The controller pairs and works, but after you turn it off, pressing PS doesn't reconnect it.
- Removing it and pairing again works, every time, until the next power-off.

To confirm it, record the Bluetooth traffic while you press PS:

```bash
sudo btmon -w ds4.snoop      # press PS on the controller, then Ctrl+C
btmon -r ds4.snoop | grep -E 'Connection (Request|Response)|PSM|Result|Encryption Change|Disconnect'
```

You have this bug if a `PSM: 17` request gets `Connection refused - security block (0x0003)` before any `Encryption Change`.

A capture contains your devices' Bluetooth addresses and may contain pairing keys, so don't post the raw file publicly.

## What goes wrong

1. The controller reconnects and authenticates with its stored link key.
2. About 25 ms later it asks to open its HID control channel (L2CAP PSM 0x11, then 0x13 for interrupts). Encryption isn't on yet.
3. `l2cap_connect()` in `net/bluetooth/l2cap_core.c` refuses the request with a security block.
4. The controller never retries, and the connection drops with "Authentication Failure".

These did not fix it: `btmgmt linksec on`, `btmgmt ssp off`, and connecting from userspace with `bluetoothctl connect`.

## What the patch changes

[`ds4.patch`](ds4.patch) makes two edits to `l2cap_connect()`. They only apply to PSM 0x11 and 0x13, on links that use Secure Simple Pairing and aren't encrypted yet:

1. **Don't refuse the request** because encryption is missing.
2. **Answer "pending" instead**, and don't start a second authentication, which would collide with the controller's own. The channel is completed in `l2cap_security_cfm()` once encryption comes up.

All other connections keep the normal check.

## Security

Normally the kernel turns these early requests away. With this patch it holds them as pending until the link's security changes. The intent is that no HID channel opens without encryption, but nobody has audited that.

There is one possible gap. `l2cap_security_cfm()` completes a pending channel after any successful security event, and its key-size check passes on an unencrypted link. If the computer's own authentication finishes before encryption is on, the channel could be accepted too early.

The change applies to every Bluetooth device that uses those two PSMs, not only to controllers.

## Tested on

| | |
|---|---|
| Controller | DualShock 4, HW 0x6404 / FW 0x7009 (probably a clone or an old revision) |
| Kernel | 7.3.11 (Omarchy, Arch-based, x86-64) |

`hcon->flags` changed type between 7.3.6 and 7.3.10. On 7.3.6 and older, change `conn->hcon->flags` to `&conn->hcon->flags` in the added lines.

## Install

You need your kernel's headers, a C toolchain, `curl`, `patch`, `python3` and `pkexec`. The script expects the Arch layout, with modules in `/usr/lib/modules`.

```bash
./rebuild.sh --no-install   # download, patch and build only
./rebuild.sh                # the same, then install
```

It downloads `net/bluetooth` for your kernel version from [gregkh/linux](https://github.com/gregkh/linux), applies the patch, builds `bluetooth.ko` and installs it to `/usr/lib/modules/$(uname -r)/updates/`. The original module stays where it is.

Reboot, then check that these two match:

```bash
cat /sys/module/bluetooth/srcversion
modinfo -F srcversion bluetooth
```

- **Secure Boot:** the module is unsigned, so it won't load where the kernel enforces module signatures. Elsewhere the kernel reports itself as tainted.
- **Distribution patches:** the source comes from upstream, so any changes your distribution makes to `net/bluetooth` are not included.

## After a kernel update

Run `rebuild.sh` again. Until you do, the new kernel uses its own unpatched module.

On Omarchy, [`contrib/bt-ds4-fix.hook`](contrib/bt-ds4-fix.hook) does this after each update. Copy it to `~/.config/omarchy/hooks/post-update.d/` and keep this repo at `~/.local/src/bt-ds4-fix`, or edit the path in the hook.

## Uninstall

```bash
sudo rm "/usr/lib/modules/$(uname -r)/updates/bluetooth.ko"
sudo depmod
```

Then reboot.

## Related reports

- [bluez/bluez#2380](https://github.com/bluez/bluez/issues/2380): generic PS4 controller, HID PSM 17 rejected before encryption (the same symptom)
- [bluez/bluez#488](https://github.com/bluez/bluez/issues/488): joystick pairs but doesn't reconnect
- [bluez/bluez#2679](https://github.com/bluez/bluez/issues/2679): DS4 clone doesn't keep its pairing

## License

GPL-2.0-only, like the kernel code it changes. See [LICENSE](LICENSE).