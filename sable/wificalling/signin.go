package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"time"

	ims "github.com/damonto/ims-go"
	"github.com/damonto/ims-go/ims/sms"
	"github.com/damonto/ims-go/swu/handshake"
)

// The addresses to ask the carrier for, best first: T-Mobile US gives an IPv6
// one and refuses to be asked for both.
var addresses = []handshake.PDNType{handshake.PDNTypeIPv6, handshake.PDNTypeIPv4v6, handshake.PDNTypeIPv4}

const (
	signInWait = 60 * time.Second
	firstRetry = 20 * time.Second
	lastRetry  = 5 * time.Minute
)

// What a SIM's sign-in is up to, as the shell is told.
const (
	signedOut = "off"
	signingIn = "connecting"
	signedIn  = "on"
	refused   = "failed" // tried again later
)

func configuration(l line, net network, kind handshake.PDNType, log *slog.Logger) (*ims.Config, error) {
	profiles, err := carriers()
	if err != nil {
		return nil, err
	}
	config := ims.VoWiFiConfig{Underlay: outside{net.iface}}
	config.Tunnel.PDNType = kind
	return &ims.Config{
		Carriers: profiles,
		Logger:   log,
		Terminal: ims.TerminalInfo{ID: l.imei, Vendor: "SableOS", Model: "Phone", SoftwareVersion: "1"},
		Access:   ims.VoWiFi(config),
		IMS: ims.ServiceConfig{
			// For carriers without settings of their own: what TS 33.203 asks of all.
			IPSecIntegrityAlgorithms:  []string{"hmac-sha-1-96", "hmac-md5-96"},
			IPSecEncryptionAlgorithms: []string{"aes-cbc", "null"},
			IPSecModes:                []string{"trans"},
		},
	}, nil
}

// pushPort is where the notices of picture messages go (WAP push).
const pushPort = 2948

// pushes puts together the texts whose data is for the messages program. The
// ims package only has their words, and they have none.
type pushes struct {
	parts map[string]*push
}

type push struct {
	have map[byte][]byte
	last time.Time
}

// add takes a text's part; the data once it is all there, else nil.
func (p *pushes) add(segment sms.Incoming, now time.Time) []byte {
	port, ok := toPort(segment.UserDataHeader)
	if !ok || port != pushPort {
		return nil
	}
	data := segment.UserData[len(segment.UserDataHeader):]
	part, err := segment.Concat()
	if err != nil || part == nil {
		return data
	}
	for key, one := range p.parts {
		if now.Sub(one.last) > time.Hour {
			delete(p.parts, key)
		}
	}
	key := fmt.Sprint(segment.From, "|", part.Reference, "|", part.Total, "|", part.SixteenBit)
	one := p.parts[key]
	if one == nil {
		one = &push{have: make(map[byte][]byte)}
		if p.parts == nil {
			p.parts = make(map[string]*push)
		}
		p.parts[key] = one
	}
	one.have[part.Sequence], one.last = data, now
	if len(one.have) < int(part.Total) {
		return nil
	}
	delete(p.parts, key)
	var all []byte
	for i := 1; i <= int(part.Total); i++ {
		all = append(all, one.have[byte(i)]...)
	}
	return all
}

// toPort is the port that a text is for, if it is for a program.
func toPort(header []byte) (int, bool) {
	if len(header) > 0 {
		header = header[1:] // its length
	}
	for len(header) >= 2 {
		kind, length := header[0], int(header[1])
		if len(header) < 2+length {
			break
		}
		data := header[2 : 2+length]
		if kind == 5 && length == 4 {
			return int(data[0])<<8 | int(data[1]), true
		}
		if kind == 4 && length == 2 {
			return int(data[0]), true
		}
		header = header[2+length:]
	}
	return 0, false
}

// session is a SIM signed in, or about to be.
type session struct {
	line   line
	net    network
	over   string
	stop   context.CancelFunc
	ended  chan struct{}
	again  chan struct{} // ends the wait after a sign-in that failed
	state  string
	client *ims.Client       // while signed in
	kind   handshake.PDNType // what the carrier last gave
	pushes pushes
}

