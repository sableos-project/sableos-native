package main

import (
	"slices"
	"testing"
	"time"

	"github.com/damonto/ims-go/ims/sms"
)

func TestWay(t *testing.T) {
	wifi, data := network{"/a", "wlan0", 0}, network{"/b", "ccmni0", 1}
	both := wish{wifi: true, other: true}
	for _, c := range []struct {
		slot int
		home bool
		net  network
		wish wish
		want string
	}{
		{2, false, wifi, both, "wifi"},
		{2, false, wifi, wish{other: true}, ""},
		{2, true, wifi, both, ""}, // its own network comes first
		{2, false, data, both, "sim"},
		{2, false, data, wish{wifi: true}, ""},
		{1, false, data, both, ""}, // the data is its own
		{2, false, network{}, both, ""},
	} {
		if got := way(line{slot: c.slot, iccid: "8901", home: c.home}, c.net, c.wish); got != c.want {
			t.Errorf("%+v gives %q", c, got)
		}
	}
	if way(line{slot: 1}, wifi, both) != "" {
		t.Error("a slot without a SIM has a way")
	}
}

func TestSteady(t *testing.T) {
	var s steady
	at := time.Now()
	step := func(want string, after time.Duration, calling, gone bool, now string, left time.Duration) {
		t.Helper()
		at = at.Add(after)
		if got, wait := s.choose(want, at, calling, gone); got != now || wait != left {
			t.Errorf("%q, %v", got, wait)
		}
	}
	step("wifi", 0, false, false, "", waitToStart)
	step("", time.Second, false, false, "", 0) // the network was gone for a moment
	step("wifi", time.Second, false, false, "", waitToStart)
	step("wifi", waitToStart, false, false, "wifi", 0)
	step("", 0, true, false, "wifi", 0) // not during a call
	step("", 0, false, false, "wifi", waitToEnd)
	step("", waitToEnd, false, false, "", 0)
	step("wifi", 0, false, false, "", waitToStart)
	step("wifi", waitToStart, false, false, "wifi", 0)
	step("", 0, true, true, "", 0) // the Wi-Fi is gone
}

func TestChosen(t *testing.T) {
	found := wishes("8901 wifi sim\n8902 sim\n8903\n\n")
	if len(found) != 2 || found["8901"] != (wish{true, true}) || found["8902"] != (wish{other: true}) {
		t.Error(found)
	}
	if switchedOff("calls=1\noff=2\n") != 2 || switchedOff("calls=1\n") != 0 {
		t.Error("the wrong SIM is off")
	}
}

func TestToPort(t *testing.T) {
	for _, header := range [][]byte{{6, 5, 4, 0x0b, 0x84, 0x23, 0xf0}, {11, 0, 3, 1, 2, 1, 5, 4, 0x0b, 0x84, 0x23, 0xf0}} {
		if port, ok := toPort(header); !ok || port != 2948 {
			t.Errorf("% x is for %d", header, port)
		}
	}
	for _, header := range [][]byte{nil, {5, 0, 3, 1, 2, 1}, {3, 5, 4, 1}} {
		if _, ok := toPort(header); ok {
			t.Errorf("% x is for a port", header)
		}
	}
}

func TestAPictureNoticeOfTwoTexts(t *testing.T) {
	var p pushes
	now := time.Now()
	segment := func(from string, sequence byte, data string) sms.Incoming {
		header := []byte{11, 0, 3, 7, 2, sequence, 5, 4, 0x0b, 0x84, 0x23, 0xf0}
		return sms.Incoming{From: from, UserDataHeader: header, UserData: append(slices.Clone(header), data...)}
	}
	if p.add(segment("1", 2, "world"), now) != nil || p.add(segment("2", 1, "other"), now) != nil {
		t.Error("half a notice is one")
	}
	if got := string(p.add(segment("1", 1, "hello "), now)); got != "hello world" {
		t.Errorf("%q", got)
	}
	// Its other half never came.
	if p.add(segment("2", 2, "late"), now.Add(2*time.Hour)) != nil {
		t.Error("an old half was used")
	}
	alone := []byte{6, 5, 4, 0x0b, 0x84, 0x23, 0xf0}
	if got := string(p.add(sms.Incoming{UserDataHeader: alone, UserData: append(slices.Clone(alone), "one"...)}, now)); got != "one" {
		t.Errorf("%q", got)
	}
	if p.add(sms.Incoming{Text: "hi", UserData: []byte("hi")}, now) != nil {
		t.Error("a text is a notice")
	}
}

func TestAFailedSignInTriesAgainWhenAsked(t *testing.T) {
	s := &session{again: make(chan struct{})}
	s.retry() // nothing waits: not kept for later
	if next := s.rest(t.Context(), time.Millisecond); next != 2*time.Millisecond {
		t.Error("next", next)
	}
	done := make(chan time.Duration)
	go func() { done <- s.rest(t.Context(), time.Hour) }()
	for {
		s.retry()
		select {
		case next := <-done:
			if next != firstRetry {
				t.Error("next", next)
			}
			return
		case <-time.After(time.Millisecond):
		}
	}
}

func TestCaller(t *testing.T) {
	for _, c := range [][3]string{
		{"+15555550100", "", "+15555550100"},
		{"", "tel:+15555550100;phone-context=x", "+15555550100"},
		{"", "sip:+15555550100@ims.example;user=phone", "+15555550100"},
		{"", "sip:anonymous@anonymous.invalid", ""},
	} {
		if got := caller(c[0], c[1]); got != c[2] {
			t.Errorf("%q gives %q", c, got)
		}
	}
}
