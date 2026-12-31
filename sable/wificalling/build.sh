#!/bin/sh
# Builds Wi-Fi calling with our changes to ims-go (patches/), without touching
# this folder: sh build.sh <the program's file> [test]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$here"/*.go "$here"/go.mod "$here"/go.sum "$here"/*.json "$work"
cd "$work"
go mod vendor
for change in "$here"/patches/*.patch; do
    patch -d vendor/github.com/damonto/ims-go -p1 <"$change"
done
if [ "${2:-}" = test ]; then
    GOARCH= go vet .
    GOARCH= go test .
fi
CGO_ENABLED=0 go build -mod=vendor -trimpath -buildvcs=false -ldflags "-s -w" -o "$1" .
