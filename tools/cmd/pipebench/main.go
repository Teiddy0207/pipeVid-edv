// pipebench drives the experiments of the evaluation chapter against a running
// PipeVid stack:
//
//	pipebench transcode -n 20 -file clip.mp4 -label queue   # B1 / B3 / B4
//	pipebench tickets   -n 30000 -video <id> -out t.json    # input of bench/k6/views.js
//	pipebench authtickets -tokens t.json -videos v.json -n 30000 -out e.json  # B2, logged-in viewers
//	pipebench hls       -video <id> -n 200                  # B3 (HLS fetch latency)
//	pipebench sample    -d 35s -procs pipevid-backend,redis     # CPU/RAM while another tool runs
//
// Stdlib only. Every result is printed as one JSON line (stdout) so the run
// scripts can append it to bench/results/*.jsonl; human-readable progress goes
// to stderr.
package main

import (
	"fmt"
	"os"
)

func main() {
	if len(os.Args) < 2 {
		usage()
	}
	var err error
	switch os.Args[1] {
	case "transcode":
		err = runTranscode(os.Args[2:])
	case "tickets":
		err = runTickets(os.Args[2:])
	case "authtickets":
		err = runAuthTickets(os.Args[2:])
	case "hls":
		err = runHLS(os.Args[2:])
	case "sample":
		err = runSample(os.Args[2:])
	default:
		usage()
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "error:", err)
		os.Exit(1)
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, "usage: pipebench transcode|tickets|authtickets|hls|sample [flags]")
	os.Exit(2)
}
