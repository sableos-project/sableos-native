#!/bin/sh
# The pages, over a stand-in for the games. GAMES_QML, a build's directory
# with MarathonApp/Games in it, runs them over the real ones.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
: "${KEEL_QML:?set KEEL_QML to the qml dir of a Keel build}"
runner=${QMLTESTRUNNER:-$(qtpaths6 --query QT_INSTALL_BINS)/qmltestrunner}
QML_XHR_ALLOW_FILE_READ=1 QT_FORCE_STDERR_LOGGING=1 QT_QPA_PLATFORM=offscreen exec "$runner" -import "$KEEL_QML" \
	-import "$here/../../../marathon-silica" -import "$here/stubs" ${GAMES_QML:+-import "$GAMES_QML"} \
	-input "$here" "$@"
