package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"sync"
	"sync/atomic"
)

// runTickets issues n one-time view tickets for a video and writes them as a
// JSON array. bench/k6/views.js redeems each exactly once, so the measured
// request is the real POST /videos/:id/views, not ticket handling.
func runTickets(args []string) error {
	fs := flag.NewFlagSet("tickets", flag.ExitOnError)
	api := fs.String("api", "http://localhost:8080", "backend base URL")
	video := fs.String("video", "", "public, complete video id")
	n := fs.Int("n", 1000, "number of tickets")
	conc := fs.Int("c", 64, "parallel requests")
	out := fs.String("out", "tickets.json", "output file")
	_ = fs.Parse(args)
	if *video == "" {
		return fmt.Errorf("-video is required")
	}

	c := newClient()
	tickets := make([]string, *n)
	var next, failed int64
	var wg sync.WaitGroup
	for w := 0; w < *conc; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for {
				i := int(atomic.AddInt64(&next, 1)) - 1
				if i >= *n {
					return
				}
				var r struct {
					Ticket string `json:"ticket"`
				}
				if _, err := postJSON(c, *api+"/v1/videos/"+*video+"/view-session", "", map[string]string{}, &r); err != nil || r.Ticket == "" {
					atomic.AddInt64(&failed, 1)
					continue
				}
				tickets[i] = r.Ticket
			}
		}()
	}
	wg.Wait()
	if failed > 0 {
		return fmt.Errorf("%d of %d tickets could not be issued", failed, *n)
	}
	data, _ := json.Marshal(tickets)
	if err := os.WriteFile(*out, data, 0o600); err != nil {
		return err
	}
	logf("wrote %d tickets to %s", *n, *out)
	return nil
}
