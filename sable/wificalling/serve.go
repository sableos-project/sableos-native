package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"os"
	"slices"
	"strings"
	"sync"
	"time"

	ims "github.com/damonto/ims-go"
	"github.com/damonto/ims-go/swu/handshake"
	"github.com/godbus/dbus/v5"
)

const (
	busName  = "org.marathonos.WifiCalling"
	busPath  = "/org/marathonos/WifiCalling"
	busIface = "org.marathonos.WifiCalling1"

	textsName  = "org.marathonos.Telephony"
	textsPath  = "/org/marathonos/Shell/WifiTexts"
	textsIface = "org.marathonos.Shell.WifiTexts1"

	shellName = "org.marathonos.Shell"
	textWait  = 45 * time.Second
)

// status is a SIM's sign-in on the bus.
type status struct {
	Slot  int32
	State string
	Over  string
}

type service struct {
	log     *slog.Logger
	phone   phone
	session *dbus.Conn
	calls   *calls
	look    chan struct{}

	pictures pictures

	mu       sync.Mutex
	sessions map[int]*session
	steady   map[int]*steady
	told     []status
	awake    *os.File
}

func serve(ctx context.Context, log *slog.Logger) error {
	system, err := dbus.ConnectSystemBus(dbus.WithContext(ctx))
	if err != nil {
		return err
	}
	defer system.Close()
	user, err := dbus.ConnectSessionBus(dbus.WithContext(ctx))
	if err != nil {
		return err
	}
	defer user.Close()
	s := &service{
		log: log, phone: phone{system}, session: user, look: make(chan struct{}, 1),
		sessions: make(map[int]*session), steady: make(map[int]*steady),
	}
	s.calls = &calls{
		sound: &sound{}, log: log,
		added: func(path dbus.ObjectPath, slot int, incoming bool, number string) {
			s.emit("CallAdded", path, int32(slot), incoming, number)
		},
		changed: func(path dbus.ObjectPath, state uint32) { s.emit("CallChanged", path, state) },
	}
	changes, err := s.phone.changes(ctx)
	if err != nil {
		return err
	}
	if err := user.Export(methods{s}, busPath, busIface); err != nil {
		return err
	}
	if reply, err := user.RequestName(busName, dbus.NameFlagDoNotQueue); err != nil || reply != dbus.RequestNameReplyPrimaryOwner {
		return errors.Join(errors.New("another runs already"), err)
	}
	defer s.close()
	for {
		wait := s.follow(ctx)
		var due <-chan time.Time
		if wait > 0 {
			due = time.After(wait)
		}
		select {
		case <-ctx.Done():
			return nil
		case _, ok := <-changes:
			if !ok {
				return errors.New("the system's bus closed")
			}
			// More comes with it.
			time.Sleep(300 * time.Millisecond)
		case <-s.look:
		case <-due:
		}
	}
}

func (s *service) emit(name string, values ...any) {
	if err := s.session.Emit(busPath, busIface+"."+name, values...); err != nil {
		s.log.Warn("no news to the shell", "err", err)
	}
}

// follow signs each SIM in or out as it should be; when to look again.
func (s *service) follow(ctx context.Context) time.Duration {
	wishes, off := chosen()
	var lines []line
	var net network
	if len(wishes) > 0 {
		var err error
		if lines, err = s.phone.lines(ctx); err != nil {
			s.log.Debug("no modem", "err", err)
		}
		net = s.phone.network(ctx)
	}
	var again time.Duration
	for slot := 1; slot <= 2; slot++ {
		var l line
		if at := slices.IndexFunc(lines, func(l line) bool { return l.slot == slot }); at >= 0 && slot != off {
			l = lines[at]
		}
		if wait := s.follows(ctx, slot, l, net, way(l, net, wishes[l.iccid])); wait > 0 && (again == 0 || wait < again) {
			again = wait
		}
	}
	return again
}

func (s *service) follows(ctx context.Context, slot int, l line, net network, want string) time.Duration {
	s.mu.Lock()
	there, held := s.sessions[slot], s.steady[slot]
	s.mu.Unlock()
	if held == nil {
		held = new(steady)
		s.mu.Lock()
		s.steady[slot] = held
		s.mu.Unlock()
	}
	// Another network or SIM: what there is cannot go on.
	gone := there != nil && (there.net != net || there.line.iccid != l.iccid)
	now, wait := held.choose(want, time.Now(), s.calls.busy(slot), gone)
	if there != nil && (gone || now != there.over) {
		there.stop()
		select {
		case <-there.ended:
		case <-time.After(15 * time.Second):
			s.log.Warn("signing out takes long", "sim", slot)
		}
		there = nil
		s.mu.Lock()
		delete(s.sessions, slot)
		s.mu.Unlock()
	}
	if there == nil && now != "" && now == want {
		own, stop := context.WithCancel(ctx)
		made := &session{line: l, net: net, over: now, stop: stop, ended: make(chan struct{}), again: make(chan struct{}), state: signingIn}
		s.mu.Lock()
		s.sessions[slot] = made
		s.mu.Unlock()
		go made.run(own, s.hooks(), s.log)
	}
	s.tell()
	return wait
}

