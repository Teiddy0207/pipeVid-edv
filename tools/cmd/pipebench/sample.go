package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"strings"
	"time"
)

// runSample records CPU/RAM for -d while another tool (k6) generates the load,
// and prints the summary as one JSON line.
func runSample(args []string) error {
	fs := flag.NewFlagSet("sample", flag.ExitOnError)
	d := fs.Duration("d", 30*time.Second, "how long to sample")
	procs := fs.String("procs", "pipevid-backend,redis-server,postgres", "process-name prefixes whose RSS is tracked")
	_ = fs.Parse(args)

	s := startSampler(strings.Split(*procs, ","))
	time.Sleep(*d)
	enc, _ := json.Marshal(s.finish())
	fmt.Println(string(enc))
	return nil
}
