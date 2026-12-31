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
	lastRetry  = 15 * time.Minute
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
			AcceptIncomingSMS:         acceptable,
		},
	}, nil
}

// errLater has the carrier keep a text and send it again.
var errLater = &sms.RPError{Cause: 42} // congestion, TS 24.011

// acceptable turns away the notice of a picture message: fetching it takes the
// SIM's own mobile data, and the modem gets the notice once it has that.
func acceptable(_ context.Context, segment sms.Incoming) error {
	if port, ok := toPort(segment.UserDataHeader); ok && port == 2948 {
		return errLater
	}
	return nil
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
	state  string
	client *ims.Client // while signed in
}

// hooks are what a session tells the rest.
type hooks struct {
	reader func(line) asker
	state  func(s *session, state string, client *ims.Client)
	call   func(slot int, incoming ims.IncomingCall)
	event  func(slot int, event ims.CallEvent)
	text   func(slot int, text ims.SMS)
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
		select {
		case <-ctx.Done():
		case <-time.After(wait):
		}
		wait = min(2*wait, lastRetry)
	}
	tell.state(s, signedOut, nil)
}

// once signs in and stays so while it lasts; whether it got that far.
func (s *session) once(ctx context.Context, kind handshake.PDNType, tell hooks, log *slog.Logger) (was bool, err error) {
	config, err := configuration(s.line, s.net, kind, log)
	if err != nil {
		return false, err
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
			tell.text(s.line.slot, one)
		}
	}
}
