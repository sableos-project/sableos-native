package main

import (
	"errors"
	"math"
	"sync"
	"sync/atomic"
	"time"

	"github.com/jfreymuth/pulse"
	"github.com/jfreymuth/pulse/proto"
)

// The property by which the phone's sound knows a call
// (crates/marathon-audiod/data/wireplumber/scripts/marathon/call-routing.lua).
const callProperty = "marathon.call"

// sound is the phone's speaker and microphone while there is a call. The
// speaker opens with the call, and the microphone once it is answered.
type sound struct {
	mu     sync.Mutex
	client *pulse.Client
	out    *pulse.PlaybackStream
	in     *pulse.RecordStream
	rate   int

	playing atomic.Pointer[link] // the call that is heard, nil for none
	ringing atomic.Bool
	tone    int
	echo    echo
}

func callStream() proto.PropList {
	return proto.PropList{
		"media.role": proto.PropListString("phone"),
		callProperty: proto.PropListString("true"),
	}
}

func (s *sound) connect() error {
	if s.client != nil {
		return nil
	}
	var err error
	s.client, err = pulse.NewClient(pulse.ClientApplicationName("Phone"), pulse.ClientTimeout(5*time.Second))
	return err
}

// open starts the speaker, with silence until there is something to hear.
func (s *sound) open(rate int) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.out != nil && s.rate == rate {
		return nil
	}
	if err := s.connect(); err != nil {
		return err
	}
	s.shut()
	out, err := s.client.NewPlayback(pulse.Int16Reader(s.speaker(rate)), pulse.PlaybackMono, pulse.PlaybackSampleRate(rate),
		pulse.PlaybackLatency(0.06), pulse.PlaybackMediaName("Call"),
		pulse.PlaybackRawOption(func(r *proto.CreatePlaybackStream) { join(r.Properties, callStream()) }))
	if err != nil {
		return err
	}
	s.out, s.rate = out, rate
	go out.Start()
	return nil
}

func join(into, from proto.PropList) {
	for key, entry := range from {
		into[key] = entry
	}
}

// talk opens both for a call that is answered, and hears it.
func (s *sound) talk(l *link) error {
	rate := l.codec.rate()
	if err := s.open(rate); err != nil {
		return err
	}
	s.playing.Store(l)
	s.ringing.Store(false)
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.in != nil {
		return nil
	}
	if s.client == nil {
		return errors.New("the sound closed")
	}
	in, err := s.client.NewRecord(pulse.Int16Writer(s.microphone), pulse.RecordMono, pulse.RecordSampleRate(rate),
		pulse.RecordBufferFragmentSize(uint32(rate/50*2)), pulse.RecordMediaName("Call"),
		pulse.RecordRawOption(func(r *proto.CreateRecordStream) { join(r.Properties, callStream()) }))
	if err != nil {
		return err
	}
	s.in = in
	in.Start()
	return nil
}

// hear plays a call that is not answered yet: what the carrier sends, or a
// ringing tone.
func (s *sound) hear(l *link) error {
	rate := 16000
	if l != nil {
		rate = l.codec.rate()
	}
	if err := s.open(rate); err != nil {
		return err
	}
	s.playing.Store(l)
	s.ringing.Store(l == nil)
	return nil
}

func (s *sound) quiet() {
	s.playing.Store(nil)
	s.ringing.Store(false)
}

func (s *sound) shut() {
	if s.in != nil {
		s.in.Close()
	}
	if s.out != nil {
		s.out.Close()
	}
	s.in, s.out = nil, nil
}

func (s *sound) close() {
	s.quiet()
	s.mu.Lock()
	defer s.mu.Unlock()
	s.shut()
	if s.client != nil {
		s.client.Close()
	}
	s.client = nil
}

func (s *sound) speaker(rate int) func([]int16) (int, error) {
	return func(pcm []int16) (int, error) {
		clear(pcm)
		if l := s.playing.Load(); l != nil && l.codec.rate() == rate {
			l.speaker(pcm)
		} else if s.ringing.Load() {
			s.tone = ringback(pcm, rate, s.tone)
		}
		s.echo.played(pcm)
		return len(pcm), nil
	}
}

func (s *sound) microphone(pcm []int16) (int, error) {
	if l := s.playing.Load(); l != nil {
		pcm = append([]int16(nil), pcm...)
		s.echo.taken(pcm)
		// A packet that does not go out is lost, not the end of the call.
		_ = l.microphone(pcm)
	}
	return len(pcm), nil
}

// ringback is the tone while it rings at the other end: 440 and 480 Hz, two
// seconds in six.
func ringback(pcm []int16, rate, at int) int {
	for i := range pcm {
		if at%(6*rate) < 2*rate {
			t := 2 * math.Pi * float64(at) / float64(rate)
			pcm[i] = int16(2500 * (math.Sin(440*t) + math.Sin(480*t)))
		}
		at++
	}
	return at % (6 * rate)
}

// echo lowers the microphone while it takes in little else than the speaker,
// so that the other end does not hear itself.
type echo struct {
	mu    sync.Mutex
	far   float64 // how loud the speaker was lately
	until time.Time
	gain  float64
}

const (
	heard    = 400.0 // louder than this the speaker can come back
	lingers  = 250 * time.Millisecond
	echoGain = 0.08
)

func level(pcm []int16) float64 {
	if len(pcm) == 0 {
		return 0
	}
	var all float64
	for _, s := range pcm {
		all += float64(s) * float64(s)
	}
	return math.Sqrt(all / float64(len(pcm)))
}

func (e *echo) played(pcm []int16) {
	loud := level(pcm)
	e.mu.Lock()
	defer e.mu.Unlock()
	e.far = max(loud, e.far*0.9)
	if loud > heard {
		e.until = time.Now().Add(lingers)
	}
}

func (e *echo) taken(pcm []int16) {
	near := level(pcm)
	e.mu.Lock()
	defer e.mu.Unlock()
	want := 1.0
	if time.Now().Before(e.until) && near < e.far {
		want = echoGain
	}
	if e.gain == 0 {
		e.gain = 1
	}
	// Over the length of a frame, as a jump would click.
	step := (want - e.gain) / float64(max(len(pcm), 1))
	for i := range pcm {
		e.gain += step
		pcm[i] = int16(float64(pcm[i]) * e.gain)
	}
	e.gain = want
}
