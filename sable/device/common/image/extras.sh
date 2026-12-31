#!/bin/sh
# Copies the files of extras.txt's packages, with their licences' names, and
# the dictionary into SYSTEM, from the arm64 tree they were installed in
# (a phone's shell/Containerfile).
#
# And the service for calls, texts and carrier codes, from the build container's
# /work/build and /src: the one in Marathon's release knows one SIM only, and
# refuses the calls that the shell gives it to log.
#
#   extras.sh TREE SYSTEM
set -eu
here=$(cd "$(dirname "$0")" && pwd)
tree=$1 system=$2
whisper=usr/lib/sable-whisper
grep -v '^#\|^$' "$here/extras.txt" | while read -r package; do
	apk --root "$tree" info -L "$package" | sed -n 's|^\([^ ]*/.*\)|\1|p' | while read -r file; do
		case $file in
		usr/share/fonts/noto/*UI-*) continue ;;
		usr/share/fonts/noto/*-Regular.ttf | usr/share/fonts/noto/*-Bold.ttf) ;;
		usr/share/fonts/noto/*.ttf) continue ;;
		usr/share/fonts/eb-garamond/EBGaramond12-[RI]*) ;;
		usr/share/fonts/eb-garamond/*.otf) continue ;;
		usr/share/fonts/linux-libertine/LinLibertine_R*) case $file in *_R*Z* | *.otf) continue ;; esac ;;
		usr/share/fonts/linux-libertine/*) continue ;;
		usr/share/fonts/liberation/LiberationSerif-*) ;;
		usr/share/fonts/liberation/*.ttf) continue ;;
		usr/share/fonts/*/*-Regular.[ot]tf | usr/share/fonts/*/*-Bold.[ot]tf) ;;
		usr/share/fonts/*/*-Italic.[ot]tf | usr/share/fonts/*/*-BoldItalic.[ot]tf) ;;
		usr/share/fonts/*.[ot]tf) continue ;;
		# git runs its own commands without these links and front ends.
		usr/libexec/git-core/mergetools/* | *.sample | */git-gui--askyesno) continue ;;
		usr/libexec/git-core/git-remote-http*) ;;
		usr/libexec/git-core/*) [ ! -L "$tree/$file" ] || continue ;;
		esac
		case $package in
		whisper.cpp* | libggml*)
			case $file in
			*/whisper-cli | */libwhisper.so* | */libggml.so* | */libggml-base.so* | */libggml-cpu*) ;;
			*) continue ;;
			esac
			mkdir -p "$system/$whisper"
			cp -P "$tree/$file" "$system/$whisper/"
			continue
			;;
		esac
		mkdir -p "$system/${file%/*}"
		cp -P "$tree/$file" "$system/$file"
	done
	mkdir -p "$system/usr/share/sable"
	apk --root "$tree" info --license "$package" | sed -n '1s/ license:$//;1h;2{H;x;s/\n/: /;p}' \
		>>"$system/usr/share/sable/packages.txt"
done
mkdir -p "$system/usr/share/sable"
cp -r "$tree/usr/share/sable/dictionary" "$system/usr/share/sable/"
echo "WordNet 3.1: WordNet" >>"$system/usr/share/sable/packages.txt"
echo "Atkinson Hyperlegible, Lexend, Literata: OFL-1.1" >>"$system/usr/share/sable/packages.txt"
echo "OpenDyslexic: CC-BY-3.0 AND Bitstream-Vera" >>"$system/usr/share/sable/packages.txt"
cp -r "$here/files/." "$system/"

crates=/work/build/crates
install -D -m 755 "$crates/cargo/release/marathon-telephonyd" "$system/usr/bin/marathon-telephonyd"
# The earpiece for calls over the internet too, which Marathon's release has not.
install -D -m 644 /src/crates/marathon-audiod/data/wireplumber/scripts/marathon/call-routing.lua \
	"$system/usr/share/wireplumber/scripts/marathon/call-routing.lua"
for unit in marathon-mms-bearer@ marathon-own-number@; do
	install -D -m 644 "$crates/$unit.service" "$system/usr/lib/systemd/system/$unit.service"
done
for rules in 50-marathon-mms 50-marathon-own-number; do
	install -D -m 644 "/src/crates/marathon-telephonyd/data/$rules.rules" "$system/usr/share/polkit-1/rules.d/$rules.rules"
done
