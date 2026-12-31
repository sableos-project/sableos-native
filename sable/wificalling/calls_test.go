package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"slices"
	"sync"
	"testing"
	"time"

	"github.com/damonto/ims-go/ims/voice"
	"github.com/godbus/dbus/v5"
)

// deck stands in for the speaker and the microphone, and carrierSide for the
// carrier's end of a call.
type deck struct {
	mu  sync.Mutex
	did []string
}

func (d *deck) note(what string) {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.did = append(d.did, what)
}
func (d *deck) hear(l *link) error {
	d.note(map[bool]string{true: "tone", false: "early"}[l == nil])
	return nil
}
func (d *deck) talk(*link) error { d.note("talk"); return nil }
func (d *deck) quiet()           { d.note("quiet") }
func (d *deck) close()           { d.note("close") }

type carrierSide struct {
	name string
	deck *deck
}

func (c *carrierSide) Media() voice.NegotiatedMedia {
	return voice.NegotiatedMedia{AudioFormat: voice.AudioFormat{Codec: voice.CodecPCMU}}
}
func (c *carrierSide) Answer(context.Context, voice.MediaOffer) error {
	c.deck.note(c.name + " answer")
	return nil
}
func (c *carrierSide) Reject(context.Context, int, string) error {
	c.deck.note(c.name + " reject")
	return nil
}
func (c *carrierSide) Hangup(context.Context) error { c.deck.note(c.name + " hangup"); return nil }
func (c *carrierSide) Hold(context.Context) error   { c.deck.note(c.name + " hold"); return nil }
func (c *carrierSide) Resume(context.Context) error { c.deck.note(c.name + " resume"); return nil }
func (c *carrierSide) SendDTMF(context.Context, voice.DTMFRequest) error {
	return nil
}
func (c *carrierSide) ReadRTP(ctx context.Context) ([]byte, net.Addr, error) {
	<-ctx.Done()
	return nil, nil, ctx.Err()
}
func (c *carrierSide) WriteRTP(context.Context, []byte) error { return nil }

type table struct {
	*calls
	deck *deck
	news chan string
}

func newTable() table {
	t := table{deck: new(deck), news: make(chan string, 50)}
	t.calls = &calls{
		sound: t.deck, log: slog.New(slog.NewTextHandler(io.Discard, nil)),
		added: func(path dbus.ObjectPath, _ int, incoming bool, number string) {
			t.news <- fmt.Sprint(path[len(callPaths):], " new ", incoming, " ", number)
		},
		changed: func(path dbus.ObjectPath, state uint32) { t.news <- fmt.Sprint(path[len(callPaths):], " ", state) },
	}
	return t
}

func (t table) expect(test *testing.T, all ...string) {
	test.Helper()
	for _, want := range all {
		select {
		case got := <-t.news:
			if got != want {
				test.Fatalf("got %q, not %q", got, want)
			}
		case <-time.After(2 * time.Second):
			test.Fatalf("no %q", want)
		}
	}
	select {
	case more := <-t.news:
		test.Fatalf("also %q", more)
	default:
	}
}

func TestCallOut(t *testing.T) {
	table := newTable()
	there, answer := &carrierSide{"a", table.deck}, make(chan error)
	path, err := table.dial(2, "+15555550100", func(ctx context.Context, _ string) (carrierCall, error) {
		table.event(2, there, voice.CallStateDialing)
		table.event(2, there, voice.CallStateRinging)
		table.event(2, there, voice.CallStateEarlyMedia)
		return there, <-answer
	})
	if err != nil {
		t.Fatal(err)
	}
	table.expect(t, "1 new false +15555550100", "1 1", "1 2")
	if _, err := table.dial(1, "+15555550101", nil); err == nil {
		t.Error("two calls are dialled at once")
	}
	answer <- nil
	table.expect(t, "1 4")
	if !table.busy(2) || table.busy(1) || !table.busy(0) {
		t.Error("the wrong SIM is busy")
	}
	if err := table.act(path, table.hangup); err != nil {
		t.Fatal(err)
	}
	table.expect(t, "1 7")
	table.event(2, there, voice.CallStateEnded) // comes after it
	table.expect(t)
	if table.busy(0) {
		t.Error("the call is still there")
	}
	if want := []string{"tone", "quiet", "tone", "early", "talk", "a hangup", "close"}; !slices.Equal(table.deck.did, want) {
		t.Errorf("%q", table.deck.did)
	}
}

func TestCallOutGivenUp(t *testing.T) {
	table := newTable()
	path, err := table.dial(1, "1", func(ctx context.Context, _ string) (carrierCall, error) {
		<-ctx.Done()
		return nil, ctx.Err()
	})
	if err != nil {
		t.Fatal(err)
	}
	table.expect(t, "1 new false 1", "1 1")
	if err := table.act(path, table.hangup); err != nil {
		t.Fatal(err)
	}
	table.expect(t, "1 7")

	if _, err := table.dial(1, "2", func(context.Context, string) (carrierCall, error) { return nil, errors.New("busy") }); err != nil {
		t.Fatal(err)
	}
	table.expect(t, "2 new false 2", "2 1", "2 7")
}

func TestSecondCall(t *testing.T) {
	table := newTable()
	table.arrived(1, "a", &carrierSide{"a", table.deck})
	table.expect(t, "1 new true a")
	if err := table.next(false); err != nil { // answers it
		t.Fatal(err)
	}
	table.expect(t, "1 4")
	table.arrived(2, "b", &carrierSide{"b", table.deck})
	table.arrived(1, "c", &carrierSide{"c", table.deck}) // one too many
	table.expect(t, "2 new true b")
	if table.all[1].state != stateWaiting {
		t.Error("the second call does not wait")
	}
	if err := table.act(callPaths+"2", table.accept); err != nil {
		t.Fatal(err)
	}
	table.expect(t, "1 5", "2 4")
	if err := table.next(false); err != nil { // and back
		t.Fatal(err)
	}
	table.expect(t, "2 5", "1 4")
	if err := table.next(true); err != nil { // the other for good
		t.Fatal(err)
	}
	table.expect(t, "1 7", "2 4")
	table.endAll(1)
	table.expect(t)
	table.endAll(2)
	table.expect(t, "2 7")
}
