package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"sync"
	"time"

	ims "github.com/damonto/ims-go"
	"github.com/damonto/ims-go/ims/voice"
	"github.com/godbus/dbus/v5"
)

// The states of ModemManager's calls, which the shell knows (MMCallState).
const (
	stateDialing    uint32 = 1
	stateRingingOut uint32 = 2
	stateRingingIn  uint32 = 3
	stateActive     uint32 = 4
	stateHeld       uint32 = 5
	stateWaiting    uint32 = 6
	stateOver       uint32 = 7
)

const (
	callPaths  = busPath + "/Call/"
	actionWait = 20 * time.Second
	busyHere   = 486
)

// carrierCall is a call as ims-go has it.
type carrierCall interface {
	Media() voice.NegotiatedMedia
	Answer(ctx context.Context, offer voice.MediaOffer) error
	Reject(ctx context.Context, code int, reason string) error
	Hangup(ctx context.Context) error
	Hold(ctx context.Context) error
	Resume(ctx context.Context) error
	SendDTMF(ctx context.Context, req voice.DTMFRequest) error
	ReadRTP(ctx context.Context) ([]byte, net.Addr, error)
	WriteRTP(ctx context.Context, data []byte) error
}

// speakers is the phone's speaker and microphone.
type speakers interface {
	hear(l *link) error
	talk(l *link) error
	quiet()
	close()
}

type call struct {
	path     dbus.ObjectPath
	slot     int
	number   string
	incoming bool
	state    uint32
	carrier  carrierCall
	ctx      context.Context // ends with the call
	end      context.CancelFunc
	link     *link
	media    voice.NegotiatedMedia
	out      chan []byte
}

// calls are the calls there are, two at most.
type calls struct {
	mu    sync.Mutex
	all   []*call
	last  int
	sound speakers
	log   *slog.Logger
	// The shell's news of a call.
	added   func(path dbus.ObjectPath, slot int, incoming bool, number string)
	changed func(path dbus.ObjectPath, state uint32)
}

func (c *calls) make(slot int, number string, incoming bool, carrier carrierCall) *call {
	c.last++
	ctx, end := context.WithCancel(context.Background())
	made := &call{
		path: dbus.ObjectPath(fmt.Sprint(callPaths, c.last)), slot: slot, number: number, incoming: incoming,
		carrier: carrier, ctx: ctx, end: end, out: make(chan []byte, 10),
	}
	c.all = append(c.all, made)
	return made
}

func (c *calls) find(path dbus.ObjectPath) *call {
	for _, one := range c.all {
		if one.path == path {
			return one
		}
	}
	return nil
}

func (c *calls) in(states ...uint32) *call {
	for _, one := range c.all {
		for _, state := range states {
			if one.state == state {
				return one
			}
		}
	}
	return nil
}

// busy is whether a SIM has a call, or any SIM for slot 0.
func (c *calls) busy(slot int) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	for _, one := range c.all {
		if slot == 0 || one.slot == slot {
			return true
		}
	}
	return false
}

func (c *calls) set(one *call, state uint32) {
	if one.state == state || one.state == stateOver {
		return
	}
	one.state = state
	c.changed(one.path, state)
	if state != stateOver {
		return
	}
	one.end()
	for i := range c.all {
		if c.all[i] == one {
			c.all = append(c.all[:i], c.all[i+1:]...)
			break
		}
	}
	if one.link != nil {
		c.log.Info("a call's sound", "counts", fmt.Sprintf("%+v", one.link.counted()))
	}
	switch {
	case len(c.all) == 0:
		c.sound.close()
	case c.in(stateActive) == nil:
		c.sound.quiet()
	}
}

