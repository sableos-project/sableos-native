package main

import (
	"context"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"regexp"
	"strconv"
	"strings"

	"github.com/damonto/wwan-go/apdu"
	"github.com/damonto/wwan-go/sim/card"
	"github.com/damonto/wwan-go/sim/command"
	"github.com/damonto/wwan-go/sim/simfile"
)

// asker sends one AT command and returns the lines of its answer.
type asker interface {
	Ask(ctx context.Context, command string) (string, error)
	Close() error
}

// simReader reads the SIM that the modem already uses, and never selects
// anything on it: the modem shares that channel, and expects its application
// to stay selected. Files are read with AT+CRSM, and sign-ins go with AT+CSIM
// to the application that the modem selected, the USIM.
type simReader struct {
	modem asker
}

// The start of every USIM's name. The modem's own selection is used, so the
// rest of the name does not matter.
var usim = []byte{0xA0, 0x00, 0x00, 0x00, 0x87, 0x10, 0x02}

const (
	readBinary  = 176
	readRecord  = 178
	getResponse = 192
)

var (
	crsm = regexp.MustCompile(`\+CRSM:\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*"?([0-9A-Fa-f]*)"?)?`)
	csim = regexp.MustCompile(`\+CSIM:\s*\d+\s*,\s*"?([0-9A-Fa-f]+)"?`)
)

func (r *simReader) ListApplications(context.Context) ([]card.Application, error) {
	return []card.Application{{AID: usim, Label: "USIM"}}, nil
}

// file is a file's answer to one command of AT+CRSM.
func (r *simReader) file(ctx context.Context, kind int, file card.FileRef, p1, p2, p3 int) ([]byte, byte, byte, error) {
	if len(file.Path) < 2 {
		return nil, 0, 0, errors.New("reading the SIM: the file has no name")
	}
	split := len(file.Path) - 2
	ask := fmt.Sprintf("AT+CRSM=%d,%d,%d,%d,%d", kind, binary.BigEndian.Uint16(file.Path[split:]), p1, p2, p3)
	if split > 0 {
		ask += fmt.Sprintf(`,"","3F00%X"`, file.Path[:split])
	}
	answer, err := r.modem.Ask(ctx, ask)
	if err != nil {
		return nil, 0, 0, fmt.Errorf("reading file %X of the SIM: %w", file.Path, err)
	}
	found := crsm.FindStringSubmatch(answer)
	if found == nil {
		return nil, 0, 0, fmt.Errorf("reading file %X of the SIM: %w", file.Path, apdu.ErrMalformedResponse)
	}
	sw1, _ := strconv.ParseUint(found[1], 10, 8)
	sw2, _ := strconv.ParseUint(found[2], 10, 8)
	data, err := hex.DecodeString(found[3])
	if err != nil {
		return nil, 0, 0, fmt.Errorf("reading file %X of the SIM: %w", file.Path, apdu.ErrMalformedResponse)
	}
	return data, byte(sw1), byte(sw2), nil
}

func (r *simReader) read(ctx context.Context, kind int, file card.FileRef, p1, p2, p3 int) ([]byte, error) {
	data, sw1, sw2, err := r.file(ctx, kind, file, p1, p2, p3)
	if err != nil {
		return nil, err
	}
	if sw1 != 0x90 && sw1 != 0x91 {
		return nil, fmt.Errorf("reading file %X of the SIM: %w", file.Path, apdu.StatusError{SW: uint16(sw1)<<8 | uint16(sw2)})
	}
	return data, nil
}

func (r *simReader) FileAttributes(ctx context.Context, file card.FileRef) (card.FileAttributes, error) {
	var data []byte
	var sw1, sw2 byte
	// Some modems want the exact length and say it, others want a SIM's 15.
	lengths := []int{0, 15}
	for i := 0; i < len(lengths); i++ {
		var err error
		data, sw1, sw2, err = r.file(ctx, getResponse, file, 0, 0, lengths[i])
		if err == nil && sw1 == 0x90 && len(data) > 0 {
			break
		}
		if err == nil && (sw1 == 0x6C || sw1 == 0x61) && len(lengths) == 2 {
			lengths = append(lengths[:i+1], int(sw2), 15)
		}
		if i == len(lengths)-1 {
			if err != nil {
				return card.FileAttributes{}, err
			}
			return card.FileAttributes{}, fmt.Errorf("asking about file %X of the SIM: %w", file.Path, apdu.StatusError{SW: uint16(sw1)<<8 | uint16(sw2)})
		}
	}
	return attributes(data)
}

