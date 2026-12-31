package main

import (
	"bytes"
	"errors"
	"log/slog"
	"os"
	"slices"
	"strings"
	"testing"

	"golang.org/x/sys/unix"
)

func TestCarriers(t *testing.T) {
	if _, err := carriers(); err != nil {
		t.Fatal(err)
	}
	if _, err := configuration("000000000000000", slog.Default()); err != nil {
		t.Fatal(err)
	}
}

func TestWays(t *testing.T) {
	list, err := ways("310240")
	if err != nil {
		t.Fatal(err)
	}
	if list[0] != (way{}) || len(list) != 12 || !slices.Contains(list, way{home: "310260"}) {
		t.Errorf("%v", list)
	}
	if list, _ := ways("23420"); len(list) != 2 {
		t.Errorf("%v", list)
	}
}

func TestNamed(t *testing.T) {
	card, err := newCard(t, &simReader{modem: &fakeModem{}})
	if err != nil {
		t.Fatal(err)
	}
	as := named{card, way{home: "310260", first: "6"}}
	if name := as.AKAIdentityState().Pseudonym; name != "6"+card.IMSI()+"@nai.epc.mnc260.mcc310.3gppnetwork.org" {
		t.Errorf("the name is %s", name)
	}
	if state := (named{card, way{}}).AKAIdentityState(); state.HasPseudonym() || (named{card, way{}}).MNC() != "240" {
		t.Errorf("%+v", state)
	}
}

func TestLogKeepsSecrets(t *testing.T) {
	var out bytes.Buffer
	log := slog.New(privateLog{slog.NewTextHandler(&out, &slog.HandlerOptions{Level: slog.LevelDebug})})
	log.With("imsi", "310240000000001").Debug("at 10.20.30.40 and 2607:fb90:1:2::3, for sip:+15555550100@ims.example",
		"err", errors.New("0310240000000001@nai.epc.example refused"), "number", 15555550100,
		"key", "00112233445566778899aabbccddeeff", slog.Group("x", "to", "+1 555-555-0100"), "stage", "ims_starting", "port", 4500)
	for _, secret := range []string{"31024", "10.20", "fb90", "5555", "555-0100", "example", "aabb"} {
		if strings.Contains(out.String(), secret) {
			t.Errorf("%q is in %s", secret, out.String())
		}
	}
	for _, kept := range []string{"ims_starting", "4500", "refused"} {
		if !strings.Contains(out.String(), kept) {
			t.Errorf("%q is not in %s", kept, out.String())
		}
	}
}

func TestPort(t *testing.T) {
	pair, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_STREAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	modem, ours := os.NewFile(uintptr(pair[0]), "modem"), &port{file: os.NewFile(uintptr(pair[1]), "port")}
	defer modem.Close()
	defer ours.Close()
	if _, err := modem.WriteString("\r\n+CREG: 1\r\n\r\nOK\r\n"); err != nil { // of before
		t.Fatal(err)
	}
	go func() {
		buffer := make([]byte, 64)
		for _, answer := range []string{"\r\n+CGSN: 1\r\n\r\nO|K\r\n", "\r\n+CME ERROR: 100\r\n"} {
			_, _ = modem.Read(buffer)
			for part := range strings.SplitSeq(answer, "|") {
				_, _ = modem.WriteString(part)
			}
		}
	}()
	if answer, err := ours.Ask(t.Context(), "AT+CGSN"); err != nil || !strings.Contains(answer, "+CGSN: 1") || strings.Contains(answer, "CREG") {
		t.Errorf("%q, %v", answer, err)
	}
	if _, err := ours.Ask(t.Context(), "AT+X"); err == nil || !strings.Contains(err.Error(), "+CME ERROR: 100") {
		t.Errorf("%v", err)
	}
}
