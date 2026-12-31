#!/bin/sh
# QML reads the device's profile as DeviceProfile.<name>. A name that the shell
# does not put there (deviceProfileMap in shell/main.cpp) is undefined, with no
# error, and what depends on it never shows.
set -eu
root=${1:-$(cd "$(dirname "$0")/../.." && pwd)}
given=$(sed -n '/deviceProfileMap(/,/^}/s/.*{QStringLiteral("\([A-Za-z]*\)").*/\1/p' "$root/shell/main.cpp")
[ -n "$given" ] || { echo "shell/main.cpp: no deviceProfileMap" >&2; exit 1; }
status=0
for name in $(find "$root/shell/qml" "$root/sable/shell/qml" -type f -name '*.qml' \
	-exec sed -n 's/^[[:space:]]*\/\/.*//;s/.*[^A-Za-z]DeviceProfile\.\([A-Za-z]*\).*/\1/p' {} + | sort -u); do
	echo "$given" | grep -qx "$name" || {
		echo "DeviceProfile.$name is read in QML, but shell/main.cpp does not give it"
		status=1
	}
done
exit $status
