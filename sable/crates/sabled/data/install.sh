#!/bin/sh
# Puts what starts sabled's services and timers into SYSTEM: a D-Bus file and
# a user unit for each service, and the units that run at sign-in and hourly.
# Print To Go's port is opened on Wi-Fi only. Vault's rules for Android apps
# are put in force by root, when they change and when Android starts. Wireless
# Android Auto runs in an image that has Google's stub for it.
#
#   install.sh SYSTEM
set -eu
units=$1/usr/lib/systemd/user names=$1/usr/share/dbus-1/services
system=$1/usr/lib/systemd/system
mkdir -p "$units/graphical-session.target.wants" "$units/deckard-session.service.d" "$names" \
	"$system/multi-user.target.wants" "$1/etc/nftables.d"

service() {
	job=$(printf %s "$1" | tr '[:upper:]' '[:lower:]')
	cat >"$names/org.sableos.$1.service" <<-EOF
		[D-BUS Service]
		Name=org.sableos.$1
		Exec=/usr/bin/sabled $job
		SystemdService=sable-$job.service
	EOF
	cat >"$units/sable-$job.service" <<-EOF
		[Unit]
		Description=SableOS $2
		PartOf=graphical-session.target

		[Service]
		Type=dbus
		BusName=org.sableos.$1
		ExecStart=/usr/bin/sabled $job
	EOF
}
service Tasks "tasks"
service Tools "weather and compass"
service Reader "books"
service Print "printer"
service Work "Work space"
service Contacts "contact files"
service Sound "sound outputs and equalizer"
service Podcasts "podcasts"
service News "headlines"
service Apps "what Android apps can do"

# What Cosgrove hears, by the names pilotd knows it by.
cat >"$names/org.shipwright.Pilot.Voice.service" <<-EOF
	[D-BUS Service]
	Name=org.shipwright.Pilot.Voice
	Exec=/usr/bin/sabled listen
	SystemdService=shoal-pilot-voice.service
EOF
cat >"$units/shoal-pilot-voice.service" <<-EOF
	[Unit]
	Description=SableOS speech recognition
	PartOf=graphical-session.target

	[Service]
	Type=dbus
	BusName=org.shipwright.Pilot.Voice
	ExecStart=/usr/bin/sabled listen
EOF

cat >"$units/sable-arm.service" <<-EOF
	[Unit]
	Description=SableOS reminders and weather timers
	PartOf=graphical-session.target
	After=graphical-session.target

	[Service]
	Type=oneshot
	ExecStart=/usr/bin/sabled arm
EOF
cat >"$units/sable-rain.service" <<-EOF
	[Unit]
	Description=SableOS rain alert

	[Service]
	Type=oneshot
	ExecStart=/usr/bin/sabled rain
EOF
cat >"$units/sable-rain.timer" <<-EOF
	[Unit]
	Description=SableOS rain alert, every hour
	PartOf=graphical-session.target

	[Timer]
	OnActiveSec=10min
	OnUnitActiveSec=1h
	RandomizedDelaySec=5min
EOF
cat >"$units/sable-news-refresh.service" <<-EOF
	[Unit]
	Description=SableOS headlines, read ahead

	[Service]
	Type=oneshot
	ExecStart=/usr/bin/sabled news-refresh
EOF
cat >"$units/sable-news-refresh.timer" <<-EOF
	[Unit]
	Description=SableOS headlines, every hour the phone is awake
	PartOf=graphical-session.target

	[Timer]
	OnActiveSec=15min
	OnUnitActiveSec=1h
	RandomizedDelaySec=5min
EOF
# The equalizer: sabled writes its file, starts it and stops it.
cat >"$units/sable-equalizer.service" <<-EOF
	[Unit]
	Description=SableOS equalizer
	PartOf=graphical-session.target pipewire.service
	Requisite=pipewire.service
	After=pipewire.service wireplumber.service

	[Service]
	ExecStart=/usr/bin/pipewire -c %h/.local/share/sable/equalizer.conf
	Restart=on-failure
	RestartSec=2
EOF
for unit in sable-arm.service sable-rain.timer sable-news-refresh.timer; do
	ln -sf "../$unit" "$units/graphical-session.target.wants/$unit"
done

cat >"$1/etc/nftables.d/60_sable_print.nft" <<-EOF
	#!/usr/sbin/nft -f

	table inet filter {
	        chain input {
	                iifname "wl*" tcp dport 8631 accept comment "Print To Go, while it is on"
	                iifname "wl*" udp dport 5353 accept comment "Print To Go, found by computers"
	        }
	}
EOF

cat >"$units/deckard-session.service.d/50-sable.conf" <<-EOF
	[Service]
	ExecStartPost=-/bin/touch %t/sable-android-started
EOF
cat >"$system/sable-android.path" <<-EOF
	[Unit]
	Description=SableOS rules for Android apps, when they change or Android starts

	[Path]
	PathChanged=/home/user/.config/marathon/app-rules.json
	PathChanged=/run/user/1000/sable-android-started
EOF
cat >"$system/sable-android.service" <<-EOF
	[Unit]
	Description=SableOS rules for Android apps
	# Vault may change many in a row.
	StartLimitIntervalSec=0

	[Service]
	Type=oneshot
	ExecStart=/usr/bin/sabled android
	StateDirectory=sable
	TimeoutStartSec=5min
EOF
cat >"$system/sable-android-app.path" <<-EOF
	[Unit]
	Description=SableOS questions about an Android app

	[Path]
	PathChanged=/run/user/1000/sable-android-app
EOF
cat >"$system/sable-android-app.service" <<-EOF
	[Unit]
	Description=SableOS look at an Android app
	StartLimitIntervalSec=0

	[Service]
	Type=oneshot
	ExecStart=/usr/bin/sabled android-app
	StateDirectory=sable
	TimeoutStartSec=1min
EOF
cat >"$units/sable-car.service" <<-EOF
	[Unit]
	Description=SableOS wireless Android Auto
	ConditionPathExists=/usr/share/deckard/overlay/system/priv-app/SableAndroidAuto
	PartOf=graphical-session.target
	After=graphical-session.target

	[Service]
	ExecStart=/usr/bin/sabled car
	# It ends when Bluetooth does.
	Restart=always
	RestartSec=15
EOF
ln -sf ../sable-car.service "$units/graphical-session.target.wants/sable-car.service"
cat >"$system/sable-car.socket" <<-EOF
	[Unit]
	Description=SableOS way to Android Auto in Android

	[Socket]
	ListenStream=/run/sable-car
	SocketUser=user
	SocketMode=0600
	Accept=yes
	MaxConnections=4
EOF
cat >"$system/sable-car@.service" <<-EOF
	[Unit]
	Description=SableOS Android Auto for a car

	[Service]
	ExecStart=/usr/bin/sabled car-android
	StandardInput=socket
	StandardOutput=journal
EOF
mkdir -p "$system/sockets.target.wants"
ln -sf ../sable-car.socket "$system/sockets.target.wants/sable-car.socket"
for path in sable-android.path sable-android-app.path; do
	ln -sf "../$path" "$system/multi-user.target.wants/$path"
done
