#!/bin/sh
# Runs on the build machine: builds Wi-Fi calling (sable/wificalling), sends it
# to a phone, and signs in to the carrier once over the Wi-Fi the phone uses.
# ModemManager stops for that: no calls, texts or mobile data for up to three
# minutes. Nothing stays on the phone. Give the ssh command that reaches it as
# root; -v before it says every step, -s 2 takes the second SIM (MediaTek only).
#
#   sable/device/common/phone/wifi-calling-try.sh [-v] [-s 1|2] ssh root@<phone>
set -eu
here=$(cd "$(dirname "$0")" && pwd)
options=
while :; do
    case "${1:-}" in
    -v) options="$options -v" ;;
    -s)
        case "${2:-}" in 1 | 2) ;; *) echo "-s is 1 or 2" >&2; exit 2 ;; esac
        options="$options -sim $2"
        shift
        ;;
    *) break ;;
    esac
    shift
done
[ $# -gt 1 ] || { sed -n '2,9s/^# \{0,1\}//p' "$0"; exit 2; }

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
echo "== Building"
"${CONTAINER_ENGINE:-docker}" run --rm -v "$here/../../../wificalling:/src:ro" -v "$out:/out" -v sable-wificalling:/go \
    -w /src -e CGO_ENABLED=0 -e GOARCH=arm64 -e GOCACHE=/go/cache -e OWNER="$(id -u):$(id -g)" golang:1.26-alpine \
    sh -euc 'apk add -q patch && sh build.sh /out/try && chown "$OWNER" /out/try'

echo "== Signing in from the phone (no service for up to three minutes)"
# ModemManager starts again whatever ends this.
"$@" "set -eu
at=\$(mktemp -d)
trap 'rm -rf \"\$at\"; systemctl start ModemManager' EXIT
trap 'exit 1' HUP INT TERM
cat >\"\$at/try\"
chmod +x \"\$at/try\"
systemctl stop ModemManager
\"\$at/try\" try$options" <"$out/try" && echo "== done" || echo "== done, not signed in"
