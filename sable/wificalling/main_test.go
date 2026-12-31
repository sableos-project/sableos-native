package main

import (
	"bytes"
	"errors"
	"log/slog"
	"strings"
	"testing"
)

func TestCarriers(t *testing.T) {
	if _, err := carriers(); err != nil {
		t.Fatal(err)
	}
	if _, err := configuration(line{imei: "000000000000000"}, network{iface: "wlan0"}, addresses[0], slog.Default()); err != nil {
		t.Fatal(err)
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
