package main

import (
	"fmt"
	"strconv"
	"strings"
	"sync"

	"github.com/damonto/ims-go/ims/voice"
	"github.com/damonto/ims-go/ims/voice/codec/amr/amrnb"
	"github.com/damonto/ims-go/ims/voice/codec/amr/amrwb"
	"github.com/damonto/ims-go/ims/voice/codec/pcmu"
)

// noRequest is a codec mode request that leaves the choice to the sender.
const noRequest = voice.AMRNoModeRequest

const (
	kindLost   = 14
	kindNoData = 15
)

// codec turns 20 ms of sound into what an RTP packet carries, and back.
type codec interface {
	rate() int
	encode(pcm []int16) ([]byte, error)
	// parse gives the frames of a packet; the other end's wish for our mode
	// is followed.
	parse(payload []byte) ([]voice.AMRFrame, error)
	// decode gives one frame's sound. Its kind may be kindLost or kindNoData.
	decode(frame voice.AMRFrame) ([]int16, error)
	// quiet is whether nothing need follow this frame until there is speech.
	quiet(frame voice.AMRFrame) bool
}

func newCodec(media voice.NegotiatedMedia) (codec, error) {
	switch media.Codec {
	case voice.CodecAMRWB, voice.CodecAMR:
		wide := media.Codec == voice.CodecAMRWB
		c := &amr{format: voice.AMRPayloadCodec{Media: media}, wide: wide, allowed: modes(media)}
		// 12.65 kbit/s, which all networks carry wideband with; for narrowband the best.
		most := int(amrnb.Mode1220)
		if wide {
			most = int(amrwb.Mode1265)
			c.wideIn = amrwb.NewDecoder()
		} else {
			c.narrowIn = amrnb.NewDecoder()
		}
		return c, c.use(most)
	case voice.CodecPCMU:
		return &ulaw{}, nil
	}
	return nil, fmt.Errorf("no sound for the codec %s", media.Codec)
}

// modes reads the modes that both ends allow, none for all of them.
func modes(media voice.NegotiatedMedia) []int {
	set := media.ModeSet
	if set == "" {
		set = media.RemoteFormat.ModeSet
	}
	var found []int
	for part := range strings.SplitSeq(set, ",") {
		if mode, err := strconv.Atoi(strings.TrimSpace(part)); err == nil {
			found = append(found, mode)
		}
	}
	return found
}

type amr struct {
	format  voice.AMRPayloadCodec
	wide    bool
	allowed []int

	mu        sync.Mutex // of the encoder, which the other end's wish changes
	mode      int
	wideOut   *amrwb.Encoder
	narrowOut *amrnb.Encoder

	wideIn   *amrwb.Decoder
	narrowIn *amrnb.Decoder
}

func (c *amr) rate() int {
	if c.wide {
		return amrwb.SampleRate
	}
	return amrnb.SampleRate
}

// use takes the best mode that is allowed and no better than most, or the
// least of those allowed.
func (c *amr) use(most int) error {
	mode := most
	if len(c.allowed) > 0 {
		mode = -1
		least := c.allowed[0]
		for _, one := range c.allowed {
			if one <= most {
				mode = max(mode, one)
			}
			least = min(least, one)
		}
		if mode < 0 {
			mode = least
		}
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if (c.wideOut != nil || c.narrowOut != nil) && mode == c.mode {
		return nil
	}
	var err error
	if c.wide {
		var out *amrwb.Encoder
		if out, err = amrwb.NewEncoder(amrwb.Config{Mode: amrwb.Mode(mode)}); err == nil {
			c.wideOut, c.mode = out, mode
		}
	} else {
		var out *amrnb.Encoder
		if out, err = amrnb.NewEncoder(amrnb.Config{Mode: amrnb.Mode(mode)}); err == nil {
			c.narrowOut, c.mode = out, mode
		}
	}
	return err
}

func (c *amr) encode(pcm []int16) ([]byte, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	var frame voice.AMRFrame
	if c.wide {
		out, err := c.wideOut.Encode(nil, pcm)
		if err != nil {
			return nil, err
		}
		frame = voice.AMRFrame{FrameType: int(out.Mode), Quality: out.Quality, Data: out.Data}
	} else {
		out, err := c.narrowOut.Encode(nil, pcm)
		if err != nil {
			return nil, err
		}
		frame = voice.AMRFrame{FrameType: int(out.Mode), Quality: out.Quality, Data: out.Data}
	}
	return c.format.Marshal(voice.AMRPayload{CMR: noRequest, Frames: []voice.AMRFrame{frame}})
}

func (c *amr) parse(payload []byte) ([]voice.AMRFrame, error) {
	packet, err := c.format.Unmarshal(payload)
	if err != nil {
		return nil, err
	}
	best := int(amrnb.Mode1220)
	if c.wide {
		best = int(amrwb.Mode2385)
	}
	if packet.CMR >= 0 && packet.CMR <= best {
		if err := c.use(packet.CMR); err != nil {
			return nil, err
		}
	}
	return packet.Frames, nil
}

func (c *amr) quiet(frame voice.AMRFrame) bool {
	if c.wide {
		return frame.FrameType == int(amrwb.ModeSID) || frame.FrameType == kindNoData
	}
	return frame.FrameType == int(amrnb.ModeDTX) || frame.FrameType == kindNoData
}

func (c *amr) decode(frame voice.AMRFrame) ([]int16, error) {
	if c.wide {
		if frame.FrameType == kindLost {
			return c.wideIn.DecodeLost(nil)
		}
		return c.wideIn.Decode(nil, amrwb.Frame{Mode: amrwb.Mode(frame.FrameType), Quality: frame.Quality, Data: frame.Data})
	}
	if frame.FrameType == kindLost {
		return c.narrowIn.DecodeLost(nil)
	}
	return c.narrowIn.Decode(nil, amrnb.Frame{Mode: amrnb.Mode(frame.FrameType), Quality: frame.Quality, Data: frame.Data})
}

// ulaw is the telephone network's own, for the carriers' older machines.
type ulaw struct{ last []int16 }

func (*ulaw) rate() int { return pcmu.SampleRate }

func (*ulaw) encode(pcm []int16) ([]byte, error) { return pcmu.AppendEncode(nil, pcm), nil }

func (*ulaw) parse(payload []byte) ([]voice.AMRFrame, error) {
	var frames []voice.AMRFrame
	const length = pcmu.SampleRate / 50
	for ; len(payload) >= length; payload = payload[length:] {
		frames = append(frames, voice.AMRFrame{Quality: true, Data: payload[:length]})
	}
	return frames, nil
}

func (*ulaw) quiet(frame voice.AMRFrame) bool { return frame.FrameType == kindNoData }

func (c *ulaw) decode(frame voice.AMRFrame) ([]int16, error) {
	switch frame.FrameType {
	case kindNoData:
		return make([]int16, pcmu.SampleRate/50), nil
	case kindLost: // the last sound again, fainter each time
		lost := make([]int16, pcmu.SampleRate/50)
		for i := range c.last {
			lost[i] = c.last[i] / 2
		}
		c.last = lost
		return lost, nil
	}
	c.last = pcmu.AppendDecode(nil, frame.Data)
	return c.last, nil
}
