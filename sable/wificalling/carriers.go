package main

import (
	_ "embed"
	"encoding/json"
	"fmt"
	"slices"

	ims "github.com/damonto/ims-go"
)

// carriers.json: carriers whose servers want more than the standard's own
// values. "networks" are the codes (country, network) their SIMs carry, and
// "settings" is a profile of ims-go. "servers" and "homes" are other servers, and
// other networks to name the SIM's account under, that the trial goes through.
//
//go:embed carriers.json
var carriersJSON []byte

type carrier struct {
	Name     string                     `json:"name"`
	Networks []string                   `json:"networks"`
	Servers  []string                   `json:"servers"`
	Homes    []string                   `json:"homes"`
	Settings map[string]json.RawMessage `json:"settings"`
}

func known() ([]carrier, error) {
	var all []carrier
	if err := json.Unmarshal(carriersJSON, &all); err != nil {
		return nil, fmt.Errorf("reading the carriers: %w", err)
	}
	return all, nil
}

// way is one way to name the SIM's account and its server; nothing in it is as
// the SIM says.
type way struct {
	server string
	home   string // the code of a network
	first  string // the digit before the account's number, which names the kind of sign-in
}

func (w way) String() string {
	server, home, first := w.server, w.home, "the usual kind"
	if server == "" {
		server = "the SIM's server"
	}
	if home == "" {
		home = "the SIM's network"
	}
	if w.first != "" {
		first = "the newer kind"
	}
	return server + ", " + home + ", " + first
}

func ways(network string) ([]way, error) {
	all, err := known()
	if err != nil {
		return nil, err
	}
	for _, carrier := range all {
		if !slices.Contains(carrier.Networks, network) {
			continue
		}
		homes := []string{""}
		for _, home := range carrier.Homes {
			if home != network {
				homes = append(homes, home)
			}
		}
		var list []way
		for _, first := range []string{"", "6"} {
			for _, server := range append([]string{""}, carrier.Servers...) {
				for _, home := range homes {
					list = append(list, way{server, home, first})
				}
			}
		}
		return list, nil
	}
	return []way{{}, {first: "6"}}, nil
}

func carriers() (*ims.CarrierProfiles, error) {
	known, err := known()
	if err != nil {
		return nil, err
	}
	var all []map[string]json.RawMessage
	for _, carrier := range known {
		for _, network := range carrier.Networks {
			if len(network) < 5 || len(network) > 6 {
				return nil, fmt.Errorf("reading the carriers: %s has the network %q", carrier.Name, network)
			}
			profile := map[string]json.RawMessage{
				"mcc": json.RawMessage(`"` + network[:3] + `"`),
				"mnc": json.RawMessage(`"` + network[3:] + `"`),
			}
			for name, value := range carrier.Settings {
				profile[name] = value
			}
			all = append(all, profile)
		}
	}
	data, err := json.Marshal(all)
	if err != nil {
		return nil, err
	}
	profiles := new(ims.CarrierProfiles)
	return profiles, profiles.UnmarshalJSON(data)
}
