#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
runner=${QMLTESTRUNNER:-$(qtpaths6 --query QT_INSTALL_BINS)/qmltestrunner}
# Each suite gets its own real session bus and dconf configuration. Some Keel
# components use the system dconf backend as well as the JSON test backend.
# Without a session bus, dconf cannot commit under headless Qt.
command -v dbus-run-session >/dev/null
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/config"
input=${1:-$here}
# Every touch report as it comes, as in the shell (main.cpp).
XDG_CONFIG_HOME="$stage/config" dbus-run-session -- env \
	KEEL_DCONF_FILE="$stage/dconf.json" QML_NO_TOUCH_COMPRESSION=1 QT_FORCE_STDERR_LOGGING=1 QT_QPA_PLATFORM=offscreen "$runner" \
	-import "$here/../../marathon-silica" -import "$here/stubs" ${KEEL_QML:+-import "$KEEL_QML"} -input "$input"
