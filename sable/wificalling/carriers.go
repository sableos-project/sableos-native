package main

import (
	_ "embed"
	"encoding/json"
	"fmt"

	ims "github.com/damonto/ims-go"
)

// carriers.json: carriers whose servers want more than the standard's own
// values. "networks" are the codes (country, network) their SIMs carry, and
// "settings" is a profile of ims-go.
//
//go:embed carriers.json
var carriersJSON []byte

func carriers() (*ims.CarrierProfiles, error) {
	var known []struct {
		Name     string                     `json:"name"`
		Networks []string                   `json:"networks"`
		Settings map[string]json.RawMessage `json:"settings"`
	}
	if err := json.Unmarshal(carriersJSON, &known); err != nil {
		return nil, fmt.Errorf("reading the carriers: %w", err)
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
