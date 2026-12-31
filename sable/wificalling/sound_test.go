package main

import "testing"

func TestRingback(t *testing.T) {
	const rate = 8000
	pcm := make([]int16, 6*rate)
	if at := ringback(pcm, rate, 0); at != 0 {
		t.Error("the tone does not start over", at)
	}
	if level(pcm[:2*rate]) < 1000 || level(pcm[2*rate:]) != 0 {
		t.Error("it does not ring two seconds in six")
	}
}

func TestEcho(t *testing.T) {
	loud, soft := make([]int16, 320), make([]int16, 320)
	for i := range loud {
		loud[i], soft[i] = 8000, 1000
	}
	var e echo
	own := append([]int16(nil), soft...)
	if e.taken(own); own[319] != 1000 {
		t.Error("speech is lowered with nothing to hear")
	}
	e.played(loud)
	if e.taken(own); own[319] > 100 {
		t.Error("what the speaker plays goes back", own[319])
	}
	e.taken(append([]int16(nil), loud...))
	over := append([]int16(nil), loud...)
	if e.taken(over); over[319] != 8000 {
		t.Error("speech over the other end's is lowered", over[319])
	}
}
