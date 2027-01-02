package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"io"
	"log/slog"
	"net"
	"net/http"
	"net/netip"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/damonto/ims-go/ipsec"
	"github.com/damonto/ims-go/ipsec/packet"
	"github.com/damonto/ims-go/ipsec/transport/netstack/tcpip"
	"github.com/damonto/ims-go/ipsec/transport/netstack/tcpip/gonet"
	"github.com/damonto/ims-go/ipsec/transport/netstack/tcpip/network/ipv6"
	"github.com/damonto/ims-go/swu/tunnel"
)

// wire is one end of a tunnel without a carrier.
type wire struct {
	other *wire
	in    chan packet.InnerPacket
}

func newWire() (*wire, *wire) {
	a, b := &wire{in: make(chan packet.InnerPacket, 1024)}, &wire{in: make(chan packet.InnerPacket, 1024)}
	a.other, b.other = b, a
	return a, b
}

func (*wire) InnerIPsForRemote(net.IP) (net.IP, net.IP, error) { return nil, nil, errors.New("unused") }
func (*wire) Logger() *slog.Logger                             { return slog.New(slog.DiscardHandler) }
func (*wire) Close() error                                     { return nil }
func (w *wire) Attach(to ipsec.InnerPacketProcessor) (ipsec.Attachment, error) {
	go func() {
		for one := range w.in {
			to.HandleInnerPacket(one)
		}
	}()
	return w, nil
}
func (w *wire) WriteInnerPacket(_ context.Context, one packet.InnerPacket) error {
	w.other.in <- one
	return nil
}

// nameServer knows one name, and no IPv4 address for it.
func nameServer(t *testing.T, carrier *inside, at, centre netip.Addr) {
	conn, err := gonet.DialUDP(carrier.stack, &tcpip.FullAddress{NIC: nic, Addr: at, Port: 53}, nil, ipv6.ProtocolNumber)
	if err != nil {
		t.Fatal(err)
	}
	go func() {
		data := make([]byte, 1500)
		for {
			n, from, err := conn.ReadFrom(data)
			if err != nil {
				return
			}
			question := data[12:n]
			end := bytes.IndexByte(question, 0) + 5
			kind := binary.BigEndian.Uint16(question[end-4:])
			answer := append([]byte{data[0], data[1], 0x81, 0x80, 0, 1, 0, 0, 0, 0, 0, 0}, question[:end]...)
			if kind == 28 {
				answer[7] = 1
				answer = append(answer, 0xC0, 12, 0, 28, 0, 1, 0, 0, 0, 60, 0, 16)
				answer = append(answer, centre.AsSlice()...)
			}
			_, _ = conn.WriteTo(answer, from)
		}
	}()
}

func TestAPictureComesThroughTheTunnel(t *testing.T) {
	phone, centre, names := netip.MustParseAddr("2001:db8::1"), netip.MustParseAddr("2001:db8::2"), netip.MustParseAddr("2001:db8::3")
	near, far := newWire()
	in, err := newInside(near, []netip.Addr{phone}, []netip.Addr{names})
	if err != nil {
		t.Fatal(err)
	}
	carrier, err := newInside(far, []netip.Addr{centre, names}, nil)
	if err != nil {
		t.Fatal(err)
	}
	nameServer(t, carrier, names, centre)
	listener, err := gonet.ListenTCP(carrier.stack, tcpip.FullAddress{NIC: nic, Addr: centre, Port: 80}, ipv6.ProtocolNumber)
	if err != nil {
		t.Fatal(err)
	}
	picture := bytes.Repeat([]byte("picture "), 60_000)
	go func() {
		_ = http.Serve(listener, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write(picture) }))
	}()

	nowhere := func(context.Context, string, string) ([]netip.Addr, error) { return nil, errors.New("not known") }
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	conn, err := in.reach(ctx, "mms.example", 80, nowhere)
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan struct{})
	end, err := pipe(conn, func() { close(done) })
	if err != nil {
		t.Fatal(err)
	}
	if _, err := io.WriteString(end, "GET / HTTP/1.0\r\n\r\n"); err != nil {
		t.Fatal(err)
	}
	got, err := io.ReadAll(end)
	if err != nil {
		t.Fatal(err)
	}
	if _, body, _ := bytes.Cut(got, []byte("\r\n\r\n")); !bytes.Equal(body, picture) {
		t.Errorf("%d bytes of %d came", len(body), len(picture))
	}
	select {
	case <-done:
	case <-ctx.Done():
		t.Error("the pipe stays open")
	}
	// A centre with no address that this connection can reach.
	if _, err := in.reach(ctx, "192.0.2.1", 80, nowhere); err == nil {
		t.Error("reached an IPv4 address without one")
	}
}

