package main

import (
	"context"
	"net"
	"net/netip"
	"os"
	"strings"
	"syscall"
	"time"

	"github.com/godbus/dbus/v5"
	"golang.org/x/sys/unix"
)

const (
	modemName  = "org.freedesktop.ModemManager1"
	modemPath  = "/org/freedesktop/ModemManager1"
	modemIface = modemName + ".Modem"
	threeGPP   = modemIface + ".Modem3gpp"
	simIface   = modemName + ".Sim"
	netName    = "org.freedesktop.NetworkManager"
	netPath    = "/org/freedesktop/NetworkManager"
	getAll     = "org.freedesktop.DBus.Properties.GetAll"
	getObjects = "org.freedesktop.DBus.ObjectManager.GetManagedObjects"

	askWait = 10 * time.Second
)

type properties = map[string]dbus.Variant

func value[T any](p properties, name string) T {
	found, _ := p[name].Value().(T)
	return found
}

// phone is the modems and the network, by the system's bus.
type phone struct{ bus *dbus.Conn }

func (p phone) all(ctx context.Context, name string, path dbus.ObjectPath, iface string) properties {
	ctx, cancel := context.WithTimeout(ctx, askWait)
	defer cancel()
	var found properties
	if path == "" || path == "/" || p.bus.Object(name, path).CallWithContext(ctx, getAll, 0, iface).Store(&found) != nil {
		return nil
	}
	return found
}

// lines are the SIMs in the phone.
func (p phone) lines(ctx context.Context) ([]line, error) {
	ask, cancel := context.WithTimeout(ctx, askWait)
	defer cancel()
	var objects map[dbus.ObjectPath]map[string]properties
	call := p.bus.Object(modemName, modemPath).CallWithContext(ask, getObjects, dbus.FlagNoAutoStart)
	if err := call.Store(&objects); err != nil {
		return nil, err
	}
	var found []line
	for path, interfaces := range objects {
		modem, ok := interfaces[modemIface]
		if !ok {
			continue
		}
		l := line{
			slot: slotOf(value[string](modem, "Device")), path: string(path),
			imei: value[string](modem, "EquipmentIdentifier"),
			// 8 is registered, and what follows needs that too.
			home: value[int32](modem, "State") >= 8 && value[uint32](interfaces[threeGPP], "RegistrationState") == 1,
		}
		sim := p.all(ctx, modemName, value[dbus.ObjectPath](modem, "Sim"), simIface)
		l.iccid, l.network = value[string](sim, "SimIdentifier"), value[string](sim, "OperatorIdentifier")
		if l.iccid != "" {
			found = append(found, l)
		}
	}
	return found, nil
}

// slotOf is as crates/marathon-rt/src/sims.rs has it.
func slotOf(device string) int {
	if strings.HasSuffix(device, "-sim2") {
		return 2
	}
	return 1
}

// way is the network that the phone uses now.
func (p phone) network(ctx context.Context) network {
	manager := p.all(ctx, netName, netPath, netName)
	// 1 none, 2 a page to sign in to first.
	if there := value[uint32](manager, "Connectivity"); there == 1 || there == 2 {
		return network{}
	}
	path := value[dbus.ObjectPath](manager, "PrimaryConnection")
	devices := value[[]dbus.ObjectPath](p.all(ctx, netName, path, netName+".Connection.Active"), "Devices")
	if len(devices) == 0 {
		return network{}
	}
	device := p.all(ctx, netName, devices[0], netName+".Device")
	found := network{id: string(path), iface: value[string](device, "IpInterface")}
	if found.iface == "" {
		found.iface = value[string](device, "Interface")
	}
	// 8 is a modem, whose Udi is ModemManager's path for it.
	if value[uint32](device, "DeviceType") == 8 {
		modem := p.all(ctx, modemName, dbus.ObjectPath(value[string](device, "Udi")), modemIface)
		if modem == nil {
			return network{}
		}
		found.slot = slotOf(value[string](modem, "Device"))
	}
	return found
}

