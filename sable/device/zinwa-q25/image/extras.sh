#!/bin/sh
# Copies the files of extras.txt's packages into SYSTEM, from the arm64 tree
# they were installed in (shell/Containerfile), with their licences' names.
#
#   extras.sh TREE SYSTEM
set -eu
here=$(cd "$(dirname "$0")" && pwd)
tree=$1 system=$2
grep -v '^#\|^$' "$here/extras.txt" | while read -r package; do
	apk --root "$tree" info -L "$package" | sed -n 's|^\([^ ]*/.*\)|\1|p' | while read -r file; do
		case $file in
		# git runs its own commands without these links and front ends.
		usr/libexec/git-core/mergetools/* | *.sample | */git-gui--askyesno) continue ;;
		usr/libexec/git-core/git-remote-http*) ;;
		usr/libexec/git-core/*) [ ! -L "$tree/$file" ] || continue ;;
		esac
		mkdir -p "$system/${file%/*}"
		cp -P "$tree/$file" "$system/$file"
	done
	mkdir -p "$system/usr/share/sable"
	apk --root "$tree" info --license "$package" | sed -n '1s/ license:$//;1h;2{H;x;s/\n/: /;p}' \
		>>"$system/usr/share/sable/packages.txt"
done
cp -r "$here/files/." "$system/"
