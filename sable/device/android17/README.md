# Android 17 for the Android apps: a test image

The Android that Marathon ships for Android apps is LineageOS 23.2 (Android 16).
This builds the same thing from LineageOS 24.0 (Android 17), to try apart from
it. It is not in SableOS's image, and nothing here changes a phone.

```sh
sable/device/android17/a17.sh check
sable/device/android17/a17.sh sync
sable/device/android17/a17.sh patch
sable/device/android17/a17.sh build
```

It takes about 400 GB in `/srv/sable-build/android17` (`A17_DIR` changes that)
and 60 GB of memory and swap.

## What goes into it

| Layer | From |
|---|---|
| Android | LineageOS `lineage-24.0` |
| Running it in a container | Waydroid's patches as LuneOS moved them to Android 17 (`webOS-ports`, `LuneOS-17.0`) |
| Marathon's windows, sound, camera and savings | Marathon-Deckard's patches for 23.2 (`image/build/patches`) |

`apply.sh` puts them on. `fitted/` has the seven of Marathon's patches that no
longer fit as they are, `first/` what the display side needs from LuneOS for
Android 17, and `skip.txt` those that are left out, with the reason.

## State

All patches go on. It has not been compiled yet. Still to do:

- Signing with keys of its own. Marathon's are private, so its system apps for
  Android are to be built and signed again with the same keys.
- What Marathon lays over the image: its services are compiled for Android 16,
  and its list of what to leave out names Android 16's parts.
- Trying it on a phone with separate, empty Android data, and going back.
