#!/bin/sh
# Builds sable-wificalling for the phone and lays it out with its service as an
# image has them, in a folder's usr/. Needs Docker.
#
#   build.sh <folder>
set -eu
lists_rev=16739dfd610941024ae38495315cecd4f8e88a54
lists_sum=c68e45fb46da006bdddbd00cf326a77c2e7717fb5db7da2310ed1b81606654cd
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1/usr/bin" "$1/usr/lib/systemd/user/graphical-session.target.wants" "$1/usr/share/marathon-shell/services"
out=$(cd "$1" && pwd)
cache=${XDG_CACHE_HOME:-$HOME/.cache}/sable-wificalling
mkdir -p "$cache"
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/cache -e GOPATH=/cache/go -e GOCACHE=/cache/build \
    -e CGO_ENABLED=0 -e GOOS=linux -e GOARCH="${GOARCH:-arm64}" -v "$cache:/cache" -v "$here:/src:ro" -v "$out/usr/bin:/out" \
    -w /src golang:1.26-alpine go build -trimpath -buildvcs=false -ldflags "-s -w" -o /out/sable-wificalling .
# The access points of all carriers (Apache 2.0), by network and SIM.
list=$cache/apns-conf-$lists_sum.xml
if ! echo "$lists_sum  $list" | sha256sum -c --status 2>/dev/null; then
    curl -fsSL --retry 5 -o "$list.new" \
        "https://raw.githubusercontent.com/LineageOS/android_vendor_apn/$lists_rev/upstream/apns-conf.xml"
    echo "$lists_sum  $list.new" | sha256sum -c --quiet
    mv "$list.new" "$list"
fi
mkdir -p "$out/usr/share/sable-wificalling"
cp "$list" "$out/usr/share/sable-wificalling/apns-conf.xml"
cp "$here/data/sable-wificalling.service" "$out/usr/lib/systemd/user/"
ln -sf ../sable-wificalling.service "$out/usr/lib/systemd/user/graphical-session.target.wants/sable-wificalling.service"
cp "$here/data/sable-wificalling.service.json" "$out/usr/share/marathon-shell/services/"
