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

`q25-shell.sh` builds the shell on an x86_64 Linux PC with Docker or Podman and
runs it on the phone over ssh until the next restart. Nothing is flashed.

```sh
sable/device/zinwa-q25/q25-shell.sh build
sable/device/zinwa-q25/q25-shell.sh deploy <phone address>
sable/device/zinwa-q25/q25-shell.sh revert <phone address>
```

The build cross-compiles (`shell/toolchain.cmake`) in a container that has the
packages Marathon's CI installs and the phone's arm64 libraries
(`shell/Containerfile`). It builds the branch `q25/26121101-first-slice`:
SableOS on the Marathon release the phone runs. `q25-shell.sh check` runs CI's
whole build and test locally.
