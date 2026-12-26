# sable/device

`common/` holds what every SableOS phone gets: the packages, fonts, sound,
startup screen and Android settings of the image, and the scripts that take
pictures of a phone's screens and time Cosgrove. A fix that every phone needs
goes there, or into the shell, the apps and the services, never into the folder
of the phone it was found on.

Then one folder per phone. A device backend holds everything that differs between
phones: kernel and boot pins, key map and key meanings, gesture thresholds,
modem and call-audio packages, service units, display profile, image and OTA
configuration. Nothing else under `sable/` may depend on a specific phone.

## The device profile

What the shell and the apps have to know of a phone is in one file,
`devices/<vendor>/<phone>/device.toml`: its screen and DPI, its keys, its GPU,
what works on it. `tools/devices/devices.py` makes the phone's
`/etc/marathon/device-profile.conf` out of it. Screens follow from it:

- a size in a screen is in design units, never in pixels. A unit is DPI / 160
  pixels times the owner's interface size: `SableLook.dp()` in the shell,
  `ScreenUnits` (`sable/apps/ui/`) in the apps;
- the colours are in `sable/apps/ui/Look.js`, for the shell too, and what a row, a
  bar, a menu or a switch looks like is in `sable/apps/ui/`. A change there is in
  every app on every phone;
- no screen asks which phone it is on. It asks how much room there is
  (`design.tall`, `design.wide`) or what the phone has (`Power.hasTrackpad`).

To add a phone:

1. Write its `device.toml`, with `backend` naming its folder here. Choose
   `force_dpi` so that a unit is about 0.15 mm, as on the others: 0.15 / 25.4 x the
   panel's dpi x 160.
2. `tools/devices/devices.py write`, then `check`.
3. `sable/apps/tests/run.sh` lays the controls out at its screen, as at every
   other phone's.

| Folder | Phone | Platform | Status |
|---|---|---|---|
| `zinwa-q25/` | Zinwa Q25 | Marathon (MT6789, Linux 7.0 fork) | Runs 1.0.0 |
| `unihertz-titan2/` | Unihertz Titan 2 | Serlk's mainline Linux (MT6878, 7.2) | In work; nothing has run on the phone |
| `pixel7/` | Google Pixel 7 | To be decided | Planned, after the Titan 2; its profile is there, and nothing has run on the phone |

Stock firmware, vendor blobs and backups of a phone stay out of Git. A kernel gets
a repository of its own only when SableOS has to change it.
