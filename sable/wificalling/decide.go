package main

import (
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// line is a SIM and its modem, as ModemManager tells it.
type line struct {
	slot    int
	path    string
	iccid   string
	network string // of the SIM: country and network
	imei    string
	home    bool // registered in its own network
}

// network is the way to the internet that the phone uses.
type network struct {
	id    string // changes when the way does
	iface string
	slot  int // of the SIM it goes by, 0 for none
}

// wish is what the person chose for a SIM.
type wish struct {
	wifi  bool // over Wi-Fi
	other bool // over the other SIM's mobile data
}

const (
	overWifi  = "wifi"
	overOther = "sim"
)

// way says how a SIM's calls are to go: over Wi-Fi, over the other SIM's
// mobile data, or "" by its own network. That one comes first, unless the SIM
// roams: the network sends calls to where the SIM signed in last, so two at
// once would take them from each other.
func way(l line, net network, w wish) string {
	switch {
	case l.home || l.iccid == "" || net.iface == "":
		return ""
	case net.slot == 0 && w.wifi:
		return overWifi
	case net.slot != 0 && net.slot != l.slot && w.other:
		return overOther
	}
	return ""
}

const (
	// A SIM is often without its network for a moment.
	waitToStart = 8 * time.Second
	// Its own network has to last before the calls go back to it.
	waitToEnd = 20 * time.Second
)

// steady lets a choice through once it has held for a while.
type steady struct {
	now, next string
	since     time.Time
}

// choose gives the choice in force, and how long until another may be, 0 for
// no other. During a call nothing changes, unless the way itself is gone.
func (s *steady) choose(want string, at time.Time, calling, gone bool) (string, time.Duration) {
	if want == s.now || (calling && !gone) {
		s.next = s.now
		return s.now, 0
	}
	if want != s.next {
		s.next, s.since = want, at
	}
	wait := waitToStart
	if s.now != "" {
		wait = waitToEnd
		if gone {
			wait = 0
		}
	}
	if left := wait - at.Sub(s.since); left > 0 {
		return s.now, left
	}
	s.now = want
	return s.now, 0
}

func folder(variable, fallback string) string {
	if dir := os.Getenv(variable); dir != "" {
		return filepath.Join(dir, "marathon")
	}
	return filepath.Join(os.Getenv("HOME"), fallback, "marathon")
}

// wishes reads what the shell keeps for each SIM, by its ICCID: a line each
// with what is on (crates/marathon-shell-native/src/cards.rs).
func wishes(text string) map[string]wish {
	found := make(map[string]wish)
	for row := range strings.Lines(text) {
		words := strings.Fields(row)
		if len(words) < 2 {
			continue
		}
		var w wish
		for _, word := range words[1:] {
			w.wifi = w.wifi || word == overWifi
			w.other = w.other || word == overOther
		}
		found[words[0]] = w
	}
	return found
}

// switchedOff is the slot of the SIM that the person switched off, or 0
// (crates/marathon-rt/src/sims.rs).
func switchedOff(text string) int {
	for row := range strings.Lines(text) {
		if slot, ok := strings.CutPrefix(strings.TrimSpace(row), "off="); ok {
			n, _ := strconv.Atoi(slot)
			return n
		}
	}
	return 0
}

func chosen() (map[string]wish, int) {
	// Without the files nothing is on.
	text, _ := os.ReadFile(filepath.Join(folder("XDG_DATA_HOME", ".local/share"), "wifi-calling"))
	sims, _ := os.ReadFile(filepath.Join(folder("XDG_STATE_HOME", ".local/state"), "sims"))
	return wishes(string(text)), switchedOff(string(sims))
}
