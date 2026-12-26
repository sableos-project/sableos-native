#!/bin/sh
# SableOS's look and navigation on Marathon's shell QML, with the C++ and Rust
# singletons stubbed (tests/ui/stubs) at the Zinwa Q25's screen size:
#
#   scripts/keel-host.sh sh sable/shell/tests/run.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
runner=${QMLTESTRUNNER:-$(qtpaths6 --query QT_INSTALL_BINS)/qmltestrunner}
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

# Marathon's stubs, with the real SableLook, icons and a Q25-sized screen.
module=$stage/tests/ui/stubs/MarathonOS/Shell
mkdir -p "$module"
ln -s "$root/shell" "$stage/shell"
ln -s "$root/sable" "$stage/sable"
ln -s "$root"/tests/ui/stubs/MarathonOS/Shell/* "$module/"
rm "$module/qmldir" "$module/SableLook.qml" "$module/Constants.qml" "$module/GlyphIcon.qml" "$module/MAppIcon.qml"
ln -s "$here/Q25Constants.qml" "$module/Constants.qml"
# As a file of the stub module: a singleton cannot import its own module here.
sed '/^import MarathonOS.Shell$/d' "$root/sable/shell/qml/SableLook.qml" >"$module/SableLook.qml"
ln -s "$root/sable/apps/ui/Look.js" "$module/Look.js"
ln -s "$root/sable/shell/fonts" "$module/../fonts"
up=../../../../..
sed -e "s|^GlyphIcon .*|GlyphIcon 1.0 $up/shell/qml/ui/GlyphIcon.qml|" \
	-e "s|^MAppIcon .*|MAppIcon 1.0 $up/shell/qml/ui/MAppIcon.qml|" \
	"$root/tests/ui/stubs/MarathonOS/Shell/qmldir" >"$module/qmldir"
for type in SableDock SableProfiles SableSystemMenu SableWaitingCall SablePrivacyScreen SableWordBar; do echo "$type 1.0 $up/sable/shell/qml/$type.qml"; done >>"$module/qmldir"

# The keys that feel touch, and a field to type in (tst_sablewordbar.qml).
for type in TrackpadInput InputMethodEngine; do
	ln -s "$here/${type}Stub.qml" "$module/$type.qml"
	echo "singleton $type 1.0 $type.qml" >>"$module/qmldir"
done
rm "$module/InputContext.qml"
ln -s "$here/FieldContext.qml" "$module/InputContext.qml"

KEEL_DCONF_FILE=$stage/dconf.json QML_NO_TOUCH_COMPRESSION=1 QT_FORCE_STDERR_LOGGING=1 QT_QPA_PLATFORM=offscreen "$runner" \
	-import "$root/marathon-silica" -import "$stage/tests/ui/stubs" ${KEEL_QML:+-import "$KEEL_QML"} -input "${1:-$here}"
