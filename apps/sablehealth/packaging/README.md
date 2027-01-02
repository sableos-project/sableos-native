# Build and packaging

GitHub Actions Ubuntu 24.04 produces an independent Linux x86_64 development bundle, after native tests, coverage and Sonar pass. It contains a separate uninstrumented Release executable, README, license, preview manifest, source-commit receipt and SHA256 checksum. Runtime needs the Linux Qt libraries listed in the workflow. GitHub workflow artifacts retain coverage evidence independently.

The source ZIP matches the published PR commit and can be rebuilt on a compatible Linux host. A macOS developer build requires its own Qt/Rust toolchain and acceptance. Neither a Linux host binary nor a macOS binary is an ARM64 Linux phone package.

## ARM64 build on ai-g732

The independent runner reuses the existing SableOS-native cross SDK without an OS checkout mount. Owner-observed SDK identity:

| Property | Value |
| --- | --- |
| Local tag | `sable-q25-shell` |
| Immutable image ID | `sha256:225400419ab145d8f9583b773c86fec97b9ded3567302abf633c840fa7a797e2` |
| Container platform | `linux/amd64` |
| Output target | `aarch64-alpine-linux-musl` |
| Native source reference | `sableos-project/sableos-native` at `3d4213869756a1fc09cf759c1659f945fd117b2a` |

This identity was supplied by the owner; the image has not been executed in the author environment. The toolchain follows that native commit's Q25 shell sysroot and `/usr/local/bin/cargo-aarch64` wrapper. It uses the SDK's Alpine-patched Rust compiler/target standard library pair, pinned by image ID; it does not install CI's rustup toolchain into the SDK. Cargo enforces the core's minimum Rust version (1.85), locked dependencies and offline resolution. Actual Rust/Cargo/Qt versions are recorded during the build. Host and target Qt versions must match.

On ai-g732, clone into a new standalone directory outside the OS checkout. Use the exact commit from the delivery receipt in the detached-checkout command; an existing owner checkout is never reset or cleaned:

```sh
git clone --branch feature/sh-n2-history-ui --single-branch https://github.com/sableos-project/sablehealth.git sablehealth-sh-n2
cd sablehealth-sh-n2
git checkout --detach <commit-from-delivery-receipt>
python3 tools/docker_build.py --output /srv/sable-build/sablehealth
python3 tools/docker_build.py --output /srv/sable-build/sablehealth --build
```

The source ZIP is an exact source reference; the runner requires a Git checkout for a clean-source commit receipt. The inspected default is the immutable image ID above; no pull or SDK rebuild occurs. If the tag is rebuilt later, this runner continues using the old ID. A deliberate `--image` override must be reviewed and qualified separately.

Each execution creates a new `sh-<commit>-<random>` directory under the output parent. Defaults are four CPUs, 4 GiB memory and a 30-minute deadline. Source is mounted read-only; only the new work directory and container temporary storage are writable. The container has no network, privileged access, Docker socket, OS checkout, SSH credentials or device mount. No package installation, flashing, launch or OS build script is run.

Successful compilation requires an AArch64 ELF with the Alpine musl interpreter and no build RPATH. Outputs include `sablehealth-aarch64-alpine-dev.tar.gz`, its SHA256 file, `build-plan.json`, `build-result.json`, `build.log`, compiler/Qt versions and ELF metadata. These development files need matching target Qt runtime modules; this is not a self-contained or signed phone package. On failure, preserve the new directory and inspect its build log rather than rebuilding the shared SDK automatically. Check `build-result.json` first; `PASS_DOCKER_ARM64_BUILD_NOT_DEVICE_ACCEPTANCE` means compilation/ABI checks only.

The owner's Titan 2 OS sequence (`titan2.sh modem`, `system`, `image`, `update`) and Q25 `q25-shell.sh` command remain their separate OS workflow. Do not run them to build this app.

## Later OS integration

The current manifest is a shell integration preview. At 1.0, review Keel/app-runner imports, network/browser permissions, sandbox, identity, signing and rollback in a separate OS PR. Native device images use Alpine/postmarketOS packaging. No OS source, installed app, launcher or image is modified at SH-N1. Physical runtime acceptance remains separate for Q25, Titan 2 and Pixel 7.
