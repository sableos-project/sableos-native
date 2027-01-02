package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/netip"
	"os"
	"slices"
	"strconv"
	"sync"
	"time"

	"github.com/damonto/ims-go/ipsec"
	"github.com/damonto/ims-go/ipsec/packet"
	"github.com/damonto/ims-go/ipsec/transport/netstack/buffer"
	"github.com/damonto/ims-go/ipsec/transport/netstack/tcpip"
	"github.com/damonto/ims-go/ipsec/transport/netstack/tcpip/channel"
	"github.com/damonto/ims-go/ipsec/transport/netstack/tcpip/gonet"
	"github.com/damonto/ims-go/ipsec/transport/netstack/tcpip/header"
	"github.com/damonto/ims-go/ipsec/transport/netstack/tcpip/network/ipv4"
	"github.com/damonto/ims-go/ipsec/transport/netstack/tcpip/network/ipv6"
	"github.com/damonto/ims-go/ipsec/transport/netstack/tcpip/stack"
	"github.com/damonto/ims-go/ipsec/transport/netstack/tcpip/transport/tcp"
	"github.com/damonto/ims-go/ipsec/transport/netstack/tcpip/transport/udp"
	"github.com/damonto/ims-go/swu/handshake"
	"github.com/damonto/ims-go/swu/tunnel"
	"github.com/damonto/wwan-go/sim"
	"golang.org/x/sys/unix"
)

// A carrier's centre for picture messages is reached from inside its network
// only. Calls and texts have a tunnel of their own there; this opens another,
// to the access point for pictures, and has marathon-telephonyd talk through it.

const (
	tunnelWait  = 30 * time.Second
	reachWait   = 20 * time.Second
	tunnelIdle  = 30 * time.Second
	refusedRest = time.Minute // a carrier that said no is not asked again at once

	// What the carrier is asked for in place of its telephone servers: the
	// name servers (RFC 7296, 3.15.1), which the library leaves out.
	nameServers4 = 3
	nameServers6 = 10

	nic     = 1
	segment = 1024
)

// tunnelSettings are those of a carrier's settings that a tunnel has.
type tunnelSettings struct {
	EPDG                         string   `json:"epdg"`
	InitialPort                  int      `json:"initialPort"`
	NATTPort                     int      `json:"nattPort"`
	DHGroups                     []uint16 `json:"dhGroups"`
	IKEEncryption                []uint16 `json:"ikeEncryption"`
	IKEEncryptionKeyLens         []uint16 `json:"ikeEncryptionKeyLens"`
	IKEEncryptionAESCTRKeyLens   []uint16 `json:"ikeEncryptionAESCTRKeyLens"`
	IKEIntegrity                 []uint16 `json:"ikeIntegrity"`
	IKEPRF                       []uint16 `json:"ikePRF"`
	ChildEncryption              []uint16 `json:"childEncryption"`
	ChildEncryptionKeyLens       []uint16 `json:"childEncryptionKeyLens"`
	ChildEncryptionAESCTRKeyLens []uint16 `json:"childEncryptionAESCTRKeyLens"`
	ChildIntegrity               []uint16 `json:"childIntegrity"`
	ChildSAMultipleProposals     bool     `json:"enableChildSAMultipleProposals"`
}

// settingsOf also gives the access point that the carrier has for picture
// messages over Wi-Fi, where that is one of its own.
func settingsOf(mcc, mnc string) (found tunnelSettings, pictures string, err error) {
	all, err := known()
	if err != nil {
		return found, "", err
	}
	for _, one := range all {
		if slices.Contains(one.Networks, mcc+mnc) {
			data, err := json.Marshal(one.Settings)
			if err != nil {
				return found, "", err
			}
			err = json.Unmarshal(data, &found)
			return found, one.Pictures, err
		}
	}
	return found, "", nil
}

// gateway is where a SIM's carrier takes tunnels (TS 23.003, 19.4.2.9).
func (t tunnelSettings) gateway(mcc, mnc string) (host string, port int) {
	host, port = t.EPDG, t.InitialPort
	if host == "" {
		host = fmt.Sprintf("epdg.epc.mnc%03s.mcc%s.pub.3gppnetwork.org", mnc, mcc)
	}
	if port == 0 {
		port = tunnel.DefaultIKEPort
	}
	return host, port
}

