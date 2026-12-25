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

| Folder | Phone | Platform | Status |
|---|---|---|---|
| `zinwa-q25/` | Zinwa Q25 | Marathon (MT6789, Linux 7.0 fork) | Runs 1.0.0 |
| `unihertz-titan2/` | Unihertz Titan 2 | Serlk's mainline Linux (MT6878, 7.2) | In work; nothing has run on the phone |
| `pixel7/` (to be added) | Google Pixel 7 | To be decided | Planned, after the Titan 2 |

Stock firmware, vendor blobs and backups of a phone stay out of Git. A kernel gets
a repository of its own only when SableOS has to change it.
