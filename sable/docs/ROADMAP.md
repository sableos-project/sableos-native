# Roadmap

The order of work, not a set of dates. A phone is only flashed or tested with
its owner's word.

## 1.0: Zinwa Q25

Done, see the [release notes](releases/1.0.0.md): the BlackBerry 10 look and
navigation, SableOS's own apps in place of Android's, Sable Games, sound
profiles, better Bluetooth sound, the image and its installer.

## 1.x: Zinwa Q25

| What | Note |
|---|---|
| Fixes from daily use | First |
| Battery life and memory, measured | Overnight and a day's use |
| Marathon's newer releases | The image starts from 26121101; see [SYNC.md](SYNC.md) |
| Calendar changes sent back to Google and Apple | Their events can only be read so far |
| Android 17 for the Android apps | A separate test image, with its own empty Android data |
| Outlook sign-in in Mail | Needs an app registration with Microsoft; left out for now |
| Setup screens with SableOS's name | Marathon's texts remain in places |
| Updates | From the owner's build PC, on purpose; an update feed only if wanted |

## 2.0: Unihertz Titan 2

Built from the Q25's image and Serlk's mainline Linux, in
`sable/device/unihertz-titan2/`; see [its README](../device/unihertz-titan2/README.md).

1. Screen, keys, touch, swipes on the keys, Wi-Fi, sound and battery. Written;
   not tried on a phone yet.
2. Calls, texts and mobile data on a real SIM, with Serlk's modem services.
3. Encrypted home, GPS, cameras, fingerprint.

The way back to the stock system is proven before anything is written.

## After that: Pixel 7

The first phone without a keyboard. It needs an on-screen keyboard in SableOS's
look, a layout for a tall screen, and swipes where the Q25 has keys. Which Linux
it starts from is still to be chosen.

## Not planned

- BlackBerry `.bar` apps.
- Android apps as SableOS's defaults. They can still be installed.
- Games left out of Sable Games by choice: Gravel & Gears, Tartarus Breach,
  Mahjong, Reversi, 2048, Sokoban Tilt and Tilt Maze.

## Sable Health 1.0.0

SH-N5 standalone qualification is complete. SH-N6 integrated ARM64 stage
and owner Titan 2 preview passed; final mainline QA, CI and installed-image
qualification remain separate. [Integration and acceptance gates](SABLE_HEALTH.md).
