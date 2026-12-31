// Wi-Fi calling: signs in to the carrier's phone service over the internet,
// for a SIM without a network of its own, and carries its calls and texts.
//
// The shell shows the calls (org.marathonos.WifiCalling1) and
// marathon-telephonyd keeps the texts.
package main

import (
	"context"
	"fmt"
	"log/slog"
	"os"
	"os/signal"
	"syscall"
)

func main() {
	level := slog.LevelWarn
	if os.Getenv("SABLE_WIFICALLING_DEBUG") != "" {
		level = slog.LevelDebug
	}
	log := slog.New(privateLog{slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: level})})
	slog.SetDefault(log)
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if err := serve(ctx, log); err != nil {
		fmt.Fprintln(os.Stderr, "sable-wificalling:", private(err.Error()))
		os.Exit(1)
	}
}
