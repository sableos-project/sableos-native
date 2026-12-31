package main

import (
	"context"
	"encoding/hex"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"testing"

	"github.com/damonto/wwan-go/apdu"
	"github.com/damonto/wwan-go/sim"
)

// fakeModem answers as a modem with a made-up SIM.
type fakeModem struct {
	files map[string]string // "file" or "file/record": what is in it
	old   bool              // describes files as a SIM, not as a USIM
	auth  []string          // the answers to sign-ins
	asked []string
}

func (m *fakeModem) Close() error { return nil }

func (m *fakeModem) Ask(_ context.Context, command string) (string, error) {
	m.asked = append(m.asked, command)
	if strings.HasPrefix(command, "AT+CSIM=") {
		answer := m.auth[0]
		m.auth = m.auth[1:]
		return fmt.Sprintf("\r\n+CSIM: %d,\"%s\"\r\n\r\nOK\r\n", len(answer), answer), nil
	}
	var kind, file, p1, p2, p3 int
	if _, err := fmt.Sscanf(command, "AT+CRSM=%d,%d,%d,%d,%d", &kind, &file, &p1, &p2, &p3); err != nil {
		return "", err
	}
	name := fmt.Sprintf("%04X", file)
	data, plain := m.files[name]
	record, records := m.files[name+"/1"]
	switch {
	case !plain && !records:
		return "\r\n+CRSM: 106,130\r\n\r\nOK\r\n", nil
	case kind == getResponse && m.old:
		if p3 != 15 {
			return "\r\n+CRSM: 103,15\r\n\r\nOK\r\n", nil
		}
		if records {
			return fmt.Sprintf("\r\n+CRSM: 144,0,\"0000%04X%s04000000000001%02X\"\r\n\r\nOK\r\n", len(record)/2, name, len(record)/2), nil
		}
		return fmt.Sprintf("\r\n+CRSM: 144,0,\"0000%04X%s0400000000000000\"\r\n\r\nOK\r\n", len(data)/2, name), nil
	case kind == getResponse && records:
		return fmt.Sprintf("\r\n+CRSM: 144,0,\"620B82050221%04X018002%04X\"\r\n\r\nOK\r\n", len(record)/2, len(record)/2), nil
	case kind == getResponse:
		return fmt.Sprintf("\r\n+CRSM: 144,0,\"6208820241218002%04X\"\r\n\r\nOK\r\n", len(data)/2), nil
	case kind == readRecord:
		return fmt.Sprintf("\r\n+CRSM: 144,0,\"%s\"\r\n\r\nOK\r\n", record), nil
	}
	at := (p1<<8 | p2) * 2
	return fmt.Sprintf("\r\n+CRSM: 144,0,\"%s\"\r\n\r\nOK\r\n", data[at:at+p3*2]), nil
}

func TestReadsTheSIM(t *testing.T) {
	for _, old := range []bool{false, true} {
		modem := &fakeModem{old: old, files: map[string]string{
			"2FE2": "981032547698103254F6",
			"6F07": "083901420000000010",
			"6FAD": "00000003",
			"6F46": "00" + hex.EncodeToString([]byte("Carrier")) + strings.Repeat("FF", 300),
		}}
		card, err := sim.New(t.Context(), &simReader{modem: modem}, slog.New(slog.DiscardHandler))
		if err != nil {
			t.Fatalf("old %v: %v", old, err)
		}
		if card.MCC() != "310" || card.MNC() != "240" {
			t.Errorf("old %v: the network is %s %s", old, card.MCC(), card.MNC())
		}
		if card.SPN() != "Carrier" {
			t.Errorf("old %v: the name is %q", old, card.SPN())
		}
		for _, command := range modem.asked {
			if !strings.HasPrefix(command, "AT+CRSM=") {
				t.Errorf("old %v: asked %s", old, command)
			}
		}
	}
}

func TestSignsIn(t *testing.T) {
	good := "DB08" + strings.Repeat("11", 8) + "10" + strings.Repeat("22", 16) + "10" + strings.Repeat("33", 16)
	modem := &fakeModem{auth: []string{"612B", good + "9000", "9862"}}
	reader := &simReader{modem: modem}
	card, err := newCard(t, reader, modem)
	if err != nil {
		t.Fatal(err)
	}
	challenge := make([]byte, 16)
	result, err := card.AKA(t.Context(), challenge, challenge)
	if err != nil || !result.Successful() {
		t.Fatalf("%+v, %v", result, err)
	}
	if last := modem.asked[len(modem.asked)-1]; last != `AT+CSIM=10,"00C000002B"` {
		t.Errorf("the rest of the answer was fetched with %s", last)
	}
	var status apdu.StatusError
	if _, err := card.AKA(t.Context(), challenge, challenge); !errors.As(err, &status) || status.SW != 0x9862 {
		t.Errorf("a wrong challenge gave %v", err)
	}
}

func newCard(t *testing.T, reader *simReader, modem *fakeModem) (*sim.Card, error) {
	t.Helper()
	modem.files = map[string]string{"2FE2": "981032547698103254F6", "6F07": "083901420000000010", "6FAD": "00000003"}
	return sim.New(t.Context(), reader, slog.New(slog.DiscardHandler))
}
