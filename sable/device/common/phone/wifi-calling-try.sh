#!/bin/sh
# Runs on the build machine: builds Wi-Fi calling (sable/wificalling), sends it
# to a phone, and signs in to the carrier once over the Wi-Fi the phone uses.
# ModemManager stops for that: no calls, texts or mobile data for up to two
# minutes. Nothing stays on the phone. Give the ssh command that reaches it as
# root; -v before it says every step.
#
#   sable/device/common/phone/wifi-calling-try.sh ssh root@<phone>
set -eu
here=$(cd "$(dirname "$0")" && pwd)
verbose=
if [ "${1:-}" = -v ]; then
    verbose=-v
    shift
fi
[ $# -gt 1 ] || { sed -n '2,9s/^# \{0,1\}//p' "$0"; exit 2; }

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
echo "== Building"
"${CONTAINER_ENGINE:-docker}" run --rm -v "$here/../../../wificalling:/src:ro" -v "$out:/out" -v sable-wificalling:/go \
    -w /src -e CGO_ENABLED=0 -e GOARCH=arm64 -e GOCACHE=/go/cache -e OWNER="$(id -u):$(id -g)" golang:1.26-alpine \
    sh -euc 'go build -trimpath -buildvcs=false -ldflags "-s -w" -o /out/try . && chown "$OWNER" /out/try'

echo "== Signing in from the phone (no service for up to two minutes)"
# ModemManager starts again whatever ends this.
"$@" "set -eu
at=\$(mktemp -d)
trap 'rm -rf \"\$at\"; systemctl start ModemManager' EXIT
trap 'exit 1' HUP INT TERM
cat >\"\$at/try\"
chmod +x \"\$at/try\"
systemctl stop ModemManager
\"\$at/try\" try $verbose" <"$out/try" && echo "== done" || echo "== done, not signed in"