func TestATunnelIsKeptForTheNextAndARefusalIsToo(t *testing.T) {
	var p pictures
	opened := 0
	open := func() (*inside, error) {
		opened++
		near, _ := newWire()
		return newInside(near, []netip.Addr{netip.MustParseAddr("2001:db8::1")}, nil)
	}
	wifi := network{iface: "wlan0"}
	first, err := p.take(1, "mms", wifi, open)
	if err != nil {
		t.Fatal(err)
	}
	p.leave(1, first)
	if again, err := p.take(1, "mms", wifi, open); err != nil || again != first || opened != 1 {
		t.Errorf("opened %d, %v", opened, err)
	}
	// The same SIM on another network.
	other, err := p.take(1, "mms", network{iface: "wwan0"}, open)
	if err != nil || other == first || opened != 2 || first.in.alive() {
		t.Errorf("opened %d, %v", opened, err)
	}
	// Whoever had the first is done with it only now.
	p.leave(1, first)
	p.end(1)
	if other.in.alive() || len(p.ways) != 0 {
		t.Error("the tunnel stays")
	}

	asked := 0
	refuse := func() (*inside, error) { asked++; return nil, tunnel.ErrNoAPNSubscription }
	for range 3 {
		if _, err := p.take(2, "mms", wifi, refuse); !errors.Is(err, tunnel.ErrNoAPNSubscription) {
			t.Error(err)
		}
	}
	if asked != 1 {
		t.Errorf("the carrier was asked %d times", asked)
	}
	p.ways[2].until = time.Now()
	if _, err := p.take(2, "mms", wifi, refuse); err == nil || asked != 2 {
		t.Errorf("asked %d times, %v", asked, err)
	}
}

func TestTheOfferIsValid(t *testing.T) {
	for _, apn := range []string{"mms", ""} {
		if _, err := config(apn, addresses[0], slog.New(slog.DiscardHandler)).Normalized(); err != nil {
			t.Error(err)
		}
	}
	if host := gateway("001", "01"); host != "epdg.epc.mnc001.mcc001.pub.3gppnetwork.org" {
		t.Error(host)
	}
	for _, network := range []string{"00101", "001001", ""} {
		if _, err := profile(network); err != nil {
			t.Errorf("%q: %v", network, err)
		}
	}
}

func TestTheAccessPointForPictures(t *testing.T) {
	const list = `<?xml version="1.0"?><apns version="8">
		<apn mcc="001" mnc="01" apn="internet" type="default,mms"/>
		<apn mcc="001" mnc="01" apn="phone" type="ims" bearer_bitmask="14|18"/>
		<apn mcc="001" mnc="01" apn="wifi" type="mms,xcap" bearer_bitmask="18"/>
		<apn mcc="001" mnc="01" apn="guest" type="mms" bearer_bitmask="18" mvno_type="gid" mvno_match_data="AB01"/>
		<apn mcc="001" mnc="01" apn="prefix" type="mms" bearer_bitmask="18" mvno_type="imsi" mvno_match_data="00101x7"/>
		<apn mcc="001" mnc="02" apn="none" type="mms" bearer_bitmask="14|20"/>
	</apns>`
	for _, one := range []struct {
		sim  identity
		want string
	}{
		{identity{network: "00101", imsi: "001010000000001"}, "wifi"},
		{identity{network: "00101", gid: "ab01ffff"}, "guest"},
		{identity{network: "00101", gid: "ab"}, "wifi"},
		{identity{network: "00101", imsi: "001013700000000"}, "prefix"},
		{identity{network: "00102"}, ""},
		{identity{network: "00103"}, ""},
	} {
		if got, err := forPictures(strings.NewReader(list), one.sim); err != nil || got != one.want {
			t.Errorf("%+v: %q, %v", one.sim, got, err)
		}
	}
	if got := points("wifi", "mms"); !slices.Equal(got, []string{"wifi", "mms", ""}) {
		t.Error(got)
	}
	if got := points("", "mms"); !slices.Equal(got, []string{"mms", ""}) {
		t.Error(got)
	}
}