// dial starts a call and gives its path; what becomes of it is told.
func (c *calls) dial(slot int, number string, place func(ctx context.Context, number string) (carrierCall, error)) (dbus.ObjectPath, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(c.all) > 1 || c.in(stateDialing, stateRingingOut, stateRingingIn, stateWaiting) != nil {
		return "", errors.New("there is a call already")
	}
	one := c.make(slot, number, false, nil)
	c.added(one.path, slot, false, number)
	c.set(one, stateDialing)
	active := c.in(stateActive)
	if err := c.sound.hear(nil); err != nil {
		c.log.Warn("the speaker does not open", "err", err)
	}
	c.sound.quiet()
	go func() {
		if active != nil {
			c.act(active.path, c.hold)
		}
		carrier, err := place(one.ctx, number)
		c.mu.Lock()
		defer c.mu.Unlock()
		if err != nil {
			if one.ctx.Err() == nil {
				c.log.Warn("the call did not go through", "err", err)
			}
			c.set(one, stateOver)
			return
		}
		if one.state == stateOver { // ended as it was answered
			go func() { c.warn("ending a call", carrier.Hangup(context.Background())) }()
			return
		}
		if one.carrier == nil {
			one.carrier = carrier
		}
		c.answered(one)
	}()
	return one.path, nil
}

// arrived takes a call that comes in.
func (c *calls) arrived(slot int, number string, carrier carrierCall) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(c.all) > 1 {
		go func() {
			c.warn("turning a third call away", carrier.Reject(context.Background(), busyHere, "Busy Here"))
		}()
		return
	}
	state := stateRingingIn
	if len(c.all) > 0 {
		state = stateWaiting
	}
	one := c.make(slot, number, true, carrier)
	one.state = state
	c.added(one.path, slot, true, number)
}

func (c *calls) warn(what string, err error) {
	if err != nil {
		c.log.Warn(what, "err", err)
	}
}

// answered starts the sound of a call that is up, both ways.
func (c *calls) answered(one *call) {
	if err := c.connect(one); err != nil {
		c.log.Warn("the call has no sound", "err", err)
	} else {
		c.warn("the sound does not open", c.sound.talk(one.link))
	}
	c.set(one, stateActive)
}

// connect makes the link between the carrier's packets and the sound, again
// if the carrier has changed the codec.
func (c *calls) connect(one *call) error {
	media := one.carrier.Media()
	if one.link != nil && media.Codec == one.media.Codec && media.PayloadType == one.media.PayloadType && media.ModeSet == one.media.ModeSet {
		return nil
	}
	first := one.link == nil
	made, err := newLink(media, func(data []byte) error {
		select {
		case one.out <- data:
		default: // the network does not keep up
		}
		return nil
	})
	if err != nil {
		return err
	}
	one.link, one.media = made, media
	if first {
		go c.receive(one)
		go c.send(one)
	}
	return nil
}

func (c *calls) receive(one *call) {
	for one.ctx.Err() == nil {
		data, _, err := one.carrier.ReadRTP(one.ctx)
		if err != nil {
			select {
			case <-one.ctx.Done():
			case <-time.After(50 * time.Millisecond):
			}
			continue
		}
		c.mu.Lock()
		there, kind := one.link, one.media.PayloadType
		c.mu.Unlock()
		there.received(data, kind)
	}
}

func (c *calls) send(one *call) {
	for {
		select {
		case <-one.ctx.Done():
			return
		case data := <-one.out:
			// Refused on hold, and while the other end holds.
			if err := one.carrier.WriteRTP(one.ctx, data); err != nil {
				c.log.Debug("sound not sent", "err", err)
			}
		}
	}
}

// event is what the carrier tells of a call.
func (c *calls) event(slot int, carrier carrierCall, state voice.CallState) {
	c.mu.Lock()
	defer c.mu.Unlock()
	var one *call
	for _, each := range c.all {
		if each.carrier == carrier {
			one = each
		}
	}
	if one == nil {
		// The first news of a call that is being dialled.
		one = c.in(stateDialing)
		if one == nil || one.slot != slot || one.carrier != nil || state != voice.CallStateDialing {
			return
		}
		one.carrier = carrier
	}
	switch state {
	case voice.CallStateRinging:
		if one.incoming {
			return
		}
		if one.link == nil {
			c.warn("the ringing tone", c.sound.hear(nil))
		}
		c.set(one, stateRingingOut)
	case voice.CallStateEarlyMedia:
		if one.incoming {
			return
		}
		if err := c.connect(one); err != nil {
			c.log.Warn("no sound before the answer", "err", err)
			return
		}
		c.warn("the sound before the answer", c.sound.hear(one.link))
		c.set(one, stateRingingOut)
	case voice.CallStateEnded, voice.CallStateFailed:
		c.set(one, stateOver)
	}
}

