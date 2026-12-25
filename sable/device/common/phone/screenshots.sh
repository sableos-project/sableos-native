#!/bin/sh
# Runs on the phone as root, sent by q25-shell.sh: opens every app and its
# tabs, takes a picture of each and leaves them in $1. It presses the phone's
# own keys, by writing to the keyboard's input device, and only keys that show
# something: none that sends, calls, deletes or changes a setting.
set -eu
out=$1
only=${2:-}
owner=user
run=/run/user/$(id -u $owner)
seen=
failed=

say() {
	echo "$*" >&2
}

# The keys -----------------------------------------------------------------

keyboard=
for node in /sys/class/input/event*; do
	[ "$(cat "$node/device/name" 2>/dev/null)" != "BBQX0 keyboard" ] || keyboard=/dev/input/${node##*/}
done
[ -n "$keyboard" ] || {
	say "The keyboard was not found."
	exit 1
}

code_of() {
	case $1 in
	enter) echo 28 ;; space) echo 57 ;; menu) echo 139 ;; back) echo 158 ;;
	alt) echo 56 ;; sym) echo 100 ;;
	q) echo 16 ;; w) echo 17 ;; e) echo 18 ;; r) echo 19 ;; t) echo 20 ;;
	y) echo 21 ;; u) echo 22 ;; i) echo 23 ;; o) echo 24 ;; p) echo 25 ;;
	a) echo 30 ;; s) echo 31 ;; d) echo 32 ;; f) echo 33 ;; g) echo 34 ;;
	h) echo 35 ;; j) echo 36 ;; k) echo 37 ;; l) echo 38 ;;
	z) echo 44 ;; x) echo 45 ;; c) echo 46 ;; v) echo 47 ;; b) echo 48 ;;
	n) echo 49 ;; m) echo 50 ;;
	*)
		say "No such key: $1"
		exit 1
		;;
	esac
}

# One struct input_event of a 64-bit kernel, as printf escapes: the time,
# which the kernel fills in, then type, code and value.
event() {
	printf '\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000\\000'
	printf '\\%03o\\000\\%03o\\000\\%03o\\000\\000\\000' "$1" "$2" "$3"
}

# $1 the key, $2 1 for down and 0 for up.
key_event() {
	# shellcheck disable=SC2059 # the escapes are the point
	printf "$(event 1 "$(code_of "$1")" "$2")$(event 0 0 0)" >"$keyboard"
}

tap() {
	key_event "$1" 1
	sleep 0.05
	key_event "$1" 0
	sleep 0.1
}

# $2 while $1 is held.
with() {
	key_event "$1" 1
	sleep 0.05
	tap "$2"
	key_event "$1" 0
	sleep 0.1
}

# Stopped half way, no key stays down.
release() {
	for key in q sym alt; do
		key_event $key 0
	done
}
trap release EXIT
trap 'exit 130' INT TERM HUP

press() {
	for key in "$@"; do
		case $key in
		# The legends under Sym.
		left) with sym g ;; right) with sym j ;; up) with sym y ;; down) with sym b ;;
		appmenu) with sym m ;;
		search) with alt space ;;
		phonemenu) with alt menu ;;
		profiles)
			key_event q 1
			sleep 1
			key_event q 0
			;;
		*) tap "$key" ;;
		esac
		sleep 0.3
	done
}

# The shell ----------------------------------------------------------------

shell=$(pidof marathon-shell-bin | cut -d' ' -f1)
[ -n "$shell" ] || {
	say "The shell is not running."
	exit 1
}
picture=$(tr '\0' '\n' <"/proc/$shell/environ" | sed -n 's/^MARATHON_SCREENSHOT_PATH=//p')
picture=${picture:-/tmp/marathon-shot.png}

navigation() {
	su $owner -s /bin/sh -c "DBUS_SESSION_BUS_ADDRESS=unix:path=$run/bus busctl --user call org.marathonos.Shell \
		/org/marathonos/Shell/Navigation org.marathonos.Shell.Navigation1 $*" 2>/dev/null
}

front() {
	navigation GetForegroundApp | cut -d'"' -f2
}

# Takes the picture $1. The private ones have a folder of their own.
shot() {
	name=$1
	rm -f "$picture"
	kill -USR1 "$shell"
	n=0
	# Whole when the last chunk of a PNG is there.
	until [ "$(tail -c 8 "$picture" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 49454e44ae426082 ]; do
		n=$((n + 1))
		if [ $n -gt 50 ]; then
			say "  $name: the phone made no picture (a locked or protected screen?)"
			failed="$failed $name"
			return 0
		fi
		sleep 0.1
	done
	sum=$(sha256sum "$picture" | cut -d' ' -f1)
	case $seen in
	*"$sum"*)
		say "  $name: the same as an earlier one, left out"
		failed="$failed $name"
		return 0
		;;
	esac
	seen="$seen $sum"
	mv "$picture" "$out/$folder/$name.png"
	say "  $name"
}

