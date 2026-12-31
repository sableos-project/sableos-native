package main

import (
	"math/rand/v2"
	"sync"

	"github.com/damonto/ims-go/ims/voice"
)

const (
	// How many frames of 20 ms wait before they are played, so that late ones
	// still come in time, and how many at most before the call falls behind.
	ahead   = 3
	tooMany = 12
	// So many frames lost in a row are silence, not a gap to fill.
	giveUp = 6
)

// link is one call's sound: packets of the network on one side, samples of
// the speaker and the microphone on the other.
type link struct {
	codec   codec
	kind    int
	send    func([]byte) error
	samples uint32 // of a frame

	// What goes out; the microphone's alone.
	packet voice.RTPPacket
	spoken []int16

	mu     sync.Mutex
	muted  bool
	source uint32 // the stream that is played
	frames map[uint32]voice.AMRFrame
	next   uint32 // the time of the frame to play next
	newest uint32
	begun  bool
	late   int
	lost   int
	calm   bool // the last frame said that silence follows
	left   []int16
	stats  counts
}

// counts say how a call went.
type counts struct{ sent, received, lost, late, broken int }

func newLink(media voice.NegotiatedMedia, send func([]byte) error) (*link, error) {
	codec, err := newCodec(media)
	if err != nil {
		return nil, err
	}
	kind := media.RemoteFormat.PayloadType
	if media.RemoteFormat.Codec == "" {
		kind = media.PayloadType
	}
	return &link{
		codec: codec, kind: kind, send: send, samples: uint32(codec.rate() / 50),
		frames: make(map[uint32]voice.AMRFrame),
		packet: voice.RTPPacket{
			PayloadType: kind, SequenceNumber: uint16(rand.Uint32()), Timestamp: rand.Uint32(), SSRC: rand.Uint32(), Marker: true,
		},
	}, nil
}

func (l *link) mute(on bool) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.muted = on
}

func (l *link) counted() counts {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.stats
}

// microphone takes sound and sends it on, a frame at a time.
func (l *link) microphone(pcm []int16) error {
	l.mu.Lock()
	muted := l.muted
	l.mu.Unlock()
	if muted {
		pcm = make([]int16, len(pcm))
	}
	l.spoken = append(l.spoken, pcm...)
	for ; len(l.spoken) >= int(l.samples); l.spoken = l.spoken[l.samples:] {
		payload, err := l.codec.encode(l.spoken[:l.samples])
		if err != nil {
			return err
		}
		l.packet.Payload = payload
		data, err := l.packet.MarshalBinary()
		if err != nil {
			return err
		}
		l.packet.Marker = false
		l.packet.SequenceNumber++
		l.packet.Timestamp += l.samples
		if err := l.send(data); err != nil {
			return err
		}
		l.mu.Lock()
		l.stats.sent++
		l.mu.Unlock()
	}
	return nil
}

// received takes a packet from the network. One that is no sound of this call
// (a key's tone, another codec) is left out.
func (l *link) received(data []byte, local int) {
	var packet voice.RTPPacket
	if packet.UnmarshalBinary(data) != nil || (packet.PayloadType != local && packet.PayloadType != l.kind) {
		return
	}
	frames, err := l.codec.parse(packet.Payload)
	l.mu.Lock()
	defer l.mu.Unlock()
	l.stats.received++
	if err != nil {
		l.stats.broken++
		return
	}
	// The carrier may change who speaks, as from its ringing tone to the person.
	if !l.begun || packet.SSRC != l.source {
		l.source, l.begun, l.late = packet.SSRC, true, 0
		clear(l.frames)
		l.newest = packet.Timestamp
		l.next = packet.Timestamp - ahead*l.samples
	}
	if away := int32(packet.Timestamp - l.next); away < 0 {
		l.late++
		l.stats.late++
		// All of them are: wait longer from now on.
		if l.late > 3 {
			l.late = 0
			l.next = packet.Timestamp - ahead*l.samples
		}
	} else {
		l.late = 0
	}
	for i, frame := range frames {
		at := packet.Timestamp + uint32(i)*l.samples
		if int32(at-l.next) >= 0 {
			l.frames[at] = frame
		}
		if int32(at-l.newest) > 0 {
			l.newest = at
		}
	}
	// Too far behind, or the other end's clock jumped: catch up.
	if int32(l.newest-l.next) > int32(tooMany*l.samples) {
		l.next = l.newest - ahead*l.samples
		for at := range l.frames {
			if int32(at-l.next) < 0 {
				delete(l.frames, at)
			}
		}
	}
}

// speaker fills pcm with what comes next, always.
func (l *link) speaker(pcm []int16) {
	l.mu.Lock()
	defer l.mu.Unlock()
	for len(pcm) > 0 {
		if len(l.left) == 0 {
			l.left = l.play()
		}
		n := copy(pcm, l.left)
		pcm, l.left = pcm[n:], l.left[n:]
	}
}

func (l *link) play() []int16 {
	silence := func() []int16 { return make([]int16, l.samples) }
	if !l.begun {
		return silence()
	}
	frame, ok := l.frames[l.next]
	if !ok {
		// Not every stream's times are whole frames apart.
		for at, near := range l.frames {
			if away := int32(at - l.next); away > 0 && away < int32(l.samples) {
				l.next, frame, ok = at, near, true
				break
			}
		}
	}
	delete(l.frames, l.next)
	l.next += l.samples
	switch {
	case ok:
		l.lost, l.calm = 0, l.codec.quiet(frame)
		if frame.FrameType == kindLost {
			l.stats.lost++
		}
	case l.calm:
		frame = voice.AMRFrame{FrameType: kindNoData}
	default:
		// Before the first frame, and after the last one before a pause.
		if l.stats.received <= ahead || l.lost >= giveUp {
			return silence()
		}
		l.lost++
		l.stats.lost++
		frame = voice.AMRFrame{FrameType: kindLost}
	}
	pcm, err := l.codec.decode(frame)
	if err != nil {
		l.stats.broken++
	}
	if err != nil || len(pcm) == 0 {
		return silence()
	}
	return pcm
}