// act has a call do something, off the lock as the carrier takes a while.
func (c *calls) act(path dbus.ObjectPath, do func(ctx context.Context, one *call) error) error {
	c.mu.Lock()
	one := c.find(path)
	c.mu.Unlock()
	if one == nil {
		return errors.New("there is no such call")
	}
	ctx, cancel := context.WithTimeout(context.Background(), actionWait)
	defer cancel()
	return do(ctx, one)
}

func (c *calls) accept(ctx context.Context, one *call) error {
	c.mu.Lock()
	ready := one.state == stateRingingIn || one.state == stateWaiting
	other := c.in(stateActive)
	c.mu.Unlock()
	if !ready {
		return errors.New("the call does not ring")
	}
	if other != nil {
		if err := c.hold(ctx, other); err != nil {
			return err
		}
	}
	if err := one.carrier.Answer(ctx, voice.MediaOffer{}); err != nil {
		return err
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if one.state != stateOver {
		c.answered(one)
	}
	return nil
}

func (c *calls) hangup(ctx context.Context, one *call) error {
	c.mu.Lock()
	carrier, state := one.carrier, one.state
	c.mu.Unlock()
	var err error
	switch state {
	case stateDialing, stateRingingOut:
		// Its end takes the call back from the carrier.
	case stateRingingIn, stateWaiting:
		err = carrier.Reject(ctx, busyHere, "Busy Here")
	default:
		err = carrier.Hangup(ctx)
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	c.set(one, stateOver)
	return err
}

func (c *calls) hold(ctx context.Context, one *call) error {
	if err := one.carrier.Hold(ctx); err != nil {
		return err
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if one.state == stateActive {
		c.sound.quiet()
		c.set(one, stateHeld)
	}
	return nil
}

func (c *calls) resume(ctx context.Context, one *call) error {
	if err := one.carrier.Resume(ctx); err != nil {
		return err
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if one.state == stateHeld {
		c.answered(one)
	}
	return nil
}

// next holds or ends the active call, then takes up the one that waits, or
// else the one on hold.
func (c *calls) next(end bool) error {
	c.mu.Lock()
	active, waiting, held := c.in(stateActive), c.in(stateRingingIn, stateWaiting), c.in(stateHeld)
	c.mu.Unlock()
	if active != nil {
		do := c.hold
		if end {
			do = c.hangup
		}
		if err := c.act(active.path, do); err != nil {
			return err
		}
	}
	switch {
	case waiting != nil:
		return c.act(waiting.path, c.accept)
	case held != nil:
		return c.act(held.path, c.resume)
	}
	return nil
}

// endAll ends the calls of a SIM, or of both for slot 0.
func (c *calls) endAll(slot int) {
	c.mu.Lock()
	all := append([]*call(nil), c.all...)
	c.mu.Unlock()
	for _, one := range all {
		if slot == 0 || one.slot == slot {
			c.warn("ending a call", c.act(one.path, c.hangup))
		}
	}
}

// place dials with a client of ims-go.
func place(client *ims.Client) func(context.Context, string) (carrierCall, error) {
	return func(ctx context.Context, number string) (carrierCall, error) {
		made, err := client.Voice().Dial(ctx, voice.DialRequest{To: number})
		if err != nil {
			return nil, err
		}
		return made, nil
	}
}

func tones(digits string) voice.DTMFRequest { return voice.DTMFRequest{Digits: digits} }