home() {
	press menu
	sleep 1
}

close_app() {
	navigation CloseApp s "$1" >/dev/null || true
	sleep 0.5
}

# Opens $1 anew, at the page $2 if given. Fails when it does not come up.
open_app() {
	close_app "$1"
	# Sym alone does nothing, and keeps the screen on.
	tap sym
	if [ -n "${2:-}" ]; then
		navigation LaunchAppWithRoute sss "$1" "$2" '{}' >/dev/null || true
	else
		navigation LaunchApp s "$1" >/dev/null || true
	fi
	n=0
	until [ "$(front)" = "$1" ]; do
		n=$((n + 1))
		if [ $n -gt 40 ]; then
			say "  $1 did not open"
			failed="$failed $1"
			return 1
		fi
		sleep 0.5
	done
	sleep 4
}

# app FOLDER ID STEP...: a step is a picture's name after "=", else a key.
app() {
	folder=$1
	id=$2
	shift 2
	case " ${only:-$id} " in
	*" $id "*) ;;
	*) return 0 ;;
	esac
	say "$id"
	open_app "$id" || return 0
	for step in "$@"; do
		case $step in
		=*) shot "${step#=}" ;;
		*)
			press "$step"
			sleep 1
			;;
		esac
	done
	close_app "$id"
}

# A page of Settings.
settings() {
	folder=$1
	case " ${only:-settings} " in
	*" settings "*) ;;
	*) return 0 ;;
	esac
	open_app settings "$2" || return 0
	shot "settings-$2"
	close_app settings
}

# The screens --------------------------------------------------------------

mkdir -p "$out/share" "$out/private"
apps='shipwright-pacific calculator calendar camera clock compass contacts shoal-pilot files gallery games email
	maps music messages notes phone printtogo reader settings spaces shipwright-reef tasks terminal vault weather'

# Asleep or locked, every picture would be of nothing.
navigation LaunchApp s calculator >/dev/null || true
n=0
until [ "$(front)" = calculator ]; do
	n=$((n + 1))
	if [ $n -gt 30 ]; then
		say "The phone is locked. Unlock it and run this again."
		exit 3
	fi
	sleep 0.5
done
close_app calculator

if [ -z "$only" ]; then
	say "home"
	for id in $apps; do
		navigation CloseApp s "$id" >/dev/null || true
	done
	folder=share
	home
	shot home-apps
	press search
	sleep 1
	shot search
	press back
	home
	press phonemenu
	sleep 1
	shot phone-menu
	press back
	home
	press profiles
	sleep 1
	shot sound-profiles
	press back
	navigation ShowQuickSettings >/dev/null || true
	sleep 1
	shot quick-settings
	navigation HideQuickSettings >/dev/null || true
	home
	folder=private
	# Hub is the menu's first entry.
	press phonemenu enter
	sleep 1
	shot hub
	home
fi

app share calculator =calculator space =calculator-2 space =calculator-3 space
app share clock a =clock-alarms t =clock-timer s =clock-stopwatch w =clock-world
app share compass =compass
app share weather =weather h =weather-hourly p =weather-places
app share games =games enter =game-title enter =game
app share music =media-1 right =media-2 right =media-3 right =media-4 right =media-5 right =media-6 \
	right =media-7 right =media-8 right =media-9
app share reader =reader right =reader-2 right =reader-3
app share shipwright-reef =store c =store-categories i =store-installed
app share printtogo =print-to-go
app share vault =vault
app share spaces =spaces
app share terminal =terminal
app share camera h =camera-keys

app private phone =phone right =phone-dial
app private contacts =contacts right =contacts-favourites
app private messages =messages right =messages-archive
app private email =mail
app private calendar m =calendar-month w =calendar-week d =calendar-day a =calendar-agenda
app private notes =notes right =notes-2 right =notes-3 right =notes-4
app private tasks =tasks
app private files =files e =files-recent
app private gallery =gallery
app private maps =maps
app private shipwright-pacific =browser
app private shoal-pilot =cosgrove
app private camera =camera

for page in display sound notifications keyboard speedkeys trackpad battery quicksettings; do
	settings share $page
done
for page in wifi bluetooth accounts security about; do
	settings private $page
done

if [ -z "$only" ]; then
	# Frames, with four apps open.
	folder=share
	say "frames"
	for id in weather games clock compass; do
		open_app $id || true
	done
	home
	sleep 1
	shot home-frames
	for id in weather games clock compass; do
		close_app $id
	done
	home
fi

chown -R $owner "$out"
[ -z "$failed" ] || say "Not taken:$failed"
