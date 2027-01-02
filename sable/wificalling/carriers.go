package main

import (
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"os"
	"slices"
	"strings"

	ims "github.com/damonto/ims-go"
)

// offer is what every carrier is offered for the tunnel, by the numbers of
// RFC 7296: the carrier picks. No carrier has settings of its own here.
type offer struct {
	DHGroups               []uint16 `json:"dhGroups"`
	IKEEncryptionKeyLens   []uint16 `json:"ikeEncryptionKeyLens"`
	IKEIntegrity           []uint16 `json:"ikeIntegrity"`
	IKEPRF                 []uint16 `json:"ikePRF"`
	ChildEncryptionKeyLens []uint16 `json:"childEncryptionKeyLens"`
	ChildIntegrity         []uint16 `json:"childIntegrity"`
}

var offered = offer{
	DHGroups:               []uint16{14},
	IKEEncryptionKeyLens:   []uint16{128, 256},
	IKEIntegrity:           []uint16{5, 12},
	IKEPRF:                 []uint16{2, 4, 5},
	ChildEncryptionKeyLens: []uint16{128, 256, 192},
	ChildIntegrity:         []uint16{5, 12},
}

// What TS 33.203 asks of all for the sign-in itself.
var (
	integrity  = []string{"hmac-sha-1-96", "hmac-md5-96"}
	encryption = []string{"aes-cbc", "null"}
	protection = []string{"trans"}
)

// profile gives ims-go the same offer for whichever network the SIM is of: some
// of it can be said in a carrier's profile only.
func profile(network string) (*ims.CarrierProfiles, error) {
	profiles := new(ims.CarrierProfiles)
	if len(network) < 5 || len(network) > 6 {
		return profiles, nil
	}
	data, err := json.Marshal([]any{struct {
		MCC string `json:"mcc"`
		MNC string `json:"mnc"`
		offer
		Integrity  []string `json:"imsIPSecIntegrityAlgorithms"`
		Encryption []string `json:"imsIPSecEncryptionAlgorithms"`
		Modes      []string `json:"imsIPSecModes"`
	}{network[:3], network[3:], offered, integrity, encryption, protection}})
	if err != nil {
		return nil, err
	}
	return profiles, profiles.UnmarshalJSON(data)
}

// accessPoints is Android's list of the carriers' access points, which
// build.sh fetches.
const accessPoints = "/usr/share/sable-wificalling/apns-conf.xml"

// internetKind is the kind of network that a tunnel over the internet counts as
// (Android's NETWORK_TYPE_IWLAN).
const internetKind = "18"

// identity is what tells a SIM's carrier.
type identity struct{ network, iccid, imsi, gid, name string }

func (i identity) is(kind, value string) bool {
	starts := func(text, start string) bool {
		return start != "" && len(text) >= len(start) && strings.EqualFold(text[:len(start)], start)
	}
	switch kind {
	case "gid":
		return starts(i.gid, value)
	case "iccid":
		return starts(i.iccid, value)
	case "spn":
		return value != "" && strings.EqualFold(i.name, value)
	case "imsi":
		// An x stands for any digit.
		if value == "" || len(i.imsi) < len(value) {
			return false
		}
		for at, digit := range strings.ToLower(value) {
			if digit != 'x' && byte(digit) != i.imsi[at] {
				return false
			}
		}
		return true
	}
	return false
}

// forPictures is the access point that the SIM's carrier has for picture
// messages over Wi-Fi, "" if the list knows none.
func forPictures(list io.Reader, sim identity) (string, error) {
	var ofNetwork string
	decoder := xml.NewDecoder(list)
	for {
		token, err := decoder.Token()
		if errors.Is(err, io.EOF) {
			return ofNetwork, nil
		}
		if err != nil {
			return "", fmt.Errorf("reading the access points: %w", err)
		}
		start, ok := token.(xml.StartElement)
		if !ok || start.Name.Local != "apn" {
			continue
		}
		has := make(map[string]string, len(start.Attr))
		for _, attr := range start.Attr {
			has[attr.Name.Local] = attr.Value
		}
		if has["mcc"]+has["mnc"] != sim.network || !slices.Contains(strings.Split(has["type"], ","), "mms") ||
			!slices.Contains(strings.Split(has["bearer_bitmask"], "|"), internetKind) {
			continue
		}
		// A carrier on another's network comes before that one.
		if kind := has["mvno_type"]; kind == "" {
			if ofNetwork == "" {
				ofNetwork = has["apn"]
			}
		} else if sim.is(kind, has["mvno_match_data"]) {
			return has["apn"], nil
		}
	}
}

func pictureAccessPoint(sim identity) (string, error) {
	file, err := os.Open(accessPoints)
	if err != nil {
		return "", err
	}
	defer file.Close()
	return forPictures(file, sim)
}
