package main

import (
	"bufio"
	"fmt"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

// resourceSampler records system-wide CPU% and used memory once a second, and
// the summed RSS of the processes whose name starts with one of the tracked
// prefixes (worker, ffmpeg, backend). System-wide because ffmpeg processes
// come and go; the idle baseline taken before the run shows the noise floor.
type resourceSampler struct {
	tracked []string
	stop    chan struct{}
	wg      sync.WaitGroup

	mu        sync.Mutex
	cpu       []float64
	memUsedMB []float64
	rssMB     map[string][]float64
}

type resourceSummary struct {
	CPUAvgPct  float64            `json:"cpu_avg_pct"`
	CPUPeakPct float64            `json:"cpu_peak_pct"`
	MemPeakMB  float64            `json:"mem_used_peak_mb"`
	RSSPeakMB  map[string]float64 `json:"rss_peak_mb"`
	Samples    int                `json:"samples"`
}

func startSampler(tracked []string) *resourceSampler {
	s := &resourceSampler{tracked: tracked, stop: make(chan struct{}), rssMB: map[string][]float64{}}
	s.wg.Add(1)
	go s.loop()
	return s
}

func cpuTimes() (idle, total uint64) {
	f, err := os.Open("/proc/stat")
	if err != nil {
		return 0, 0
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	if !sc.Scan() {
		return 0, 0
	}
	fields := strings.Fields(sc.Text())[1:]
	for i, v := range fields {
		n, _ := strconv.ParseUint(v, 10, 64)
		total += n
		if i == 3 || i == 4 { // idle, iowait
			idle += n
		}
	}
	return idle, total
}

func memUsedMB() float64 {
	f, err := os.Open("/proc/meminfo")
	if err != nil {
		return 0
	}
	defer f.Close()
	var total, avail float64
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		var k string
		var v float64
		fmt.Sscanf(sc.Text(), "%s %f", &k, &v)
		switch k {
		case "MemTotal:":
			total = v
		case "MemAvailable:":
			avail = v
		}
	}
	return (total - avail) / 1024
}

func (s *resourceSampler) rss() map[string]float64 {
	out := map[string]float64{}
	entries, _ := os.ReadDir("/proc")
	for _, e := range entries {
		if _, err := strconv.Atoi(e.Name()); err != nil {
			continue
		}
		comm, err := os.ReadFile("/proc/" + e.Name() + "/comm")
		if err != nil {
			continue
		}
		name := strings.TrimSpace(string(comm))
		for _, p := range s.tracked {
			if strings.HasPrefix(name, p) {
				statm, err := os.ReadFile("/proc/" + e.Name() + "/statm")
				if err != nil {
					break
				}
				var size, res float64
				fmt.Sscanf(string(statm), "%f %f", &size, &res)
				out[p] += res * float64(os.Getpagesize()) / 1024 / 1024
				break
			}
		}
	}
	return out
}

func (s *resourceSampler) loop() {
	defer s.wg.Done()
	prevIdle, prevTotal := cpuTimes()
	t := time.NewTicker(time.Second)
	defer t.Stop()
	for {
		select {
		case <-s.stop:
			return
		case <-t.C:
			idle, total := cpuTimes()
			var pct float64
			if total > prevTotal {
				pct = 100 * (1 - float64(idle-prevIdle)/float64(total-prevTotal))
			}
			prevIdle, prevTotal = idle, total
			rss := s.rss()
			s.mu.Lock()
			s.cpu = append(s.cpu, pct)
			s.memUsedMB = append(s.memUsedMB, memUsedMB())
			for _, p := range s.tracked {
				s.rssMB[p] = append(s.rssMB[p], rss[p])
			}
			s.mu.Unlock()
		}
	}
}

func (s *resourceSampler) finish() resourceSummary {
	close(s.stop)
	s.wg.Wait()
	s.mu.Lock()
	defer s.mu.Unlock()
	sum := resourceSummary{RSSPeakMB: map[string]float64{}, Samples: len(s.cpu)}
	for _, v := range s.cpu {
		sum.CPUAvgPct += v
		if v > sum.CPUPeakPct {
			sum.CPUPeakPct = v
		}
	}
	if len(s.cpu) > 0 {
		sum.CPUAvgPct = round(sum.CPUAvgPct/float64(len(s.cpu)), 1)
	}
	sum.CPUPeakPct = round(sum.CPUPeakPct, 1)
	for _, v := range s.memUsedMB {
		if v > sum.MemPeakMB {
			sum.MemPeakMB = v
		}
	}
	sum.MemPeakMB = round(sum.MemPeakMB, 0)
	for p, vs := range s.rssMB {
		peak := 0.0
		for _, v := range vs {
			if v > peak {
				peak = v
			}
		}
		sum.RSSPeakMB[p] = round(peak, 0)
	}
	return sum
}

// idleBaseline samples the machine for d with nothing of ours running.
func idleBaseline(d time.Duration) float64 {
	s := startSampler(nil)
	time.Sleep(d)
	return s.finish().CPUAvgPct
}
