#!/bin/sh
# The controls every SableOS app shares (sable/apps/ui), at the screens of the
# phones in devices/:
#
#   scripts/keel-host.sh sh sable/apps/tests/run.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
: "${KEEL_QML:?set KEEL_QML to the qml dir of a Keel build}"
runner=${QMLTESTRUNNER:-$(qtpaths6 --query QT_INSTALL_BINS)/qmltestrunner}
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ln -s "$root/sable/apps/ui" "$stage/ui"
mkdir "$stage/tests"
cp "$here"/*.qml "$stage/tests/"
{
	printf '.pragma library\nconst phones = '
	python3 "$root/tools/devices/devices.py" screens
} >"$stage/tests/Phones.js"
printf '{"/desktop/sailfish/silica/hints_enabled": false}\n' >"$stage/dconf.json"
KEEL_DCONF_FILE=$stage/dconf.json QT_FORCE_STDERR_LOGGING=1 QT_QPA_PLATFORM=offscreen "$runner" \
	-import "$KEEL_QML" -import "$root/marathon-silica" -input "$stage/tests" "$@"