// config asks for the access point apn, "" for the carrier's usual one.
func (t tunnelSettings) config(apn string, kind handshake.PDNType, log *slog.Logger) tunnel.Config {
	return tunnel.Config{
		APN: apn, RequestDefaultAPN: apn == "", PDNType: kind, Logger: log,
		NATTPort:                     t.NATTPort,
		DHGroups:                     t.DHGroups,
		IKEEncryption:                t.IKEEncryption,
		IKEEncryptionKeyLens:         t.IKEEncryptionKeyLens,
		IKEEncryptionAESCTRKeyLens:   t.IKEEncryptionAESCTRKeyLens,
		IKEIntegrity:                 t.IKEIntegrity,
		IKEPRF:                       t.IKEPRF,
		ChildEncryption:              t.ChildEncryption,
		ChildEncryptionKeyLens:       t.ChildEncryptionKeyLens,
		ChildEncryptionAESCTRKeyLens: t.ChildEncryptionAESCTRKeyLens,
		ChildIntegrity:               t.ChildIntegrity,
		ChildSAMultipleProposals:     t.ChildSAMultipleProposals,
		PCSCFIPv4ConfigAttribute:     nameServers4,
		PCSCFIPv6ConfigAttribute:     nameServers6,
		DisablePCSCFRestoration:      true,
	}
}

// inside is a network of its own within this program, at the other end of a
// tunnel: nothing else on the phone can use it.
type inside struct {
	session  ipsec.PacketSession
	stack    *stack.Stack
	link     *channel.Endpoint
	own      []netip.Addr
	servers  []netip.Addr
	gone     chan struct{}
	goneOnce sync.Once
	endOnce  sync.Once
}

// port is the stack's way out: each packet goes into the tunnel.
type port struct {
	*channel.Endpoint
	session ipsec.PacketSession
}

func (p *port) WritePackets(packets stack.PacketBufferList) (int, tcpip.Error) {
	for _, one := range packets.AsSlice() {
		view := one.ToView()
		wire := slices.Clone(view.AsSlice())
		view.Release()
		var inner packet.InnerPacket
		if inner.UnmarshalBinary(wire) != nil {
			continue
		}
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		err := p.session.WriteInnerPacket(ctx, inner)
		cancel()
		if err != nil {
			// As on any network, one that is lost is sent again.
			p.session.Logger().Debug("a packet did not go", "err", err)
		}
	}
	return packets.Len(), nil
}

func newInside(session ipsec.PacketSession, own, servers []netip.Addr) (*inside, error) {
	link := channel.New(1, header.IPv6MinimumMTU, "")
	s := stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol, ipv6.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol, udp.NewProtocol},
	})
	in := &inside{session: session, stack: s, link: link, own: own, servers: servers, gone: make(chan struct{})}
	fail := func(err error) (*inside, error) {
		link.Close()
		s.Destroy()
		return nil, err
	}
	if err := s.CreateNIC(nic, &port{link, session}); err != nil {
		return fail(errors.New(err.String()))
	}
	s.SetRouteTable([]tcpip.Route{
		{Destination: header.IPv4EmptySubnet, NIC: nic},
		{Destination: header.IPv6EmptySubnet, NIC: nic},
	})
	for _, address := range own {
		one := tcpip.ProtocolAddress{Protocol: protocolOf(address), AddressWithPrefix: tcpip.FullPrefix(address)}
		if err := s.AddProtocolAddress(nic, one, stack.AddressProperties{}); err != nil {
			return fail(errors.New(err.String()))
		}
	}
	if _, err := session.Attach(in); err != nil {
		return fail(err)
	}
	return in, nil
}

func protocolOf(address netip.Addr) tcpip.NetworkProtocolNumber {
	if address.Is4() {
		return ipv4.ProtocolNumber
	}
	return ipv6.ProtocolNumber
}

// HandleInnerPacket takes what comes out of the tunnel.
func (in *inside) HandleInnerPacket(inner packet.InnerPacket) bool {
	wire := inner.OriginalWire()
	if len(wire) == 0 {
		var err error
		if wire, err = inner.MarshalBinary(); err != nil {
			return true
		}
	}
	protocol := ipv6.ProtocolNumber
	if header.IPVersion(wire) == header.IPv4Version {
		protocol = ipv4.ProtocolNumber
	}
	data := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(wire)})
	defer data.DecRef()
	in.link.InjectInbound(protocol, data)
	return true
}

func (in *inside) HandleError(error) { in.goneOnce.Do(func() { close(in.gone) }) }

func (in *inside) alive() bool {
	select {
	case <-in.gone:
		return false
	default:
		return true
	}
}

func (in *inside) close() (err error) {
	in.endOnce.Do(func() {
		in.HandleError(nil)
		err = in.session.Close()
		in.link.Close()
		in.stack.Destroy()
	})
	return err
}

// from is the tunnel's own address of the same kind as to.
func (in *inside) from(to netip.Addr) (netip.Addr, bool) {
	at := slices.IndexFunc(in.own, func(own netip.Addr) bool { return own.Is4() == to.Is4() })
	if at < 0 {
		return netip.Addr{}, false
	}
	return in.own[at], true
}

