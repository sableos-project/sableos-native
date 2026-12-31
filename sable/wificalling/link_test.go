package main

import (
	"math"
	"testing"

	"github.com/damonto/ims-go/ims/voice"
)

func media(name voice.AudioCodec, rate int) voice.NegotiatedMedia {
	format := voice.AudioFormat{Codec: name, PayloadType: 104, ClockRate: rate, Channels: 1}
	return voice.NegotiatedMedia{AudioFormat: format, RemoteFormat: format, Negotiated: true}
}

// loudness of a tone in the sound, and of the whole.
func loudness(pcm []int16, rate, hertz int) (tone, all float64) {
	var a, b float64
	for i, s := range pcm {
		at := 2 * math.Pi * float64(hertz*i) / float64(rate)
		a += float64(s) * math.Sin(at)
		b += float64(s) * math.Cos(at)
		all += float64(s) * float64(s)
	}
	n := float64(len(pcm))
	return math.Hypot(a, b) / n * math.Sqrt2, math.Sqrt(all / n)
}

// One end speaks a tone and the other plays it, with packets out of order and
// some that never come.
func TestSoundComesThrough(t *testing.T) {
	for name, rate := range map[voice.AudioCodec]int{voice.CodecAMRWB: 16000, voice.CodecAMR: 8000, voice.CodecPCMU: 8000} {
		t.Run(string(name), func(t *testing.T) {
			var wire [][]byte
			here, err := newLink(media(name, rate), func(p []byte) error { wire = append(wire, p); return nil })
			if err != nil {
				t.Fatal(err)
			}
			there, err := newLink(media(name, rate), nil)
			if err != nil {
				t.Fatal(err)
			}
			tone := make([]int16, 2*rate)
			for i := range tone {
				tone[i] = int16(8000 * math.Sin(2*math.Pi*440*float64(i)/float64(rate)))
			}
			if err := here.microphone(tone); err != nil {
				t.Fatal(err)
			}
			if len(wire) != 100 {
				t.Fatalf("%d packets for two seconds", len(wire))
			}
			for i := 10; i < 90; i += 20 {
				wire[i], wire[i+1] = wire[i+1], wire[i]
			}
			wire[50] = nil
			heard := make([]int16, 0, len(tone))
			for _, packet := range wire {
				if packet != nil {
					there.received(packet, 104)
				}
				part := make([]int16, rate/50)
				there.speaker(part)
				heard = append(heard, part...)
			}
			// The middle, between the first packets and the gap.
			tones, all := loudness(heard[rate/5:rate*9/10], rate, 440)
			if tones < 3000 || tones < 0.9*all {
				t.Errorf("the tone is %.0f of %.0f", tones, all)
			}
			if got := there.counted(); got.lost != 1 || got.late != 0 || got.broken != 0 {
				t.Errorf("%+v", got)
			}
		})
	}
}

func TestAWaitTooShortGrowsAndTooLongShrinks(t *testing.T) {
	var wire [][]byte
	here, _ := newLink(media(voice.CodecPCMU, 8000), func(p []byte) error { wire = append(wire, p); return nil })
	there, _ := newLink(media(voice.CodecPCMU, 8000), nil)
	if err := here.microphone(make([]int16, 160*60)); err != nil {
		t.Fatal(err)
	}
	part := make([]int16, 160)
	there.received(wire[0], 104)
	for range 20 { // nothing comes for a while
		there.speaker(part)
	}
	for _, packet := range wire[1:10] {
		there.received(packet, 104)
		there.speaker(part)
	}
	if wait := int32(there.newest-there.next) / 160; wait < 1 || wait > ahead {
		t.Errorf("%d frames wait", wait)
	}
	for _, packet := range wire[10:] { // all at once
		there.received(packet, 104)
	}
	if wait := int32(there.newest-there.next) / 160; wait > tooMany {
		t.Errorf("%d frames wait", wait)
	}
}

func TestSilenceIsNotLoss(t *testing.T) {
	there, _ := newLink(media(voice.CodecAMRWB, 16000), nil)
	comfort := voice.AMRPayload{CMR: noRequest, Frames: []voice.AMRFrame{{FrameType: 9, Quality: true, Data: make([]byte, 5)}}}
	payload, err := voice.AMRPayloadCodec{Media: media(voice.CodecAMRWB, 16000)}.Marshal(comfort)
	if err != nil {
		t.Fatal(err)
	}
	data, _ := voice.RTPPacket{PayloadType: 104, Timestamp: 1 << 20, Payload: payload}.MarshalBinary()
	there.received(data, 104)
	there.speaker(make([]int16, 320*12))
	if got := there.counted(); got.lost != 0 || got.broken != 0 {
		t.Errorf("%+v", got)
	}
}

func TestTheOtherEndChoosesTheMode(t *testing.T) {
	limited := media(voice.CodecAMRWB, 16000)
	limited.ModeSet = "0,1,2"
	coder, err := newCodec(limited)
	if err != nil {
		t.Fatal(err)
	}
	wide := coder.(*amr)
	if wide.mode != 2 {
		t.Errorf("mode %d", wide.mode)
	}
	for wish, want := range map[int]int{0: 0, 8: 2, noRequest: 2} {
		_ = wide.use(2)
		payload, _ := voice.AMRPayloadCodec{Media: limited}.Marshal(voice.AMRPayload{CMR: wish, Frames: []voice.AMRFrame{{FrameType: kindNoData, Quality: true}}})
		if _, err := wide.parse(payload); err != nil || wide.mode != want {
			t.Errorf("asked for %d: mode %d, %v", wish, wide.mode, err)
		}
	}
}
