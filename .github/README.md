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
| Unihertz Titan 2 | Serlk's MT6878 mainline Linux | Owner development device; release qualification pending |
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
- **Sable Health:** read-only Google Health wellness viewer, available in the
  native integration candidate. [Guide and qualification](../sable/docs/SABLE_HEALTH.md).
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

## Build it and install it on a Zinwa Q25

You build SableOS on your own computer, in a container, and the script copies it
to the phone over Wi-Fi and installs it. Everything runs in Ubuntu, so the
computer's own system decides only how you get an Ubuntu to work in:

| Your computer | Where it builds | Tried |
|---|---|---|
| Linux, x86_64 | On it directly | Yes; every build so far |
| Windows 10 (2004 or newer) or 11 | Ubuntu in WSL 2 | Not yet |
| Mac with Apple silicon, macOS 13 or newer | Ubuntu in Lima, a small virtual machine | Not yet; slower, as x86_64 programs are translated |

On an Intel Mac, leave `--rosetta` and the `softwareupdate` line out of step 1.

You need:

- 60 GB of free disk and 16 GB of memory. The first build downloads about 5 GB.
- A Q25 that **already runs Marathon OS**, on the same Wi-Fi as the computer.
  [Marathon's installer](../docs/install/ZINWA_Q25.md) puts it there, once, over
  USB. It **erases the phone**, and it runs only on Linux: with Windows or a Mac,
  borrow a Linux PC for that step.

### 1. Get an Ubuntu

**Linux.** Nothing to do. On a distribution other than Ubuntu or Debian,
install the same programs in step 2 with its own package manager.

**Windows.** In PowerShell, run as administrator:

```powershell
wsl --install -d Ubuntu-24.04
```

Restart if it asks, open **Ubuntu 24.04** from the Start menu and choose a user
name and password. Type everything below in that window, and keep the source in
its home folder, not under `/mnt/c`, which is slow and loses file permissions.
WSL gets half of the computer's memory; with less than 32 GB, give it more in
`%UserProfile%\.wslconfig`, then run `wsl --shutdown` and open Ubuntu again:

```ini
[wsl2]
memory=12GB
```

**Mac.** With [Homebrew](https://brew.sh), in Terminal:

```sh
softwareupdate --install-rosetta
brew install lima
limactl start --name=sable --vm-type=vz --rosetta --containerd=none --mount-none \
    --cpus=6 --memory=12 --disk=80 template:ubuntu-24.04
limactl shell --workdir=/ sable
```

Type everything below in that shell, after a `cd`, which goes to Ubuntu's home
folder. The last command opens it again another day; after the Mac restarts,
`limactl start sable` comes first.

### 2. Install Docker

In Ubuntu:

```sh
sudo apt update
sudo apt install git curl python3 openssh-client docker.io docker-buildx
sudo usermod -aG docker $USER
```

Close the Ubuntu window or log out, and come back, so that the last line takes
effect. On Windows run `wsl --shutdown` in between, and on a Mac
`limactl stop sable` and `limactl start sable`. Then this must greet you, without
`sudo`:

```sh
docker run --rm hello-world
```

If it cannot connect, start Docker with `sudo systemctl enable --now docker`.
Members of the `docker` group can do anything on that Ubuntu. Podman works in
Docker's place and needs no group; the script takes it when both are installed.

### 3. Get the source and make the container

```sh
git clone https://github.com/sableos-project/sableos-native
cd sableos-native
sable/device/zinwa-q25/q25-shell.sh container
```

The last command makes the container image `sable-q25-shell`: Alpine Linux with
the compilers, Qt, Rust and the phone's own libraries. It downloads 3.3 GB and
takes 13 GB of disk. There is nothing to set up inside, and later builds make it
again only when its [recipe](../sable/device/zinwa-q25/shell/Containerfile) has
changed. To look after it:

```sh
docker image ls sable-q25-shell                 # is it there?
docker run --rm -it sable-q25-shell sh          # look around in it; exit leaves
docker image rm sable-q25-shell                 # remove it; the next build makes it again
docker builder prune                            # give back the space of old ones
```

Each build runs in a new container that is removed afterwards. What it makes, and
Marathon's release, are kept in `~/.cache/sable-q25`; set `SABLE_WORK` to keep
them elsewhere.

### 4. Build and install

On the phone turn on **Settings > Developer tools > Remote connection**, and find
its address, such as `192.168.1.20`, under **Settings > Wi-Fi**, on the network's own page. Plug it in. Then:

```sh
sable/device/zinwa-q25/q25-shell.sh update <phone address>
```

This gets the newest source, builds the whole system, asks for the phone's
password, copies the system over and restarts into it. The first time also
downloads Marathon's release, 1.7 GB. The new system goes next to the old one:
files, accounts and settings stay, and if it fails to start three times the phone
goes back by itself. Run the same command for every later update.

To do it in two steps, or to go back:

```sh
sable/device/zinwa-q25/q25-shell.sh image                       # only build
sable/device/zinwa-q25/q25-shell.sh install <phone address>     # only install
sable/device/zinwa-q25/q25-shell.sh uninstall <phone address>   # back to Marathon
```

### If something goes wrong

| What it says | What to do |
|---|---|
| `permission denied` with `docker.sock` | The `docker` group is not in effect yet: log out and in, as in step 2 |
| `Neither podman nor docker is installed` | Step 2 |
| `The image needs 12 GB free` | Free some space; `docker builder prune` gives back a lot |
| `No connection to` the phone | Wake the phone, check Remote connection and the address, press Enter |
| The build stops with `Killed` | Too little memory: give WSL or Lima more |

All the commands, Google sign-in and Android Auto are in
[`sable/device/zinwa-q25/`](../sable/device/zinwa-q25/README.md).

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

## Check a change (Ubuntu)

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
