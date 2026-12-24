# SableOS Native

SableOS Native is the Linux edition of SableOS: a phone OS in the manner of
BlackBerry 10, made for phones with a keyboard. It is built on
[Marathon OS](https://github.com/patrickjquinn/Marathon-Shell), with a Qt 6 shell
and apps of its own, and services written in Rust. The Android editions of
SableOS live in their own repositories and are not built from here.

<p>
<img src="../sable/docs/images/home-apps.png" width="240" alt="The apps on the home screen">
<img src="../sable/docs/images/hub.png" width="240" alt="The Hub: messages, mail and calls in one list">
<img src="../sable/docs/images/lock-screen.png" width="240" alt="The lock screen">
</p>

**Version 1.0.0**, for the Zinwa Q25.
[Release notes](../sable/docs/releases/1.0.0.md) ·
[User guide](../sable/docs/USER_GUIDE.md) ·
[Screenshots](../sable/docs/SCREENSHOTS.md) ·
[Roadmap](../sable/docs/ROADMAP.md) ·
[Architecture](../sable/docs/ARCHITECTURE.md)

| Phone | Built on | Status |
|---|---|---|
| Zinwa Q25 | Marathon's MT6789 Linux | Runs 1.0.0 |
| Unihertz Titan 2 | Serlk's MT6878 mainline Linux | Next; not started |
| Google Pixel 7 | To be decided | Planned, the first phone without a keyboard |

## What is in it

- **Home:** open apps as live frames, the apps six across, and a row at the
  bottom for the Hub, home, each page, search and the camera.
- **Hub:** every message, mail and call in one list. Slide from the bottom bar to
  peek at it from any app.
- **Keyboard first:** type anywhere on home to search, hold a letter to open an
  app, and one-letter keys in every app. The trackpad walks every list.
- **Its own apps, not Android's:** Phone, Contacts, Messages, Mail, Calendar,
  Browser, Camera, Media (music, FM, online radio, podcasts, audiobooks), Reader,
  Notes, Tasks, Files, Clock, Calculator, Weather, Compass, Print To Go, Vault,
  Spaces, Store and Terminal.
- **Sable Games:** 27 games, from Sudoku and Ludo to Indian card games and games
  played by tilting the phone.
- **Sound:** profiles one press from home; music at its own sample rate;
  LDAC, aptX HD, aptX and SBC-XQ over Bluetooth.
- **Android apps** still run, through Marathon's Deckard.

<p>
<img src="../sable/docs/images/cosgrove-schedule.png" width="240" alt="Cosgrove, the assistant">
<img src="../sable/docs/images/calendar.png" width="240" alt="Calendar">
<img src="../sable/docs/images/phone.png" width="240" alt="Phone">
<img src="../sable/docs/images/mail.png" width="240" alt="Mail">
<img src="../sable/docs/images/media-fm.png" width="240" alt="FM radio in Media">
<img src="../sable/docs/images/reader-page.png" width="240" alt="A book in Reader">
<img src="../sable/docs/images/compass.png" width="240" alt="Compass">
<img src="../sable/docs/images/games.png" width="240" alt="Games">
<img src="../sable/docs/images/game-bitter-melons.png" width="240" alt="Bitter Melons">
</p>

## Put it on a Zinwa Q25

The phone must already run Marathon OS. On a Linux PC (x86_64) with Podman or
Docker, and Settings > Developer tools > Remote connection on:

```sh
git clone https://github.com/sableos-project/sableos-native
cd sableos-native
sable/device/zinwa-q25/q25-shell.sh update <phone address>
```

That builds the whole system from source, installs it next to the one on the
phone and restarts into it. Files, accounts and settings stay. If it fails to
start three times, the phone goes back by itself. Details and the other
commands: [`sable/device/zinwa-q25/`](../sable/device/zinwa-q25/README.md).

## How this repository is organised

One repository serves every phone. It carries Marathon-Shell's full history;
Marathon's tree stays as close to upstream as possible, and SableOS's work lives
under [`sable/`](../sable) and in each app's `sable/` folder.

| Path | What it is |
|---|---|
| `sable/shell/` | Home row, Hub, Frames, lock screen, sound profiles (QML) |
| `sable/apps/ui/` | The controls every SableOS app shares |
| `apps/<app>/` | The apps; SableOS's pages for one of Marathon's are in `apps/<app>/sable/` |
| `apps/games/core/` | Sable Games: rules and drawing, in Rust |
| `sable/crates/` | SableOS's Rust services |
| `sable/device/<phone>/` | What differs between phones: keys, screen, sound, image |
| `sable/docs/` | Guide, roadmap, architecture, sync policy, hooks into Marathon |
| everything else | Marathon OS, merged from `upstream` |

Branches: `main` is SableOS Native. `upstream` mirrors Marathon's `main`, which
Marathon's OTA releases are built from. `q25/26121101-first-slice` is SableOS on
the Marathon release the Q25 image starts from. See
[`sable/docs/SYNC.md`](../sable/docs/SYNC.md).

## Build and check locally (Ubuntu)

Scripts in `sable/scripts/` run the same checks as CI, on Ubuntu 24.04 or newer:

```sh
sable/scripts/setup-ubuntu.sh        # once: rustfmt, clippy, cargo-deny, zizmor, gitleaks, podman
sable/scripts/check.sh               # format, clippy, tests, cargo-deny, Marathon's test lint
sable/scripts/security.sh            # secrets, dependency and workflow checks (--full: whole history)
sable/scripts/build-marathon.sh      # Marathon's full build and tests in alpine:edge (--arm64 like CI)
```

Marathon's own build, simulator and image instructions are in
[`README.md`](../README.md) and [`docs/BUILDING.md`](../docs/BUILDING.md).

## Credits and licence

SableOS Native is a fork of Marathon OS by Patrick Quinn and its contributors,
used under the Apache License 2.0. "Marathon" is their name and is not used for
this product. See [`NOTICE`](../NOTICE) and [`LICENSE`](../LICENSE).
BlackBerry and BB10 are trademarks of their owners; SableOS is not affiliated with them.