// attributes reads what the SIM says of a file: as a USIM does (TS 31.101) or
// as the older SIMs, whose form some modems give for all (TS 51.011, 9.2.1).
func attributes(data []byte) (card.FileAttributes, error) {
	if len(data) > 0 && data[0] == 0x62 {
		var info simfile.FCI
		if err := info.UnmarshalBinary(data); err != nil {
			return card.FileAttributes{}, err
		}
		// A shareable file has bit 7 set, others not; the library knows only the first.
		structure := info.FileStructure | 0x40
		return card.FileAttributes{
			FileStructure: structure,
			FileType:      info.FileType,
			RecordSize:    info.RecordSize,
			RecordCount:   uint16(info.RecordCount),
			FileSize:      info.FileSize,
		}, nil
	}
	if len(data) < 14 || data[6] != 0x04 {
		return card.FileAttributes{}, apdu.ErrMalformedResponse
	}
	found := card.FileAttributes{
		FileStructure: simfile.StructureTransparent,
		FileType:      simfile.FileTypeWorkingEF,
		FileSize:      binary.BigEndian.Uint16(data[2:4]),
	}
	if data[13] == 1 && len(data) > 14 && data[14] > 0 {
		found.FileStructure = simfile.StructureLinearFixed
		found.RecordSize = uint16(data[14])
		found.RecordCount = found.FileSize / found.RecordSize
	} else if data[13] != 0 {
		return card.FileAttributes{}, apdu.ErrMalformedResponse
	}
	return found, nil
}

func (r *simReader) ReadTransparent(ctx context.Context, req card.TransparentRead) ([]byte, error) {
	left := int(req.Length)
	if left == 0 {
		info, err := r.FileAttributes(ctx, req.File)
		if err != nil {
			return nil, err
		}
		left = int(info.FileSize) - int(req.Offset)
	}
	var all []byte
	for at := int(req.Offset); left > 0; {
		part := min(left, 255)
		data, err := r.read(ctx, readBinary, req.File, at>>8, at&0xFF, part)
		if err != nil {
			return nil, err
		}
		if len(data) == 0 {
			break
		}
		all = append(all, data...)
		at += len(data)
		left -= len(data)
	}
	return all, nil
}

func (r *simReader) ReadRecord(ctx context.Context, req card.RecordRead) ([]byte, error) {
	length := req.Length
	if length == 0 {
		info, err := r.FileAttributes(ctx, req.File)
		if err != nil {
			return nil, err
		}
		length = info.RecordSize
	}
	return r.read(ctx, readRecord, req.File, int(req.Record), 4, int(length))
}

// send gives the SIM a command as it is, and fetches an answer that it keeps.
func (r *simReader) send(ctx context.Context, message []byte) (apdu.Response, error) {
	var all []byte
	for range 8 {
		text := strings.ToUpper(hex.EncodeToString(message))
		answer, err := r.modem.Ask(ctx, fmt.Sprintf(`AT+CSIM=%d,"%s"`, len(text), text))
		if err != nil {
			return nil, err
		}
		found := csim.FindStringSubmatch(answer)
		if found == nil {
			return nil, apdu.ErrMalformedResponse
		}
		raw, err := hex.DecodeString(found[1])
		if err != nil || len(raw) < 2 {
			return nil, apdu.ErrMalformedResponse
		}
		response := apdu.Response(raw)
		all = append(all, response.Data()...)
		if !response.HasMore() {
			return append(all, byte(response.SW()>>8), byte(response.SW())), nil
		}
		message = []byte{0x00, 0xC0, 0x00, 0x00, response.SW2()}
	}
	return nil, apdu.ErrMalformedResponse
}

func (r *simReader) Authenticate3G(ctx context.Context, req card.AuthenticateRequest) ([]byte, error) {
	message, err := command.Authenticate3G{Rand: req.Rand, AUTN: req.AUTN}.MarshalBinary()
	if err != nil {
		return nil, err
	}
	answer, err := r.send(ctx, message)
	if err != nil {
		// The command holds the carrier's challenge: the reason alone.
		return nil, fmt.Errorf("asking the SIM to sign in: %w", err)
	}
	if !answer.OK() {
		return nil, fmt.Errorf("asking the SIM to sign in: %w", apdu.StatusError{SW: answer.SW()})
	}
	return answer.Data(), nil
}

func (r *simReader) SMSPPDownload(context.Context, card.SMSPPDownloadRequest) (card.SMSPPDownloadResponse, error) {
	return card.SMSPPDownloadResponse{}, errors.New("a text for the SIM itself: left to the modem")
}

func (r *simReader) Close() error { return r.modem.Close() }
