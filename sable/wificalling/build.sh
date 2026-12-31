#!/bin/sh
# Builds sable-wificalling for the phone and lays it out with its service as an
# image has them, in a folder's usr/. Needs Docker.
#
#   build.sh <folder>
set -eu
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1/usr/bin" "$1/usr/lib/systemd/user/graphical-session.target.wants" "$1/usr/share/marathon-shell/services"
out=$(cd "$1" && pwd)
cache=${XDG_CACHE_HOME:-$HOME/.cache}/sable-wificalling
mkdir -p "$cache"
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/cache -e GOPATH=/cache/go -e GOCACHE=/cache/build \
    -e CGO_ENABLED=0 -e GOOS=linux -e GOARCH="${GOARCH:-arm64}" -v "$cache:/cache" -v "$here:/src:ro" -v "$out/usr/bin:/out" \
    -w /src golang:1.26-alpine go build -trimpath -buildvcs=false -ldflags "-s -w" -o /out/sable-wificalling .
cp "$here/data/sable-wificalling.service" "$out/usr/lib/systemd/user/"
ln -sf ../sable-wificalling.service "$out/usr/lib/systemd/user/graphical-session.target.wants/sable-wificalling.service"
cp "$here/data/sable-wificalling.service.json" "$out/usr/share/marathon-shell/services/"
