package main

import (
	"slices"

	ims "github.com/damonto/ims-go"
	"github.com/damonto/ims-go/swu/ike"
	"github.com/damonto/ims-go/swu/tunnel"
)

// The numbers of RFC 7296's, RFC 4555's, RFC 5998's and TS 24.302's notes.
const (
	initialContact = 16384
	mobike         = 16396
	eapOnly        = 16417
	deviceIdentity = 41101

	imeiKind    = 1
)

// way is one way to ask for the tunnel. The carriers' servers differ in what
// they want to hear, and refuse without saying why.
type way struct {
	name   string
	home   string // the network to name the account under, if not the SIM's
	tunnel func(*tunnel.Config)
	first  func([]ike.Payload) []ike.Payload // changes the first request
}

func note(kind uint16, data []byte) ike.Payload {
	return &ike.NotifyPayload{NotifyType: kind, Data: data}
}

func without(kind uint16) func(ike.Payload) bool {
	return func(p ike.Payload) bool {
		note, ok := p.(*ike.NotifyPayload)
		return ok && note.NotifyType == kind
	}
}

func ways(device string) []way {
	usual := func(*tunnel.Config) {}
	six := func(c *tunnel.Config) { c.PDNType = tunnel.PDNTypeIPv6 }
	certificate := func(p []ike.Payload) []ike.Payload { return slices.DeleteFunc(p, without(eapOnly)) }
	phone := func(p []ike.Payload) []ike.Payload {
		identity, err := ike.NewDeviceIdentity(device, imeiKind)
		if err != nil {
			return p
		}
		data, err := identity.MarshalBinary()
		if err != nil {
			return p
		}
		return append(p, note(deviceIdentity, data))
	}
	contact := func(p []ike.Payload) []ike.Payload {
		return append(slices.Insert(p, 1, note(initialContact, nil)), note(mobike, nil))
	}
	all := func(changes ...func([]ike.Payload) []ike.Payload) func([]ike.Payload) []ike.Payload {
		return func(p []ike.Payload) []ike.Payload {
			for _, change := range changes {
				p = change(p)
			}
			return p
		}
	}
	return []way{
		{name: "an IPv6 address alone", tunnel: six},
		{name: "the server's certificate", tunnel: usual, first: certificate},
		{name: "the phone's number (IMEI) at once", tunnel: usual, first: phone},
		{name: "a first contact, and moving between networks", tunnel: usual, first: contact},
		{name: "all of these", tunnel: six, first: all(certificate, contact, phone)},
		{name: "all of these, on the main network's name", home: "310260", tunnel: six, first: all(certificate, contact, phone)},
		{name: "no service named", tunnel: func(c *tunnel.Config) { six(c); c.RequestDefaultAPN = true }, first: contact},
		{name: "a 5G session", tunnel: func(c *tunnel.Config) { six(c); c.PDUSessionID = 5 }, first: contact},
	}
}

// named is the SIM under another network's name.
type named struct {
	ims.Card
	home string
}

func (n named) MCC() string {
	if n.home != "" {
		return n.home[:3]
	}
	return n.Card.MCC()
}

func (n named) MNC() string {
	if n.home != "" {
		return n.home[3:]
	}
	return n.Card.MNC()
}
