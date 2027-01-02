# Unihertz Titan 2 backend

1440x1440 at DPI 420 (549 design units across, a third more than the Q25, each as
large in the hand; `devices/unihertz/titan2/device.toml`),
BlackBerry-style keys that feel touch, two side keys. **It runs on a phone**, with
the GPU, the keyboard and the power key; what the table below calls untried was
only built. The phone is only written to when its owner says so.

Underneath is [Serlk's mainline Linux](https://github.com/Serlk/titan2-linux)
(MT6878, 7.2). Above the kernel the system is the Q25's: `titan2.sh image` takes
the finished Q25 image, removes what the Q25's own packages put in, and adds what
is here.

| Path | What it is |
|---|---|
| `titan2.sh` | Builds the kernel, the system image and the start menu on a PC; `update` puts a newer image on a phone and keeps its data |
| `INSTALL.md` | Backup, install and the way back |
| `kernel/sable.config` | Kernel options on top of Serlk's |
| `kernel/patches/` | Fixes to Serlk's kernel found on the phone (GPL-2.0, as the kernel) |
| `kernel/*-sable*.dts*` | Serlk's boards with keys that send the Q25's codes |
| `initramfs/sable.sh` | Lets Serlk's start code hand over to systemd |
| `camera/` | Builds Marathon's libcamera with the Titan 2's cameras; the sensors' colours and focus in `tuning/` |
| `modem/` | Builds Serlk's ModemManager plugin and the small services that the modem needs |
| `fingerprint/` | Builds Serlk's services for the fingerprint sensor and the loader for its maker's programs; the patch is Apache-2.0, as the loader |
| `android-mesa/` | Builds Mesa for the Android that runs Android apps |
| `image/rear-screen.py` | Collects what Android's kernel says about the rear screen, for its driver here |
| `image/update.py` | The part of `titan2.sh update` that runs on the phone |
| `image/convert.py` | Turns the Q25's image into this phone's |
| `image/files/` | This phone's settings, services and keyboard layout |

Serlk's sources, his camera and fingerprint drivers among them, are fetched at the commits named
in `titan2.sh`, never copied here: they are GPL, SableOS's own files are
Apache-2.0. `camera/0001-titan2-cameras.patch` is LGPL, as libcamera is, and
`modem/*.patch` are ModemManager's own later fixes and one that the Q25's
ModemManager has too; `modem/plugin/*.patch` change Serlk's plugin. GPL-2.0 or later.

## What the image has

| Part | State |
|---|---|
| Screen, touch, keys, swipes on the keys, word bar | In, untried |
| Wi-Fi, Bluetooth, sound, battery, vibration, turning the screen | In, untried |
| Calls, texts, mobile data | Calls, texts and data work with one SIM, and both SIMs find their network. APN and MMS are set by the SIM from Android's carrier list. Settings > Mobile network has a page for each SIM and which is for calls, texts and data. The phone and messages apps choose the SIM too. Texts to the second SIM are read another way since none came (`modem/plugin/0005`), untried, as are data by the second SIM and carrier codes such as `*100#`. A picture message goes by the SIM of its chat: the modem has data on one SIM at a time and lends it to the other for that (`modem/plugin/0006`), untried. Wi-Fi calling signs in to the carrier from Linux (`sable/wificalling`), as the modem's own way needs Android's Wi-Fi driver; signing in works with T-Mobile US, calls and texts are untried |
| Phone and end call in the bar of home, as no key does it | In, untried |
| Fn, and the two side keys | In, untried: Settings > Keys says what they do; Fn is home and the second side key an Android app's size until then |
| Rear cameras | The main one takes pictures; `kernel/mt6878-unihertz-titan2-sable-cameras.dtsi` stands them upright |
| Front camera | Takes pictures. It needs a table from Android's camera driver, which the phone reads from its own Android at the first start (`titan2-front-camera`) |
| Android apps | Android starts; without a newer Mesa of its own it cannot draw on the Mali-G615. That one is in, untried |
| Fingerprint sensor | In, untried here; it works on Serlk's own system. Settings > Security adds fingers. The phone copies the maker's programs for it from its own Android at the first start |
| GPS, encrypted home, NFC, light | Not yet |
| Screen on the back | It and its touch work. The time, notifications, callers, alarms, music and the weather are on it, with a choice of clocks, and a call can be answered there; a touch or the second side key, held, lights it: Settings > Back screen. `titan2-back-screen` shows a test picture while the shell leaves it dark |

## The fingerprint sensor

Only the phone's secure system (TrustKernel's, started by the phone itself) can
read the sensor, through its maker's programs for Android. Serlk made them work on
Linux ([titan2-fingerprint](https://github.com/Serlk/titan2-fingerprint)); `titan2.sh
fingerprint` builds his services and the loader for Android's libraries.

- `sable-titan2-fingerprint-files.service` copies the maker's programs from this
  phone's Android to `/var/lib/titan2-vendor`, once. It only reads Android's
  partitions, and the factory's certificate in `protect1`.
- `sable-titan2-secure-system.service` gives the secure system its files, among
  Android's libraries only.
- `sable-titan2-fingerprint.service` talks to the sensor, and `fprintd.service` is
  his service in place of fprintd's, so the shell's own screens work with it.
- The maker's software wants a PIN before a new finger. SableOS asks for the owner's
  and gives the sensor a random secret, in `/var/lib/sable-fingerprint` with
  everything else that is kept. Deleting that folder takes all fingers away.

To see what it does: `journalctl -u 'sable-titan2-fingerprint*' -u sable-titan2-secure-system
-u sable-titan2-android-log -u fprintd` and `dmesg | grep -iE 'ffa|tkcore|focal'`.

## Settings to look at again

- `kernel/patches/0001`: the log says whether the power key's interrupt works
  after all (`dmesg | grep -E 'RCS|interrupt line'`).

## The modem

`sable-titan2-modem.service` starts it, as Serlk's `t2-modem` does on OpenRC. The
modem keeps its files (calibration, IMEI) in partitions that Linux never writes:
`titan2.sh image` puts a copy from the backup in the image, and what the modem
changes stays in `/var/lib/titan2-modem/rw`.

    systemctl status sable-titan2-modem sable-titan2-speech ModemManager
    head -1 /sys/kernel/debug/d180000.mddriver/fsm    # state: ready
    mmcli -m any                                      # the SIM and the network
    mmcli -L                                          # a modem for each SIM slot

## Android apps

Marathon's Android (Deckard) has Mesa 26.2.5, which does not know the Mali-G615:
every app stayed blank, with `Unable to create BO` in Android's log. `titan2.sh
android` builds the first one that does with Google's NDK, and Deckard lays it over
Android's `/vendor` at each start. OpenGL only: Deckard offers no Vulkan on this
chip's kernel driver. It can go when Marathon's image has Mesa 26.3.

    lxc-attach -P /var/lib/deckard/lxc -n deckard -- logcat -d -b all | grep -iE 'mesa|SurfaceFlinger'

## Rules

- Keep Serlk's ModemManager and `mtk-ccci` plugin pair as tested; adapt SableOS
  and Marathon to it, never replace it with the Q25 package.
- Keep `t2-speechd` and its Voice Call UCM routing for call audio.
- Keep the start order `sable-titan2-modem` -> ModemManager -> `t2-speechd`.
- Android's partitions stay read-only: the kernel lock that the initramfs sets
  before the system starts is never taken out.
- An image or start menu made for a phone holds that phone's calibration and
  addresses. It is never shared, uploaded or committed.

## When it restarts by itself

`titan2-last-words` keeps the newest messages in the memory that a restart
leaves alone, and systemd puts them at `/var/lib/systemd/pstore` afterwards.
The hardware watchdog, which restarts a phone that has frozen, loses them, so
they are in `/var/log/sable-last-words` too, a file for each start. A processor
that is stuck for 10 seconds restarts the phone with the kernel's own report
(`61-sable-titan2-frozen.conf`), before that watchdog does after 30.
From the PC, `ssh … sh -s <sable/device/common/phone/restarts.sh` lists the
starts that ended suddenly, with their last messages, without long numbers.