func (in *inside) dial(ctx context.Context, network string, to netip.AddrPort) (net.Conn, error) {
	from, ok := in.from(to.Addr())
	if !ok {
		return nil, errors.New("the carrier gave no address for that")
	}
	near := tcpip.FullAddress{NIC: nic, Addr: from}
	far := tcpip.FullAddress{NIC: nic, Addr: to.Addr(), Port: to.Port()}
	if network[:3] == "udp" {
		return gonet.DialUDP(in.stack, &near, &far, protocolOf(from))
	}
	return gonet.DialTCPWithBindAndMaxSeg(ctx, in.stack, near, far, protocolOf(from), segment)
}

// find asks the carrier's own name servers, which alone know some centres,
// and then the phone's.
func (in *inside) find(ctx context.Context, host string, fallback func(context.Context, string, string) ([]netip.Addr, error)) ([]netip.Addr, error) {
	if address, err := netip.ParseAddr(host); err == nil {
		return []netip.Addr{address.Unmap()}, nil
	}
	fits := func(all []netip.Addr) (fit []netip.Addr) {
		for _, one := range all {
			if _, ok := in.from(one.Unmap()); ok {
				fit = append(fit, one.Unmap())
			}
		}
		return fit
	}
	var all error
	for _, server := range in.servers {
		asked := net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
			return in.dial(ctx, network, netip.AddrPortFrom(server, 53))
		}}
		wait, cancel := context.WithTimeout(ctx, 5*time.Second)
		found, err := asked.LookupNetIP(wait, "ip", host+".")
		cancel()
		if fit := fits(found); len(fit) > 0 {
			return fit, nil
		}
		all = errors.Join(all, err)
	}
	found, err := fallback(ctx, "ip", host)
	if fit := fits(found); len(fit) > 0 {
		return fit, nil
	}
	return nil, fmt.Errorf("cannot find %s: %w", host, errors.Join(all, err, errors.New("no address that the connection can reach")))
}

// reach connects to a server in the carrier's network.
func (in *inside) reach(ctx context.Context, host string, port uint16, fallback func(context.Context, string, string) ([]netip.Addr, error)) (net.Conn, error) {
	found, err := in.find(ctx, host, fallback)
	if err != nil {
		return nil, err
	}
	for _, address := range found {
		conn, e := in.dial(ctx, "tcp", netip.AddrPortFrom(address, port))
		if e == nil {
			return conn, nil
		}
		err = errors.Join(err, e)
	}
	return nil, fmt.Errorf("cannot reach %s: %w", host, err)
}

// points are the access points to ask for, in turn: the carrier's for Wi-Fi, the
// one on its mobile network, and the one it picks itself.
func points(own, apn string) (all []string) {
	for _, one := range []string{own, apn} {
		if one != "" && !slices.Contains(all, one) {
			all = append(all, one)
		}
	}
	return append(all, "")
}

// openInside signs the SIM in for the first of its points that the carrier lets
// it have.
func openInside(ctx context.Context, l line, out outside, first handshake.PDNType, apn string, reader *simReader, log *slog.Logger) (*inside, error) {
	card, err := sim.New(ctx, reader, log)
	if err != nil {
		return nil, err
	}
	settings, own, err := settingsOf(card.MCC(), card.MNC())
	if err != nil {
		return nil, err
	}
	host, port := settings.gateway(card.MCC(), card.MNC())
	gateways, err := out.LookupNetIP(ctx, "ip", host)
	if err != nil {
		return nil, err
	}
	kinds := []handshake.PDNType{first}
	for _, kind := range addresses {
		if kind != first {
			kinds = append(kinds, kind)
		}
	}
	var all error
	for _, point := range points(own, apn) {
		for _, kind := range kinds {
			for _, gateway := range gateways {
				config := settings.config(point, kind, log)
				config.ListenPacket = out.ListenPacket
				config.RemoteAddr = net.JoinHostPort(gateway.Unmap().String(), strconv.Itoa(port))
				in, e := openOne(ctx, config, tunnel.ConnectRequest{IMEI: l.imei, Card: card, AuthenticateAKA: card.EAPAKA})
				if e == nil {
					log.Warn("connected for pictures", "apn", point, "servers", len(in.servers))
					return in, nil
				}
				err = e
				if !errors.Is(err, tunnel.ErrIKESAInitNoResponse) {
					break // the carrier's others say the same
				}
			}
			log.Warn("not connected for pictures", "apn", point, "addresses", kind, "err", err)
			all = errors.Join(all, err)
			if ctx.Err() != nil {
				return nil, all
			}
			if errors.Is(err, tunnel.ErrNoAPNSubscription) {
				break
			}
		}
	}
	return nil, all
}

