# Installing SableOS on the Titan 2

**Tried on one phone**, with stock Android V01.00.14, up to SableOS's setup screen. The steps follow
[Serlk's guide](https://github.com/Serlk/titan2-docs/blob/main/docs/INSTALL-LINUX.md),
which they did on a phone of their own, with SableOS's files in place of theirs. Do one
step at a time, and stop when a check does not say what it should.

Android stays on the phone, but **step 4 erases everything in it**: apps, photos,
messages. Android can be set up again afterwards.

## Before

- Titan 2 with 512 GB, firmware V01.00.14, bootloader unlocked, slot A, and [TWRP](https://github.com/Serlk/titan2-twrp) in
  `vendor_boot_a`. Battery above 50 %.
- Your photos, messages and files copied off the phone.
- The full matching stock firmware on the PC, as the last way back.
- On the PC: Docker, git, about 100 GB free, and `adb` and `fastboot` from
  [Google's platform-tools](https://developer.android.com/tools/releases/platform-tools).
  Debian's and Ubuntu's `fastboot` lacks `make_f2fs` and `mke2fs`, which step 4 needs.

**Never:**

- flash or erase `preloader`, `lk`, `tee`, `scp`, `seccfg`, `nvram`, `nvdata`,
  `nvcfg`, `protect1`, `protect2`, `proinfo` or `md1img`. They hold the
  bootloaders, the IMEI and the radio's calibration;
- switch to slot B, or install an Android system update, which does that;
- lock the bootloader.

## TWRP, if the phone does not have it

It goes into the phone's own `vendor_boot`, which without root comes from the stock
firmware. This finds the one the phone runs, with Android started, and copies its files:

```sh
sable/device/unihertz-titan2/stock-files.py <folder with firmware> ~/titan2-twrp/stock
```

Then follow [TWRP's own steps](https://github.com/Serlk/titan2-twrp/blob/main/docs/INSTALL.md)
with those `vendor_boot.img` and `init_boot.img`. The stock `vendor_boot.img`, flashed to
`vendor_boot_a`, undoes it.

## 1. Backup

Start TWRP: turn the phone off, hold Volume Up, then press Power too. Release Power at
the first logo and keep Volume Up: a long press on Power restarts the phone again and
again. TWRP starts, or a menu in which you choose Recovery with the keys it names.
Do not use `adb reboot recovery` while the phone
still has Android's own recovery (a robot on its back): the phone then returns to it at
every start, until you hold Power, tap Volume Up and choose "Reboot system now" there.

Cancel TWRP's password question. Choose Mount, then Vendor. On the PC:

```sh
sable/device/unihertz-titan2/titan2.sh backup ~/titan2-backup
```

It only reads the phone, and compares every copy with the original. Copy the folder to
a second place. It has the IMEI and keys in it: share it with nobody.

Leave TWRP with Reboot, then System, and not in its first 20 seconds: it is still
clearing the note that sends the phone to recovery.

## 2. Build

```sh
sable/device/unihertz-titan2/titan2.sh all ~/titan2-backup
```

This makes `bootmenu.img` and `sableos.img` in `~/.cache/sable-titan2/out`. The first
time takes hours. The backup comes first because the menu has your Android's own kernel
in it, and the image your phone's Wi-Fi calibration.

## 3. The start menu alone

Nothing is erased here.

First switch off the check of what is in `boot_a`: with it on, the bootloader can refuse
the menu, which does not have Android's signature. Use the stock `vbmeta.img` of the
phone's own firmware, which `stock-files.py` finds:

```sh
adb shell getprop ro.boot.veritymode    # empty or disabled: it is off already
adb reboot bootloader
fastboot getvar current-slot            # must say: a
fastboot --disable-verity --disable-verification flash vbmeta_a ~/titan2-twrp/stock/vbmeta.img
fastboot reboot
```

Android must start with everything still in it. If not, flash the same file without the two
options. Then the menu:

```sh
adb reboot bootloader
fastboot getvar current-slot            # must say: a
fastboot flash boot_a ~/.cache/sable-titan2/out/bootmenu.img
fastboot reboot
```

The menu waits 30 seconds, or for good once a volume key is pressed. For a menu that starts
SableOS by itself after 5 seconds, make it with
`MENU_DEFAULT=ufs MENU_SECONDS=5 titan2.sh bootmenu <backup>` once SableOS is installed, and
flash it as above: `titan2.sh update` leaves the menu as it is.

Check: the menu appears and counts down to Android, Android starts with everything
still in it, and Recovery in the menu starts TWRP. If not, this undoes it:

```sh
fastboot flash boot_a ~/titan2-backup/boot_a.img
```

## 4. Make room: erases Android's data

In TWRP, again without the password:

```sh
adb shell 'umount /data/user/0; umount /data; grep " /data" /proc/mounts || echo FREE'
cd ~/.cache/sable-titan2/titan2-tools
scripts/dualboot-repartition.sh check   # only looks
scripts/dualboot-repartition.sh run     # asks, then writes the new partition table
```

The first line has to end with FREE: TWRP keeps `/data` open, and the script cannot close
it by itself.

SableOS gets 256 GB; `SIZE=128GiB` before the command gives it less. `run` first saves
the old table in `backup/<date>-pre-repartition`: keep that folder too.

Then in exactly this order, or Android restarts for ever:

```sh
adb reboot bootloader
fastboot reboot fastboot
fastboot format:f2fs metadata
fastboot reboot bootloader
fastboot -w
```

## 5. SableOS

```sh
fastboot flash linux ~/.cache/sable-titan2/out/sableos.img
fastboot reboot
```

In the menu choose **Linux partition**, then **SableOS**. The volume keys move, Power
starts.

## A newer build

With SableOS running on the phone and the phone on the cable:

```sh
sable/device/unihertz-titan2/titan2.sh all ~/titan2-backup
sable/device/unihertz-titan2/titan2.sh update
```

Setup, accounts, files and settings stay. The old system is kept in `/usr.old` and
`/boot.old` until the next update. A file in `/etc` that SableOS did not make is left as it is.

If SableOS does not start any more, or to begin anew, write the whole image: **what is in
SableOS is erased** then, Android stays. Restart the phone, choose **Fastboot** in the menu,
and with Google's `fastboot`:

```sh
fastboot flash linux ~/.cache/sable-titan2/out/sableos.img
fastboot reboot
rm -f ~/.ssh/known_hosts_titan2     # the new system has a new SSH key
```

`bootmenu.img` only holds the kernel of the menu's own SableOS entry; flash it to `boot_a`
again when that entry should have the new one too.

## If it does not start

Hold Power for 15 seconds, and choose another entry under **Linux partition**:

| Entry | For |
|---|---|
| SableOS, showing its log | It stops: take a picture of the last lines |
| SableOS, simple screen | The screen stays dark; slower, but it needs neither the GPU nor the display driver |
| Rescue (SSH over USB only) | Nothing else works: `ssh root@172.16.42.1` over the cable |

With the PC's SSH key in the image, `ssh root@172.16.42.1` works in a started SableOS
too, and `journalctl -b` shows what went wrong. Android is always the first entry of the
menu.

## The way back

- **The menu only** (after step 3): flash `boot_a.img` from the backup, as above.
- **Everything** (after step 4): in TWRP, without the password,

  ```sh
  cd ~/.cache/sable-titan2/titan2-tools
  scripts/dualboot-repartition.sh restore backup/<date>-pre-repartition
  ```

  then the five commands at the end of step 4, which erase Android's data once more, and
  `boot_a.img` from the backup.
- **Android does not start after that**: in TWRP choose Wipe, then Format Data.
- **Last resort**: the full matching stock firmware, never single parts of it.
