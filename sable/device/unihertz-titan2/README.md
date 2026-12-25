# Unihertz Titan 2 backend

1440x1440 at DPI 480 (scale 3, twice the Q25's pixels on much the same glass),
BlackBerry-style keys that feel touch, two side keys. **On a phone it has run as
far as the setup screen**, with the GPU; the rest was only tried in an emulator.
The phone is only written to when its owner says so.

Underneath is [Serlk's mainline Linux](https://github.com/Serlk/titan2-linux)
(MT6878, 7.2). Above the kernel the system is the Q25's: `titan2.sh image` takes
the finished Q25 image, removes what the Q25's own packages put in, and adds what
is here.

| Path | What it is |
|---|---|
| `titan2.sh` | Builds the kernel, the system image and the start menu on a PC; writes to no phone |
| `INSTALL.md` | Backup, install and the way back |
| `kernel/sable.config` | Kernel options on top of Serlk's |
| `kernel/patches/` | Fixes to Serlk's kernel found on the phone (GPL-2.0, as the kernel) |
| `kernel/*-sable*.dts*` | Serlk's boards with keys that send the Q25's codes |
| `initramfs/sable.sh` | Lets Serlk's start code hand over to systemd |
| `camera/` | Builds Marathon's libcamera with the Titan 2's cameras; the sensors' colours and focus in `tuning/` |
| `image/convert.py` | Turns the Q25's image into this phone's |
| `image/files/` | This phone's settings, services and keyboard layout |

Serlk's sources, his camera drivers among them, are fetched at the commits named
in `titan2.sh`, never copied here: they are GPL, SableOS's own files are
Apache-2.0. `camera/0001-titan2-cameras.patch` is LGPL, as libcamera is.

## What the image has

| Part | State |
|---|---|
| Screen, touch, keys, swipes on the keys, word bar | In, untried |
| Wi-Fi, Bluetooth, sound, battery, vibration, turning the screen | In, untried |
| Calls, texts, mobile data | Not yet: Serlk's modem services need systemd units |
| Rear cameras | In, untried here; they work on Serlk's own system |
| Front camera | Needs a table from Android's camera driver, which the phone reads from its own Android at the first start (`titan2-front-camera`); untried |
| GPS, fingerprint, encrypted home, NFC, rear screen, light | Not yet |

## Settings to look at again

- `WAKE_ON_KEY=1`: any key wakes the screen. There because the power key did not;
  a key pressed in a pocket does too. Take it out once the power key has proved itself.
- `SCREEN_TIMEOUT_MS=120000`: Marathon's 30 seconds also count during setup,
  where they run out while a password is looked up.
- `kernel/patches/0001`: the log says whether the power key's interrupt works
  after all (`dmesg | grep -E 'RCS|interrupt line'`).

## Rules

- Keep Serlk's ModemManager and `mtk-ccci` plugin pair as tested; adapt SableOS
  and Marathon to it, never replace it with the Q25 package.
- Keep `t2-speechd` and its Voice Call UCM routing for call audio.
- Keep the start order `t2-modem` -> ModemManager -> `t2-speechd`.
- Android's partitions stay read-only: the kernel lock that the initramfs sets
  before the system starts is never taken out.
- An image or start menu made for a phone holds that phone's calibration and
  addresses. It is never shared, uploaded or committed.
