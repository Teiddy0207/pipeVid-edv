package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"strings"
	"time"
)

type hlsResult struct {
	Kind          string `json:"kind"`
	Video         string `json:"video"`
	Renditions    int    `json:"renditions"`
	Segments      int    `json:"segments_in_480p"`
	SegmentSecond string `json:"segment_target_s"`
	MasterMs      stats  `json:"master_playlist_ms"`
	VariantMs     stats  `json:"variant_playlist_ms"`
	SegmentTTFBMs stats  `json:"segment_ttfb_ms"`
	SegmentTotal  stats  `json:"segment_download_ms"`
	// FirstFrameMs: master → variant → first segment, back to back — the
	// time a cold player needs before it can start decoding.
	FirstFrameMs stats  `json:"cold_start_ms"`
	Timestamp    string `json:"ts"`
}

// runHLS measures what a player does against the object store: fetch the
// master playlist, a variant playlist and the segments of the 480p rendition.
func runHLS(args []string) error {
	fs := flag.NewFlagSet("hls", flag.ExitOnError)
	api := fs.String("api", "http://localhost:8080", "backend base URL")
	minio := fs.String("minio", "http://localhost:9000", "object store base URL")
	video := fs.String("video", "", "complete video id")
	n := fs.Int("n", 100, "repetitions of the cold-start sequence")
	_ = fs.Parse(args)
	if *video == "" {
		return fmt.Errorf("-video is required")
	}
	c := newClient()

	var meta struct {
		HLSUrl string `json:"hls_url"`
	}
	resp, err := c.Get(*api + "/v1/videos/" + *video)
	if err != nil {
		return err
	}
	_ = json.NewDecoder(resp.Body).Decode(&meta)
	resp.Body.Close()
	if meta.HLSUrl == "" {
		return fmt.Errorf("video %s has no hls_url (not complete / not public?)", *video)
	}
	base := *minio + meta.HLSUrl[:strings.LastIndex(meta.HLSUrl, "/")+1]

	get := func(url string) (body []byte, ttfb, total time.Duration, err error) {
		t := time.Now()
		r, err := c.Get(url)
		if err != nil {
			return nil, 0, 0, err
		}
		defer r.Body.Close()
		one := make([]byte, 1)
		if _, err := io.ReadFull(r.Body, one); err != nil {
			return nil, 0, 0, err
		}
		ttfb = time.Since(t)
		rest, _ := io.ReadAll(r.Body)
		return append(one, rest...), ttfb, time.Since(t), nil
	}

	master, _, _, err := get(base + "master.m3u8")
	if err != nil {
		return err
	}
	res := hlsResult{Kind: "B3", Video: *video, Timestamp: time.Now().Format(time.RFC3339), SegmentSecond: "4"}
	res.Renditions = strings.Count(string(master), "#EXT-X-STREAM-INF")

	var variant string
	for _, l := range strings.Split(string(master), "\n") {
		if strings.HasSuffix(strings.TrimSpace(l), ".m3u8") && strings.Contains(l, "480") {
			variant = strings.TrimSpace(l)
		}
	}
	if variant == "" {
		return fmt.Errorf("no 480p variant in master playlist")
	}
	vbody, _, _, err := get(base + variant)
	if err != nil {
		return err
	}
	var segs []string
	for _, l := range strings.Split(string(vbody), "\n") {
		if l = strings.TrimSpace(l); l != "" && !strings.HasPrefix(l, "#") {
			segs = append(segs, l)
		}
	}
	res.Segments = len(segs)

	var mm, vm, cold []float64
	for i := 0; i < *n; i++ {
		t := time.Now()
		_, _, mt, err := get(base + "master.m3u8")
		if err != nil {
			return err
		}
		_, _, vt, err := get(base + variant)
		if err != nil {
			return err
		}
		_, _, _, err = get(base + segs[0])
		if err != nil {
			return err
		}
		cold = append(cold, ms(time.Since(t)))
		mm, vm = append(mm, ms(mt)), append(vm, ms(vt))
	}
	var ttfb, tot []float64
	for _, s := range segs {
		for rep := 0; rep < 3; rep++ {
			_, f, t, err := get(base + s)
			if err != nil {
				return err
			}
			ttfb, tot = append(ttfb, ms(f)), append(tot, ms(t))
		}
	}
	res.MasterMs, res.VariantMs, res.FirstFrameMs = summarize(mm), summarize(vm), summarize(cold)
	res.SegmentTTFBMs, res.SegmentTotal = summarize(ttfb), summarize(tot)
	enc, _ := json.Marshal(res)
	fmt.Println(string(enc))
	logf("HLS %s: master p95 %.1f ms, variant p95 %.1f ms, segment TTFB p95 %.1f ms, cold start p95 %.1f ms (%d segments)",
		*video, res.MasterMs.P95, res.VariantMs.P95, res.SegmentTTFBMs.P95, res.FirstFrameMs.P95, len(segs))
	return nil
}
