package main

import (
	_ "embed"
	"encoding/json"
	"fmt"

	ims "github.com/damonto/ims-go"
)

// carriers.json: carriers whose servers want more than the standard's own
// values, or have an access point for picture messages that is for Wi-Fi alone
// ("pictures"). "networks" are the codes (country, network) their SIMs carry, and
// "settings" is a profile of ims-go.
//
//go:embed carriers.json
var carriersJSON []byte

type carrier struct {
	Name     string                     `json:"name"`
	Networks []string                   `json:"networks"`
	Pictures string                     `json:"pictures"`
	Settings map[string]json.RawMessage `json:"settings"`
}

func known() ([]carrier, error) {
	var all []carrier
	if err := json.Unmarshal(carriersJSON, &all); err != nil {
		return nil, fmt.Errorf("reading the carriers: %w", err)
	}
	return all, nil
}

func carriers() (*ims.CarrierProfiles, error) {
	known, err := known()
	if err != nil {
		return nil, err
	}
	var all []map[string]json.RawMessage
	for _, carrier := range known {
		if len(carrier.Settings) == 0 {
			continue // the standard's do
		}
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