func (s *service) hooks() hooks {
	return hooks{
		reader: func(l line) asker { return simPort{s.phone.bus, dbusPath(l)} },
		state: func(one *session, state string, client *ims.Client) {
			s.mu.Lock()
			one.state, one.client = state, client
			s.mu.Unlock()
			s.tell()
		},
		kind: func(one *session, kind handshake.PDNType) {
			s.mu.Lock()
			one.kind = kind
			s.mu.Unlock()
		},
		call: func(slot int, incoming ims.IncomingCall) {
			s.calls.arrived(slot, caller(incoming.FromNumber, incoming.FromURI), incoming.Call)
		},
		event: func(slot int, event ims.CallEvent) { s.calls.event(slot, event.Call, event.State) },
		text:  func(slot int, text ims.SMS) { go s.keep(slot, text) },
		push:  func(slot int, data []byte) { go s.give("Pushed", int32(slot), data) },
		lost: func(slot int) {
			s.calls.endAll(slot)
			s.pictures.end(slot)
		},
	}
}

func dbusPath(l line) dbus.ObjectPath { return dbus.ObjectPath(l.path) }

// caller is the number to show, "" for one that is hidden.
func caller(number, address string) string {
	if number != "" {
		return number
	}
	address = strings.TrimPrefix(strings.TrimPrefix(address, "sip:"), "tel:")
	name, _, _ := strings.Cut(address, "@")
	name, _, _ = strings.Cut(name, ";")
	if strings.Trim(name, "+0123456789*#") != "" {
		return ""
	}
	return name
}

// tell says how the SIMs are, if that changed, and keeps the phone awake
// while calls come this way.
func (s *service) tell() {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := []status{}
	open := false
	for slot := 1; slot <= 2; slot++ {
		if one := s.sessions[slot]; one != nil && one.state != signedOut {
			now = append(now, status{int32(slot), one.state, one.over})
			open = open || one.state == signedIn
		}
	}
	if slices.Equal(now, s.told) {
		return
	}
	s.told = now
	s.emit("LinesChanged", now)
	switch {
	case open && s.awake == nil:
		file, err := s.phone.awake(context.Background())
		if err != nil {
			s.log.Warn("the phone may sleep", "err", err)
			return
		}
		s.awake = file
	case !open && s.awake != nil:
		if err := s.awake.Close(); err != nil {
			s.log.Warn("the phone stays awake", "err", err)
		}
		s.awake = nil
	}
}

func (s *service) close() {
	s.calls.endAll(0)
	s.mu.Lock()
	all := s.sessions
	s.sessions = make(map[int]*session)
	s.mu.Unlock()
	for _, one := range all {
		one.stop()
	}
	for _, one := range all {
		select {
		case <-one.ended:
		case <-time.After(5 * time.Second):
		}
	}
}

func (s *service) client(slot int32) (*ims.Client, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if one := s.sessions[int(slot)]; one != nil && one.client != nil {
		return one.client, nil
	}
	return nil, errors.New("the SIM is not signed in")
}

// keep gives a text to marathon-telephonyd, until that has it.
func (s *service) keep(slot int, text ims.SMS) {
	at := text.ReceivedAt
	if at.IsZero() {
		at = time.Now()
	}
	s.give("Received", int32(slot), caller(text.From, text.FromURI), text.Text, at.UnixMilli())
}

// give calls marathon-telephonyd until that has taken what it is told.
func (s *service) give(method string, values ...any) {
	for wait := time.Second; ; wait = min(2*wait, time.Minute) {
		err := s.session.Object(textsName, textsPath).Call(textsIface+"."+method, 0, values...).Err
		if err == nil || errors.Is(err, dbus.ErrClosed) {
			return
		}
		s.log.Warn("a text is not kept yet", "err", err)
		time.Sleep(wait)
	}
}

func (s *service) sendText(slot int32, to, text string) error {
	client, err := s.client(slot)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), textWait)
	defer cancel()
	sent, err := client.SMS().Send(ctx, to, text)
	if err != nil {
		return err
	}
	defer sent.Close()
	return accepted(ctx, sent.SegmentCount, sent.Updates)
}

