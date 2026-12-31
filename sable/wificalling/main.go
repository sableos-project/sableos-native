// Wi-Fi calling: signs in to the carrier's phone service over the internet.
//
// So far it is a trial (`sable-wificalling try`): it signs in once with the
// SIM in the phone, says how far it came, and signs out.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log/slog"
	"os"
	"os/signal"
	"regexp"
	"strings"
	"syscall"
	"time"

	ims "github.com/damonto/ims-go"
	"github.com/damonto/ims-go/ims/sms"
	"github.com/damonto/ims-go/swu/tunnel"
	"github.com/damonto/wwan-go/sim"
)

func main() {
	if len(os.Args) < 2 || os.Args[1] != "try" {
		fmt.Fprintln(os.Stderr, "usage: sable-wificalling try [-port /dev/wwan0at0] [-sim 1|2] [-v]")
		os.Exit(2)
	}
	flags := flag.NewFlagSet("try", flag.ExitOnError)
	name := flags.String("port", "/dev/wwan0at0", "the modem's AT port, which nothing else may hold")
	slot := flags.Int("sim", 0, "the SIM to sign in with, 1 or 2, on a MediaTek modem; 0 is the one the port serves")
	wait := flags.Duration("wait", 150*time.Second, "how long to try")
	verbose := flags.Bool("v", false, "say every step")
	_ = flags.Parse(os.Args[2:]) // it exits by itself
	if *slot < 0 || *slot > 2 {
		fmt.Fprintln(os.Stderr, "-sim is 1 or 2")
		os.Exit(2)
	}
	level := slog.LevelWarn
	if *verbose {
		level = slog.LevelDebug
	}
	log := slog.New(privateLog{slog.NewTextHandler(os.Stdout, &slog.HandlerOptions{Level: level})})
	slog.SetDefault(log)

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM, syscall.SIGHUP)
	defer stop()
	ctx, cancel := context.WithTimeout(ctx, *wait)
	defer cancel()
	if err := try(ctx, *name, *slot, log); err != nil {
		fmt.Println("  FAILED:", private(err.Error()))
		os.Exit(1)
	}
}

var imei = regexp.MustCompile(`\b\d{15}\b`)

func try(ctx context.Context, name string, slot int, log *slog.Logger) (err error) {
	modem, err := openPort(name)
	if err != nil {
		return err
	}
	// The first command may meet the rest of another's.
	_, _ = modem.Ask(ctx, "ATE0")
	if slot != 0 {
		// The port serves one SIM at a time. ModemManager chooses its own again
		// when it starts.
		if _, err := modem.Ask(ctx, fmt.Sprintf("AT+ESUO=%d", 3+slot)); err != nil {
			return errors.Join(fmt.Errorf("choosing SIM %d: %w", slot, err), modem.Close())
		}
	}
	answer, err := modem.Ask(ctx, "AT+CGSN")
	if err != nil {
		return errors.Join(fmt.Errorf("asking for the phone's number (IMEI): %w", err), modem.Close())
	}
	device := imei.FindString(answer)
	if device == "" {
		return errors.Join(errors.New("the modem does not say the phone's number (IMEI)"), modem.Close())
	}
	defer func() { err = errors.Join(err, modem.Close()) }()
	reader := &simReader{modem: modem}
	card, err := sim.New(ctx, reader, log)
	if err != nil {
		return err
	}
	fmt.Printf("  The SIM: network %s %s, group %q, name %q\n", card.MCC(), card.MNC(), card.GID1(), card.SPN())
	var refused error
	for _, way := range ways(device) {
		fmt.Println("  With", way.name)
		refused = signIn(ctx, reader, device, way, log)
		if refused == nil {
			fmt.Println("  OK: signed in to the carrier over the internet")
			return nil
		}
		fmt.Println("    no:", private(refused.Error()))
		if ctx.Err() != nil || errors.Is(refused, errPastTunnel) {
			break
		}
	}
	return errors.New("no way in")
}

// errPastTunnel: the tunnel is there, so another way to it would not help.
var errPastTunnel = errors.New("the tunnel is open, the phone service refused")

func signIn(ctx context.Context, reader *simReader, device string, way way, log *slog.Logger) (err error) {
	config, err := configuration(device, log)
	if err != nil {
		return err
	}
	config.TunnelCard = func(card ims.Card) ims.Card { return named{card, way.home} }
	way.tunnel(&config.Access.VoWiFi.Tunnel)
	tunnel.FirstRequest = way.first
	ctx, cancel := context.WithTimeout(ctx, 40*time.Second)
	defer cancel()
	client, err := ims.New(keptOpen{reader}, config)
	if err != nil {
		return err
	}
	defer func() { err = errors.Join(err, client.Close()) }()
	begun := time.Now()
	err = client.Connect(ctx)
	progress := client.ConnectionProgress()
	for _, step := range progress.Steps {
		if step.Stage != "sim_setup" && step.Stage != "wfc_entitlement" {
			fmt.Printf("    %5.1f s  %s: %s\n", step.StartedAt.Sub(begun).Seconds(), stages(string(step.Stage)), step.Status)
		}
		if err != nil && strings.HasPrefix(string(step.Stage), "ims_") {
			err = errors.Join(errPastTunnel, err)
		}
	}
	return err
}

// keptOpen is a reader that outlives the client which closes it.
type keptOpen struct{ *simReader }

func (keptOpen) Close() error { return nil }

func stages(stage string) string {
	if name, ok := map[string]string{
		"epdg_resolve":          "finding the carrier's server",
		"epdg_ike_init":         "a first contact with the server",
		"epdg_eap_aka":          "the SIM's sign-in",
		"epdg_ipsec":            "a tunnel to the server",
		"ims_transport":         "a connection to the phone service",
		"ims_starting":          "signing in to the phone service",
		"ims_registration_slot": "signing in to the phone service",
		"retry_wait":            "waiting to try again",
	}[stage]; ok {
		return name
	}
	return stage
}

func configuration(device string, log *slog.Logger) (*ims.Config, error) {
	profiles, err := carriers()
	if err != nil {
		return nil, err
	}
	return &ims.Config{
		Carriers: profiles,
		Logger:   log,
		Terminal: ims.TerminalInfo{ID: device, Vendor: "SableOS", Model: "Phone", SoftwareVersion: "1"},
		Access:   ims.VoWiFi(ims.VoWiFiConfig{}),
		IMS: ims.ServiceConfig{
			// For carriers without settings of their own: what TS 33.203 asks of all.
			IPSecIntegrityAlgorithms:  []string{"hmac-sha-1-96", "hmac-md5-96"},
			IPSecEncryptionAlgorithms: []string{"aes-cbc", "null"},
			IPSecModes:                []string{"trans"},
			// The trial shows no texts, so it takes none: the carrier sends one
			// again that nobody confirmed.
			AcceptIncomingSMS: func(ctx context.Context, _ sms.Incoming) error {
				<-ctx.Done()
				return ctx.Err()
			},
		},
	}, nil
}