// hooks are what a session tells the rest.
type hooks struct {
	reader func(line) asker
	state  func(s *session, state string, client *ims.Client)
	kind   func(s *session, kind handshake.PDNType)
	call   func(slot int, incoming ims.IncomingCall)
	event  func(slot int, event ims.CallEvent)
	text   func(slot int, text ims.SMS)
	push   func(slot int, data []byte)
	lost   func(slot int)
}

// run keeps a SIM signed in until ctx ends.
func (s *session) run(ctx context.Context, tell hooks, log *slog.Logger) {
	defer close(s.ended)
	log = log.With("sim", s.line.slot)
	wait, kind := firstRetry, 0
	for ctx.Err() == nil {
		tell.state(s, signingIn, nil)
		var err error
		var was bool
		for range addresses {
			was, err = s.once(ctx, addresses[kind], tell, log)
			if was || ctx.Err() != nil {
				break
			}
			log.Warn("not signed in", "addresses", addresses[kind], "err", err)
			kind = (kind + 1) % len(addresses)
		}
		if was {
			wait = firstRetry
		}
		if ctx.Err() != nil {
			break
		}
		tell.state(s, refused, nil)
		wait = s.rest(ctx, wait)
	}
	tell.state(s, signedOut, nil)
}

// rest waits before the next try, unless that is asked for; how long to wait
// after that one.
func (s *session) rest(ctx context.Context, wait time.Duration) time.Duration {
	select {
	case <-ctx.Done():
	case <-s.again:
		return firstRetry
	case <-time.After(wait):
	}
	return min(2*wait, lastRetry)
}

// retry has a sign-in that waits try now.
func (s *session) retry() {
	select {
	case s.again <- struct{}{}:
	default:
	}
}

// once signs in and stays so while it lasts; whether it got that far.
func (s *session) once(ctx context.Context, kind handshake.PDNType, tell hooks, log *slog.Logger) (was bool, err error) {
	config, err := configuration(s.line, s.net, kind, log)
	if err != nil {
		return false, err
	}
	// Nothing is turned away: that would hold up the texts behind it. This runs
	// for one text at a time.
	config.IMS.AcceptIncomingSMS = func(_ context.Context, segment sms.Incoming) error {
		if data := s.pushes.add(segment, time.Now()); data != nil {
			tell.push(s.line.slot, data)
		}
		return nil
	}
	client, err := ims.New(&simReader{modem: tell.reader(s.line)}, config)
	if err != nil {
		return false, err
	}
	defer func() {
		if was {
			// Its calls are gone with it.
			tell.lost(s.line.slot)
		}
		err = errors.Join(err, client.Close())
	}()
	news, voice, texts := client.Events(), client.Voice().Events(), client.SMS().Events()
	defer news.Close()
	defer voice.Close()
	defer texts.Close()

	entry, cancel := context.WithTimeout(ctx, signInWait)
	err = client.Connect(entry)
	cancel()
	if err != nil {
		return false, fmt.Errorf("signing in: %w", err)
	}
	tell.kind(s, kind)
	tell.state(s, signedIn, client)
	log.Warn("signed in over the internet", "over", s.over)
	for {
		select {
		case <-ctx.Done():
			return true, nil
		case state, ok := <-news.State:
			if !ok {
				return true, errors.New("the sign-in closed")
			}
			switch state.Status {
			case ims.StatusFailed, ims.StatusClosed:
				return true, fmt.Errorf("signed out: %w", state.LastError)
			case ims.StatusReconnecting:
				tell.state(s, signingIn, nil)
			case ims.StatusRegistered:
				tell.state(s, signedIn, client)
			}
		case one := <-voice.Incoming:
			tell.call(s.line.slot, one)
		case one := <-voice.Events:
			tell.event(s.line.slot, one)
		case one := <-texts.Incoming:
			// One without words was for a program.
			if one.Text != "" {
				tell.text(s.line.slot, one)
			}
		}
	}
}