// accepted waits until the carrier has each part of a text.
func accepted(ctx context.Context, parts int, updates <-chan ims.SMSSubmissionUpdate) error {
	have := make(map[int]bool)
	for len(have) < parts {
		select {
		case <-ctx.Done():
			return errors.New("the carrier did not answer")
		case update, ok := <-updates:
			if !ok {
				return errors.New("the carrier did not say whether it has the text")
			}
			switch update.State {
			case ims.SMSAcceptedBySMSC, ims.SMSDelivered, ims.SMSDeliveryCompleted, ims.SMSDeliveryRetrying:
				have[update.SegmentIndex] = true
			case ims.SMSRejectedBySMSC, ims.SMSSubmitUnknown, ims.SMSDeliveryFailed:
				return fmt.Errorf("the carrier refused the text: %s, cause %d", update.State, update.RPCause)
			}
		}
	}
	return nil
}

// methods are what the shell and marathon-telephonyd may ask.
type methods struct{ s *service }

func failure(err error) *dbus.Error {
	if err == nil {
		return nil
	}
	return dbus.MakeFailedError(errors.New(private(err.Error())))
}

// admit lets in the shell and marathon-telephonyd, which know their callers.
func (m methods) admit(sender dbus.Sender) *dbus.Error {
	pid := func(name string) (id uint32) {
		if m.s.session.BusObject().Call("org.freedesktop.DBus.GetConnectionUnixProcessID", 0, name).Store(&id) != nil {
			return 0
		}
		return id
	}
	if id := pid(string(sender)); id != 0 && (id == pid(shellName) || id == pid(textsName)) {
		return nil
	}
	return dbus.NewError("org.freedesktop.DBus.Error.AccessDenied", []any{"Only the phone's own programs"})
}

func (m methods) Lines(sender dbus.Sender) ([]status, *dbus.Error) {
	if err := m.admit(sender); err != nil {
		return nil, err
	}
	m.s.mu.Lock()
	defer m.s.mu.Unlock()
	return append([]status{}, m.s.told...), nil
}

// Look has it read again what is chosen, and try a failed sign-in now.
func (m methods) Look(sender dbus.Sender) *dbus.Error {
	if err := m.admit(sender); err != nil {
		return err
	}
	m.s.mu.Lock()
	for _, one := range m.s.sessions {
		one.retry()
	}
	m.s.mu.Unlock()
	select {
	case m.s.look <- struct{}{}:
	default:
	}
	return nil
}

func (m methods) Dial(slot int32, number string, sender dbus.Sender) (dbus.ObjectPath, *dbus.Error) {
	if err := m.admit(sender); err != nil {
		return "/", err
	}
	client, err := m.s.client(slot)
	if err != nil {
		return "/", failure(err)
	}
	path, err := m.s.calls.dial(int(slot), number, place(client))
	if err != nil {
		return "/", failure(err)
	}
	return path, nil
}

func (m methods) act(sender dbus.Sender, path dbus.ObjectPath, do func(context.Context, *call) error) *dbus.Error {
	if err := m.admit(sender); err != nil {
		return err
	}
	return failure(m.s.calls.act(path, do))
}

func (m methods) Accept(path dbus.ObjectPath, sender dbus.Sender) *dbus.Error {
	return m.act(sender, path, m.s.calls.accept)
}

func (m methods) Hangup(path dbus.ObjectPath, sender dbus.Sender) *dbus.Error {
	return m.act(sender, path, m.s.calls.hangup)
}

func (m methods) SendTone(path dbus.ObjectPath, digit string, sender dbus.Sender) *dbus.Error {
	return m.act(sender, path, func(ctx context.Context, one *call) error {
		if one.carrier == nil {
			return errors.New("the call is not up yet")
		}
		return one.carrier.SendDTMF(ctx, tones(digit))
	})
}

// Next holds the active call, or ends it, and takes up the other.
func (m methods) Next(end bool, sender dbus.Sender) *dbus.Error {
	if err := m.admit(sender); err != nil {
		return err
	}
	return failure(m.s.calls.next(end))
}

func (m methods) HangupAll(sender dbus.Sender) *dbus.Error {
	if err := m.admit(sender); err != nil {
		return err
	}
	m.s.calls.endAll(0)
	return nil
}

func (m methods) SendText(slot int32, to, text string, sender dbus.Sender) *dbus.Error {
	if err := m.admit(sender); err != nil {
		return err
	}
	return failure(m.s.sendText(slot, to, text))
}

// Reach gives a connection to a server inside the network of the SIM's
// carrier, by the access point apn: the centre for picture messages.
func (m methods) Reach(slot int32, apn, host string, port uint16, sender dbus.Sender) (dbus.UnixFD, *dbus.Error) {
	if err := m.admit(sender); err != nil {
		return -1, err
	}
	end, err := m.s.reach(int(slot), apn, host, port)
	if err != nil {
		return -1, failure(err)
	}
	// The caller has one of its own once the answer is sent.
	time.AfterFunc(10*time.Second, func() { _ = end.Close() })
	return dbus.UnixFD(end.Fd()), nil
}
