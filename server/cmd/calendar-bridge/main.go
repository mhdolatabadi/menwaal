// Command calendar-bridge copies a CalDAV calendar (for example Zimbra on a
// private network) into a Menval calendar feed. Run it on a machine that can
// reach the calendar server; the calendar password never leaves that machine.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"
	_ "time/tzdata" // Resolve calendar TZIDs on machines without zoneinfo.

	"github.com/mhdolatabadi/menwaal/server/internal/feedbridge"
)

func main() {
	if err := run(); err != nil {
		slog.Error("calendar bridge stopped", "error", err)
		os.Exit(1)
	}
}

// secret reads a value from a file (trailing newline removed) or, when no
// file is given, from an environment variable. Values are never logged.
func secret(file, env string) (string, error) {
	if file != "" {
		data, err := os.ReadFile(file)
		if err != nil {
			return "", fmt.Errorf("read %s: %w", file, err)
		}
		return strings.TrimRight(string(data), "\r\n"), nil
	}
	return os.Getenv(env), nil
}

func run() error {
	var (
		calendarURL  = flag.String("calendar-url", os.Getenv("BRIDGE_CALENDAR_URL"), "CalDAV calendar collection URL, e.g. https://mail.example/dav/user@example/Calendar/")
		username     = flag.String("username", os.Getenv("BRIDGE_USERNAME"), "calendar account username")
		passwordFile = flag.String("password-file", "", "file holding the calendar password (default: $BRIDGE_PASSWORD)")
		menvalURL    = flag.String("menval-url", os.Getenv("BRIDGE_MENVAL_URL"), "Menval base URL, e.g. https://menwaal.ir")
		tokenFile    = flag.String("token-file", "", "file holding the Menval feed token (default: $BRIDGE_FEED_TOKEN)")
		pastDays     = flag.Int("past-days", 14, "days before today to copy")
		futureDays   = flag.Int("future-days", 60, "days after today to copy")
		interval     = flag.Duration("interval", 10*time.Minute, "time between syncs; 0 syncs once and exits")
		busyOnly     = flag.Bool("busy-only", false, "send only busy time ranges, without event titles")
		zoneName     = flag.String("time-zone", "Asia/Tehran", "zone for floating times and unknown TZIDs")
	)
	flag.Parse()

	password, err := secret(*passwordFile, "BRIDGE_PASSWORD")
	if err != nil {
		return err
	}
	token, err := secret(*tokenFile, "BRIDGE_FEED_TOKEN")
	if err != nil {
		return err
	}
	zone, err := time.LoadLocation(*zoneName)
	if err != nil {
		return fmt.Errorf("unknown -time-zone %q", *zoneName)
	}
	switch {
	case *calendarURL == "" || *username == "" || password == "" || *menvalURL == "" || token == "":
		return errors.New("calendar URL, username, password, Menval URL and feed token are required (see -h)")
	case feedbridge.ValidateURL(*calendarURL) != nil:
		return fmt.Errorf("-calendar-url %v", feedbridge.ValidateURL(*calendarURL))
	case feedbridge.ValidateURL(*menvalURL) != nil:
		return fmt.Errorf("-menval-url %v", feedbridge.ValidateURL(*menvalURL))
	case *pastDays < 0 || *futureDays < 1 || *pastDays+*futureDays > 180:
		return errors.New("-past-days and -future-days must cover 1 to 180 days")
	case *interval != 0 && *interval < time.Minute:
		return errors.New("-interval must be 0 or at least 1m")
	}

	config := feedbridge.Config{
		CalendarURL: *calendarURL, Username: *username, Password: password,
		MenvalURL: *menvalURL, FeedToken: token,
		PastDays: *pastDays, FutureDays: *futureDays,
		Options: feedbridge.Options{BusyOnly: *busyOnly, Zone: zone},
		Client: &http.Client{
			Timeout: 60 * time.Second,
			// Never follow a redirect with credentials attached.
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	for {
		result, err := feedbridge.Sync(ctx, config, time.Now())
		if err != nil {
			if *interval == 0 {
				return err
			}
			slog.Warn("sync failed; will retry", "error", err)
		} else {
			slog.Info("synced", "events", result.Pushed, "skipped", result.Skipped)
		}
		if *interval == 0 {
			return nil
		}
		select {
		case <-ctx.Done():
			return nil
		case <-time.After(*interval):
		}
	}
}
