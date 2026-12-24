#!/bin/sh
# Puts what starts sabled's services and timers into SYSTEM: a D-Bus file and
# a user unit for each service, and the units that run at sign-in and hourly.
# Print To Go's port is opened on Wi-Fi only.
#
#   install.sh SYSTEM
set -eu
units=$1/usr/lib/systemd/user names=$1/usr/share/dbus-1/services
mkdir -p "$units/graphical-session.target.wants" "$names" "$1/etc/nftables.d"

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
for unit in sable-arm.service sable-rain.timer; do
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
