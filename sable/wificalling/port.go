package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"regexp"
	"strings"
	"sync"
	"time"

	"golang.org/x/sys/unix"
)

// port is the modem's AT port, for as long as nothing else holds it.
type port struct {
	mu   sync.Mutex
	file *os.File
}

func openPort(name string) (*port, error) {
	file, err := os.OpenFile(name, os.O_RDWR|unix.O_NOCTTY|unix.O_NONBLOCK|unix.O_CLOEXEC, 0)
	if err != nil {
		return nil, err
	}
	// The modem's port need not be a terminal; if it is, take the echo off.
	fd := int(file.Fd())
	if state, err := unix.IoctlGetTermios(fd, unix.TCGETS); err == nil {
		state.Iflag &^= unix.IGNBRK | unix.BRKINT | unix.PARMRK | unix.ISTRIP | unix.INLCR | unix.IGNCR | unix.ICRNL | unix.IXON
		state.Oflag &^= unix.OPOST
		state.Lflag &^= unix.ECHO | unix.ECHONL | unix.ICANON | unix.ISIG | unix.IEXTEN
		if err := unix.IoctlSetTermios(fd, unix.TCSETS, state); err != nil {
			return nil, errors.Join(err, file.Close())
		}
	}
	return &port{file: file}, nil
}

var ended = regexp.MustCompile(`(?:^|\n)(OK|ERROR|\+CM[ES] ERROR: ?[^\r\n]*)\r?\n`)

func (p *port) Ask(ctx context.Context, command string) (string, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if err := ctx.Err(); err != nil {
		return "", err
	}
	fd := int(p.file.Fd())
	buffer := make([]byte, 4096)
	// What came before belongs to no command of ours.
	for ready(fd, unix.POLLIN, 0) {
		if n, err := unix.Read(fd, buffer); n <= 0 || err != nil {
			break
		}
	}
	message := []byte(command + "\r")
	for len(message) > 0 {
		if !ready(fd, unix.POLLOUT, 2*time.Second) {
			return "", errors.New("the modem takes no command")
		}
		n, err := unix.Write(fd, message)
		if err != nil && !errors.Is(err, unix.EAGAIN) {
			return "", err
		}
		message = message[max(n, 0):]
	}
	var answer strings.Builder
	for until := time.Now().Add(15 * time.Second); time.Now().Before(until); {
		if err := ctx.Err(); err != nil {
			return "", err
		}
		if !ready(fd, unix.POLLIN, 200*time.Millisecond) {
			continue
		}
		n, err := unix.Read(fd, buffer)
		if err != nil && !errors.Is(err, unix.EAGAIN) {
			return "", err
		}
		if n == 0 {
			return "", errors.New("the modem's port closed")
		}
		answer.Write(buffer[:max(n, 0)])
		if end := ended.FindStringSubmatch(answer.String()); end != nil {
			if end[1] != "OK" {
				return "", fmt.Errorf("the modem answered %s", end[1])
			}
			return answer.String(), nil
		}
	}
	return "", errors.New("the modem gave no answer")
}

func ready(fd int, events int16, wait time.Duration) bool {
	n, err := unix.Poll([]unix.PollFd{{Fd: int32(fd), Events: events}}, int(wait/time.Millisecond))
	return err == nil && n > 0
}

func (p *port) Close() error { return p.file.Close() }
