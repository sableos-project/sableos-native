# Zinwa Q25 backend

720x720 IPS at scale 1.5, BlackBerry Classic keyboard, trackpad, Call / Menu /
Back / End keys. Kernel, boot (U-Boot, systemd-boot), modem (`mtk-ccci`
ModemManager package), audio and OTA come from Marathon unchanged.

| File | Schema | What it sets |
|---|---|---|
| `flow.toml` | `sable-settings::FlowConfig` | Edge zone and thresholds for minimise and Hub peek |
| `keys.toml` | `sable-settings::KeysConfig` | Press and hold meanings of the phone keys |

Install path on the phone: `/etc/sableos/`.

## The shell on the phone, without an image

`q25-shell.sh` builds the shell with Docker or Podman and runs it on the phone
over ssh until the next restart. Nothing is flashed. The
[readme](../../../.github/README.md#build-it-and-install-it-on-a-zinwa-q25) sets
up a Linux, Windows or Mac computer for it.

```sh
sable/device/zinwa-q25/q25-shell.sh build
sable/device/zinwa-q25/q25-shell.sh deploy <phone address>
sable/device/zinwa-q25/q25-shell.sh revert <phone address>
```

The build cross-compiles (`shell/toolchain.cmake`) in a container that has the
packages Marathon's CI installs and the phone's arm64 libraries
(`shell/Containerfile`). It builds the checked-out Git commit by default (or the explicit
`SABLE_REF`): SableOS on the pinned Marathon release. `q25-shell.sh check` runs CI's
whole build and test locally.

## The whole system, as an image

`q25-shell.sh image` makes a root image out of the Marathon release the phone
runs, with the SableOS shell, apps, services and configuration in it; `image/make-image.sh` lists
the changes. What is not the Q25's alone is in [`../common`](../common). `q25-shell.sh install <phone address>` copies it over ssh and
installs it the way a Marathon update installs: next to the system on the phone,
with its own start entry. `/home`, Wi-Fi, Bluetooth and the phone settings carry
over. After three starts that fail the phone goes back to the system before.
`q25-shell.sh uninstall <phone address>` goes back to Marathon.

`image/mt8781-zinwa-q25.dtb` is Marathon 26122801's device tree with the same panel-regulator
change, without which the screen of our phone stays black: the OCP2131 screen
power chip (I2C 0x3e) is taken out, and the panel's two supplies are fixed 5.4 V
regulators on the same pin (GPIO 84). The brightness slider does nothing with
it: on this phone GPIO 84 is the backlight, always at its brightest, so black
glows. `make-image.sh` refuses a base image with another device tree. The new tree retains Marathon's CPU
voltage supplies, DVFSRC, and GPU/display bandwidth settings; only the panel
regulator nodes and their two symbols differ from the upstream 26122801 tree.
The previous SableOS display and PWM design is unchanged. Kernel 7.0.0-r98
includes the camera sensor geometry fixes. The root image is pinned to the
SHA-256 in Marathon's signed feed; the cached base is checked at each build.

`backlight/` is the cure: a kernel module that dims GPIO 84 with the display PWM,
as SableOS 2.0 for Android does. A new phone has it off, because a wrong
backlight leaves the screen dark; on the phone it was made for it works.
`q25-shell.sh backlight <phone address> try`
starts the phone with it once, `keep` makes it stay, and `off` ends it.
`backlight/build.sh` builds the original PWM source against the exact r98
kernel and installed configuration using Docker. It checks a pinned r98
sensor module's ELF module structure size as well as vermagic, and writes
a binary and provenance receipt under `image/backlight`. Image packaging
refuses a mismatching module; a one-shot boot trial remains mandatory.

`q25-shell.sh android-auto on` puts Google's Android Auto stub into the images
made from then on. Android Auto works only as a privileged app, which one
installed from Aurora Store alone is not; the full app from there goes on top of
the stub and keeps its rights. It is off unless asked for, and
`../common/image/android-auto/add.sh` downloads it, as nothing of Google's is kept here.

### Google sign-in

Google lets a phone sign in only as an app it knows, so each builder registers
their own, once and free:

1. In [Google's console](https://console.cloud.google.com/) make a project, and
   turn on the **Google Calendar API** in it.
2. Under **Google Auth Platform**, give the app a name, choose **External**, and
   press **Publish app**. Left in testing, Google signs the phone out every week.
3. Under **Clients**, create one of type **Desktop app** and download its JSON.
4. `q25-shell.sh google <that file>` puts it into the images made from then on,
   and `q25-shell.sh google off` takes it out.

Google has not checked the app, so its page warns at sign-in; go on with
**Advanced**. The file is kept in the build folder, never in git.

The startup screen shows the SableOS shield (`../common/image/splash/`).

Sound: music plays at its own sample rate (44.1, 48, 96 or 192 kHz on the
phone's headphone output), and Bluetooth takes LDAC, aptX HD, aptX, then SBC-XQ
before AAC, unless another codec was chosen for the headphones.

`q25-shell.sh update <phone address>` does it all: newest source, image, install.
The phone never updates itself: the image has no update feed, Settings has no
page for it, and the Store leaves out Marathon's versions of the phone's own
apps, which would otherwise replace SableOS's by themselves.

The image takes the version from `sable/VERSION`; its build number is the date.
It is named after both, `zinwa-q25_sableos_1.0.0_26122501.ext4`, on the PC and on
the phone, and so is its entry in the start menu. To see what a phone runs,
`cat /etc/os-release` on it, or Settings > About device.

## Pictures of every screen

`q25-shell.sh screenshots <phone address>` opens every app and its tabs on the
phone, takes a picture of each and copies them to `~/sable-screenshots`, in a
folder named after the time. Unlock the phone, plug it in and leave it alone
until it says it is done; open apps are closed. It asks for the phone's password.
`private/` holds the pages that show your own messages, people and places;
`share/` the rest. For some apps only, name the folder and then the apps:
`q25-shell.sh screenshots <phone address> ~/pictures calendar settings`.

## How fast Cosgrove answers

`q25-shell.sh questions <phone address>` asks Cosgrove on the phone 30 fixed
questions, which change nothing, and prints how long each took against how long
it may take. Your own server is used if Cosgrove is set up with one.
