#!/bin/sh
# Runs on the phone as its user, sent by q25-shell.sh: asks Cosgrove a fixed
# list of questions and prints how long each took, against how long it may.
# None of them changes anything. They are asked with the phone's settings but
# a memory of their own, so the conversation on the phone stays as it is.
set -eu
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
own=${XDG_DATA_HOME:-$HOME/.local/share}/shoal-pilot
data=$(mktemp -d)
trap 'rm -rf "$data"' EXIT
chmod 700 "$data"
for file in settings.json cosgrove-key; do
	[ ! -e "$own/$file" ] || cp "$own/$file" "$data/"
done

late=0
asked=0
printf '%8s %6s  %s\n' took may question
# The seconds it may take, then the question. The whole answer is timed; the
# first words of a written one come sooner.
while IFS='|' read -r may question; do
	answer=$(pilotd --data-dir "$data" --ask "$question" 2>/dev/null </dev/null) || answer=
	ms=$(printf '%s\n' "$answer" | sed -n 's/^  "ms": \([0-9]*\).*/\1/p')
	via=$(printf '%s\n' "$answer" | sed -n 's/^  "via": "\(.*\)",*$/\1/p')
	text=$(printf '%s\n' "$answer" | sed -n 's/^      "text": "\(.*\)",*$/\1/p' | sed -n 1p | cut -c1-150)
	ms=${ms:-0}
	asked=$((asked + 1))
	mark=' '
	if [ "$ms" -gt $((may * 1000)) ] || [ -z "$answer" ]; then
		mark='!'
		late=$((late + 1))
	fi
	printf '%s%5s.%ss %5ss  %s\n' "$mark" $((ms / 1000)) $((ms % 1000 / 100)) "$may" "$question"
	printf '%18s%s: %s\n' '' "${via:-no answer}" "$text"
done <<'EOF'
1|What time is it?
1|What's the date?
1|What's 15% of 80?
1|12 times 7
1|Is Wi-Fi on?
1|Is Bluetooth on?
1|What's on my calendar today?
1|What do I have tomorrow?
1|When is my next meeting?
1|What's my week like?
1|Any new emails?
1|What's in the news?
1|Today's headlines
1|What can you do?
1|What do you remember about me?
3|What's the weather?
3|Will it rain tomorrow?
3|What's the weather in Boston?
12|Who wrote Dracula?
12|How tall is the Eiffel Tower?
12|When did the Titanic sink?
12|What is the capital of Japan?
12|How far is the moon?
20|Who won the World Series this year?
20|What's the latest version of Android?
20|Give me three ideas for dinner
20|How do I get red wine out of a shirt?
20|Write a short birthday message for a friend
20|Explain what a heat pump does
20|Tell me a joke
20|Is it better to stretch before or after running?
EOF
echo
echo "$((asked - late)) of $asked in time."