func openOne(ctx context.Context, config tunnel.Config, request tunnel.ConnectRequest) (*inside, error) {
	ctx, cancel := context.WithTimeout(ctx, tunnelWait)
	defer cancel()
	session, err := tunnel.Dial(ctx, config)
	if err != nil {
		return nil, err
	}
	err = session.Connect(ctx, request)
	if err == nil {
		var in *inside
		info := session.Info()
		if in, err = newInside(session, plain(info.InnerIPv6.IP, info.InnerIPv4), plain(info.PCSCFAddresses()...)); err == nil {
			return in, nil
		}
	}
	return nil, errors.Join(err, session.Close())
}

func plain(all ...net.IP) (found []netip.Addr) {
	for _, one := range all {
		if address, ok := netip.AddrFromSlice(one); ok {
			found = append(found, address.Unmap())
		}
	}
	return found
}

// pictures has each SIM's tunnel while it is used and a little longer.
type pictures struct {
	mu   sync.Mutex
	ways map[int]*tube
}

type tube struct {
	apn   string
	net   network
	in    *inside // none when the carrier refused
	err   error
	until time.Time // when it may be asked again
	users int
	idle  *time.Timer
}

// take gives the SIM's tunnel to apn, opening one if need be. Each take has
// its leave.
func (p *pictures) take(slot int, apn string, over network, open func() (*inside, error)) (*tube, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if w := p.ways[slot]; w != nil {
		same := w.apn == apn && w.net == over
		if same && w.in == nil && time.Now().Before(w.until) {
			return nil, w.err
		}
		if same && w.in != nil && w.in.alive() {
			w.users++
			if w.idle != nil {
				w.idle.Stop()
			}
			return w, nil
		}
		p.drop(slot, w)
	}
	in, err := open()
	w := &tube{apn: apn, net: over, in: in, err: err, until: time.Now().Add(refusedRest), users: 1}
	if p.ways == nil {
		p.ways = make(map[int]*tube)
	}
	p.ways[slot] = w
	if err != nil {
		return nil, err
	}
	return w, nil
}

func (p *pictures) leave(slot int, w *tube) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if w.users--; w.users > 0 || p.ways[slot] != w {
		return
	}
	w.idle = time.AfterFunc(tunnelIdle, func() {
		p.mu.Lock()
		defer p.mu.Unlock()
		if w.users == 0 && p.ways[slot] == w {
			p.drop(slot, w)
		}
	})
}

// end closes the SIM's tunnel, whoever uses it.
func (p *pictures) end(slot int) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if w := p.ways[slot]; w != nil {
		p.drop(slot, w)
	}
}

func (p *pictures) drop(slot int, w *tube) {
	delete(p.ways, slot)
	if w.idle != nil {
		w.idle.Stop()
	}
	if w.in != nil {
		// What it says in parting has no use here.
		_ = w.in.close()
	}
}

// reach gives one end of a pipe to a server in the network of the SIM's
// carrier, for marathon-telephonyd.
func (s *service) reach(slot int, apn, host string, port uint16) (*os.File, error) {
	s.mu.Lock()
	one := s.sessions[slot]
	if one == nil || one.client == nil {
		s.mu.Unlock()
		return nil, errors.New("the SIM is not signed in")
	}
	l, over, kind := one.line, one.net, one.kind
	s.mu.Unlock()
	log := s.log.With("sim", slot)
	out := outside{over.iface}
	w, err := s.pictures.take(slot, apn, over, func() (*inside, error) {
		ctx, cancel := context.WithTimeout(context.Background(), 3*tunnelWait)
		defer cancel()
		return openInside(ctx, l, out, kind, apn, &simReader{modem: simPort{s.phone.bus, dbusPath(l)}}, log)
	})
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), reachWait)
	defer cancel()
	conn, err := w.in.reach(ctx, host, port, out.LookupNetIP)
	if err == nil {
		var end *os.File
		if end, err = pipe(conn, func() { s.pictures.leave(slot, w) }); err == nil {
			return end, nil
		}
		err = errors.Join(err, conn.Close())
	}
	s.pictures.leave(slot, w)
	log.Warn("the centre for pictures is not reached", "err", err)
	return nil, err
}

// pipe passes on what is said at the end it gives, until either side is done.
func pipe(far net.Conn, done func()) (*os.File, error) {
	ends, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_STREAM|unix.SOCK_CLOEXEC, 0)
	if err != nil {
		return nil, err
	}
	given, kept := os.NewFile(uintptr(ends[0]), "given"), os.NewFile(uintptr(ends[1]), "kept")
	near, err := net.FileConn(kept)
	if err = errors.Join(err, kept.Close()); err != nil {
		return nil, errors.Join(err, given.Close())
	}
	go func() {
		_, _ = io.Copy(far, near)
		_ = far.Close()
	}()
	go func() {
		_, _ = io.Copy(near, far)
		_ = near.Close()
		_ = far.Close()
		done()
	}()
	return given, nil
}