// changes says when to look again at the SIMs and the network.
func (p phone) changes(ctx context.Context) (<-chan struct{}, error) {
	for _, match := range [][]dbus.MatchOption{
		{dbus.WithMatchSender(modemName), dbus.WithMatchInterface("org.freedesktop.DBus.Properties"), dbus.WithMatchPathNamespace(modemPath + "/Modem")},
		{dbus.WithMatchSender(modemName), dbus.WithMatchInterface("org.freedesktop.DBus.ObjectManager")},
		{dbus.WithMatchSender(netName), dbus.WithMatchInterface("org.freedesktop.DBus.Properties"), dbus.WithMatchObjectPath(netPath)},
	} {
		if err := p.bus.AddMatchSignalContext(ctx, match...); err != nil {
			return nil, err
		}
	}
	signals := make(chan *dbus.Signal, 64)
	p.bus.Signal(signals)
	changed := make(chan struct{}, 1)
	go func() {
		defer close(changed)
		for signal := range signals {
			if matters(signal) {
				select {
				case changed <- struct{}{}:
				default:
				}
			}
		}
	}()
	return changed, nil
}

// matters leaves out what changes all the time, such as the signal.
func matters(signal *dbus.Signal) bool {
	if !strings.HasSuffix(signal.Name, ".PropertiesChanged") {
		return true
	}
	if len(signal.Body) < 2 {
		return false
	}
	changed, _ := signal.Body[1].(properties)
	for _, name := range []string{"State", "Sim", "RegistrationState", "PrimaryConnection", "Connectivity"} {
		if _, ok := changed[name]; ok {
			return true
		}
	}
	return false
}

// awake keeps the phone from sleeping until its file is closed: asleep, it
// would miss the calls that the carrier sends here.
func (p phone) awake(ctx context.Context) (*os.File, error) {
	ctx, cancel := context.WithTimeout(ctx, askWait)
	defer cancel()
	var fd dbus.UnixFD
	err := p.bus.Object("org.freedesktop.login1", "/org/freedesktop/login1").CallWithContext(ctx,
		"org.freedesktop.login1.Manager.Inhibit", 0, "sleep", "sable-wificalling", "Calls come over the internet", "block").Store(&fd)
	if err != nil {
		return nil, err
	}
	return os.NewFile(uintptr(fd), "awake"), nil
}

// simPort gives a SIM commands through ModemManager.
type simPort struct {
	bus   *dbus.Conn
	modem dbus.ObjectPath
}

func (s simPort) Ask(ctx context.Context, command string) (string, error) {
	ctx, cancel := context.WithTimeout(ctx, 2*askWait)
	defer cancel()
	var answer string
	err := s.bus.Object(modemName, s.modem).CallWithContext(ctx, modemIface+".Command", 0, command, uint32(15)).Store(&answer)
	return answer, err
}

func (simPort) Close() error { return nil }

// outside opens the sockets to the carrier on one network alone.
type outside struct{ iface string }

func (o outside) bind(_, _ string, socket syscall.RawConn) error {
	var err error
	if outer := socket.Control(func(fd uintptr) { err = unix.BindToDevice(int(fd), o.iface) }); outer != nil {
		return outer
	}
	return err
}

func (outside) LocalIP() netip.Addr { return netip.Addr{} }

func (o outside) LookupNetIP(ctx context.Context, kind, host string) ([]netip.Addr, error) {
	return net.DefaultResolver.LookupNetIP(ctx, kind, host)
}

func (o outside) DialContext(ctx context.Context, kind, address string) (net.Conn, error) {
	return (&net.Dialer{Control: o.bind}).DialContext(ctx, kind, address)
}

func (o outside) ListenPacket(ctx context.Context, kind, address string) (net.PacketConn, error) {
	return (&net.ListenConfig{Control: o.bind}).ListenPacket(ctx, kind, address)
}
