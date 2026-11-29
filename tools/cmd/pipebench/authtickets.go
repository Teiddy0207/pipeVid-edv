package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"sync"
	"sync/atomic"
)

// authEntry is one planned view: viewer (index into the tokens file), video
// and a real one-time ticket for that video. bench/k6/views_auth.js redeems
// entry i with tokens[T] as the logged-in viewer.
type authEntry struct {
	V string `json:"v"` // video id
	K string `json:"k"` // ticket
	T int    `json:"t"` // token index
	P int    `json:"p"` // pair index (viewer × video), for the reference set
}

// runAuthTickets plans B2 as logged-in viewers (GVHD 22/11 §4.1): the views go
// through the normal ticket flow (POST /videos/:id/view-session, then wait
// ≥ 10 s before redeeming — the caller sleeps after this command), with the
// same 60 s one-view-per-viewer-per-video rule as production and no
// BENCHMARK_MODE. Pairs (viewer, video) p = offset … offset+n−1 are enumerated
// over tokens × videos, so within one run every pair is distinct; with -dup k
// each pair gets k separate tickets in a row (the duplicate set: only the
// first may count).
func runAuthTickets(args []string) error {
	fs := flag.NewFlagSet("authtickets", flag.ExitOnError)
	api := fs.String("api", "http://localhost:8080", "backend base URL")
	tokensF := fs.String("tokens", "tokens.json", "JSON array of access tokens (one per viewer)")
	videosF := fs.String("videos", "videos.json", "JSON array of public, complete video ids")
	n := fs.Int("n", 1000, "number of distinct (viewer, video) pairs")
	offset := fs.Int("offset", 0, "first pair index")
	dup := fs.Int("dup", 1, "tickets per pair (1 = valid set, >1 = duplicate set)")
	conc := fs.Int("c", 64, "parallel requests")
	out := fs.String("out", "entries.json", "output file")
	_ = fs.Parse(args)

	var tokens, videos []string
	for f, dst := range map[string]*[]string{*tokensF: &tokens, *videosF: &videos} {
		b, err := os.ReadFile(f)
		if err != nil {
			return err
		}
		if err := json.Unmarshal(b, dst); err != nil {
			return fmt.Errorf("%s: %w", f, err)
		}
	}
	pairs := len(tokens) * len(videos)
	if *n > pairs {
		return fmt.Errorf("need %d distinct pairs, only %d viewers × %d videos = %d", *n, len(tokens), len(videos), pairs)
	}

	entries := make([]authEntry, *n**dup)
	for i := range entries {
		p := (*offset + i / *dup) % pairs
		entries[i] = authEntry{T: p % len(tokens), V: videos[p/len(tokens)], P: p}
	}

	c := newClient()
	var next, failed int64
	var wg sync.WaitGroup
	for w := 0; w < *conc; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for {
				i := int(atomic.AddInt64(&next, 1)) - 1
				if i >= len(entries) {
					return
				}
				var r struct {
					Ticket string `json:"ticket"`
				}
				e := &entries[i]
				if _, err := postJSON(c, *api+"/v1/videos/"+e.V+"/view-session", tokens[e.T], map[string]string{}, &r); err != nil || r.Ticket == "" {
					atomic.AddInt64(&failed, 1)
					continue
				}
				e.K = r.Ticket
			}
		}()
	}
	wg.Wait()
	if failed > 0 {
		return fmt.Errorf("%d of %d tickets could not be issued", failed, len(entries))
	}
	data, _ := json.Marshal(entries)
	if err := os.WriteFile(*out, data, 0o600); err != nil {
		return err
	}
	logf("wrote %d entries (%d pairs × %d) to %s", len(entries), *n, *dup, *out)
	return nil
}
