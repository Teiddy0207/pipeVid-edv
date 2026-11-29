package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

type transcodeResult struct {
	Label     string `json:"label"`
	Kind      string `json:"kind"`
	N         int    `json:"n"`
	Workers   int    `json:"workers"`
	File      string `json:"file"`
	FileBytes int64  `json:"file_bytes"`
	OK        int    `json:"ok"`
	Failed    int    `json:"failed"`
	Timestamp string `json:"ts"`

	UploadURLMs stats `json:"upload_url_ms"`
	PutMs       stats `json:"put_to_storage_ms"`
	// ConfirmMs is the latency of POST /studio/confirm-upload — the API call
	// that starts the transcode. "p95 upload" of the proposal (B1).
	ConfirmMs stats `json:"confirm_upload_ms"`
	// ConfirmSamplesMs are the raw confirm-upload latencies, so a p95 can be
	// computed over many runs (N stated) instead of per batch of 1/5/20.
	ConfirmSamplesMs []float64 `json:"confirm_samples_ms"`
	// VideoIDs (all jobs, in order) join the result with the per-job DB
	// timestamps (queued_at, job_published_at, transcode_*).
	VideoIDs []string `json:"video_ids"`
	// Statuses is the final status of every job (complete / failed / timeout).
	Statuses []string `json:"statuses"`
	// T2 = upload confirmed → playable, from the database timestamps.
	T2S         stats `json:"t2_s"`
	QueueWaitS  stats `json:"queue_wait_s"`
	TranscodeS  stats `json:"transcode_s"`
	ClientDoneS stats `json:"client_done_s"`

	WallS            float64 `json:"wall_s"`
	ThroughputPerMin float64 `json:"throughput_job_per_min"`

	IdleCPUPct float64         `json:"idle_cpu_pct"`
	Resources  resourceSummary `json:"resources"`
}

type job struct {
	videoID            string
	uploadURLMs, putMs float64
	confirmMs          float64
	doneS              float64
	status             string
	err                error
}

func runTranscode(args []string) error {
	fs := flag.NewFlagSet("transcode", flag.ExitOnError)
	api := fs.String("api", "http://localhost:8080", "backend base URL")
	n := fs.Int("n", 1, "number of concurrent jobs")
	file := fs.String("file", "", "video to upload (≤ 2 min)")
	label := fs.String("label", "queue", "experiment label (queue | sync)")
	kind := fs.String("kind", "B1", "experiment tag written to the result")
	workers := fs.Int("workers", 1, "number of transcode workers running (metadata)")
	timeout := fs.Duration("timeout", 60*time.Minute, "give up waiting for the jobs after this long")
	dbc := fs.String("db-container", "db", "Postgres container name")
	procs := fs.String("procs", "ffmpeg,pipevid-transco,pipevid-backend", "process-name prefixes whose RSS is tracked")
	idle := fs.Duration("idle", 5*time.Second, "idle CPU baseline duration before the run")
	_ = fs.Parse(args)
	if *file == "" {
		return fmt.Errorf("-file is required")
	}
	st, err := os.Stat(*file)
	if err != nil {
		return err
	}

	c := newClient()
	token, err := registerAndLogin(c, *api, "bench")
	if err != nil {
		return err
	}

	logf("idle CPU baseline (%s)…", *idle)
	idleCPU := idleBaseline(*idle)
	logf("[%s n=%d] uploading %s (%.1f MB) × %d to storage…", *label, *n, *file, float64(st.Size())/1e6, *n)

	sampler := startSampler(strings.Split(*procs, ","))
	jobs := make([]*job, *n)
	for i := range jobs {
		jobs[i] = &job{}
	}

	// Phase 1: every client gets its upload URL and PUTs the file.
	var upWG sync.WaitGroup
	for i := range jobs {
		upWG.Add(1)
		go func(j *job, i int) {
			defer upWG.Done()
			j.err = uploadOne(c, *api, token, *file, st.Size(), fmt.Sprintf("bench %s n=%d #%d", *label, *n, i), j)
		}(jobs[i], i)
	}
	upWG.Wait()
	for _, j := range jobs {
		if j.err != nil {
			sampler.finish()
			return fmt.Errorf("upload phase: %w", j.err)
		}
	}

	// Phase 2: all N confirms fire at the same instant — N concurrent jobs.
	logf("confirming %d uploads at once…", *n)
	var wg sync.WaitGroup
	start := make(chan struct{})
	var t0 time.Time
	deadline := time.Now().Add(*timeout)
	for _, j := range jobs {
		wg.Add(1)
		go func(j *job) {
			defer wg.Done()
			<-start
			ts := time.Now()
			_, err := postJSON(c, *api+"/v1/studio/confirm-upload", token, map[string]string{"video_id": j.videoID}, nil)
			j.confirmMs = ms(time.Since(ts))
			if err != nil {
				j.err = err
				j.status = "confirm_failed"
				return
			}
			j.status = waitDone(c, *api, token, j.videoID, deadline)
			j.doneS = round(time.Since(t0).Seconds(), 2)
		}(j)
	}
	t0 = time.Now()
	close(start)
	wg.Wait()
	wall := time.Since(t0).Seconds()
	res := sampler.finish()

	out := transcodeResult{
		Label: *label, Kind: *kind, N: *n, Workers: *workers, File: *file, FileBytes: st.Size(),
		Timestamp: time.Now().Format(time.RFC3339), WallS: round(wall, 2), IdleCPUPct: idleCPU, Resources: res,
	}
	var up, put, conf, done []float64
	var ids []string
	for _, j := range jobs {
		up = append(up, j.uploadURLMs)
		put = append(put, j.putMs)
		conf = append(conf, j.confirmMs)
		if j.status == "complete" {
			out.OK++
			done = append(done, j.doneS)
			ids = append(ids, "'"+j.videoID+"'")
		} else {
			out.Failed++
			logf("job %s ended as %q: %v", j.videoID, j.status, j.err)
		}
	}
	out.UploadURLMs, out.PutMs, out.ConfirmMs, out.ClientDoneS = summarize(up), summarize(put), summarize(conf), summarize(done)
	out.ConfirmSamplesMs = conf
	for _, j := range jobs {
		out.VideoIDs = append(out.VideoIDs, j.videoID)
		out.Statuses = append(out.Statuses, j.status)
	}
	if wall > 0 {
		out.ThroughputPerMin = round(float64(out.OK)/wall*60, 2)
	}

	if len(ids) > 0 {
		rows, err := sql(*dbc, `SELECT EXTRACT(EPOCH FROM queued_at), EXTRACT(EPOCH FROM transcode_started_at), EXTRACT(EPOCH FROM transcode_completed_at) FROM videos WHERE id IN (`+strings.Join(ids, ",")+`)`)
		if err != nil {
			logf("warning: timestamps unavailable: %v", err)
		} else {
			var t2, qw, tr []float64
			for _, line := range strings.Split(rows, "\n") {
				f := strings.Split(line, "|")
				if len(f) != 3 {
					continue
				}
				q, _ := strconv.ParseFloat(f[0], 64)
				s, _ := strconv.ParseFloat(f[1], 64)
				e, _ := strconv.ParseFloat(f[2], 64)
				t2 = append(t2, round(e-q, 2))
				qw = append(qw, round(s-q, 2))
				tr = append(tr, round(e-s, 2))
			}
			out.T2S, out.QueueWaitS, out.TranscodeS = summarize(t2), summarize(qw), summarize(tr)
		}
	}

	enc, _ := json.Marshal(out)
	fmt.Println(string(enc))
	logf("[%s n=%d] ok=%d failed=%d  confirm p95=%.0f ms  T2 p95=%.1f s  wall=%.1f s  %.1f job/min  cpu avg/peak=%.0f/%.0f%% (idle %.0f%%)",
		*label, *n, out.OK, out.Failed, out.ConfirmMs.P95, out.T2S.P95, out.WallS, out.ThroughputPerMin, res.CPUAvgPct, res.CPUPeakPct, idleCPU)
	if out.Failed > 0 {
		return fmt.Errorf("%d of %d jobs did not complete", out.Failed, *n)
	}
	return nil
}

func uploadOne(c *http.Client, api, token, file string, size int64, title string, j *job) error {
	var up struct {
		VideoID   string `json:"video_id"`
		UploadURL string `json:"upload_url"`
	}
	t := time.Now()
	if _, err := postJSON(c, api+"/v1/studio/upload-url", token,
		map[string]string{"title": title, "file_name": "clip.mp4", "visibility": "public"}, &up); err != nil {
		return err
	}
	j.uploadURLMs = ms(time.Since(t))
	j.videoID = up.VideoID

	f, err := os.Open(file)
	if err != nil {
		return err
	}
	defer f.Close()
	req, err := http.NewRequest(http.MethodPut, up.UploadURL, f)
	if err != nil {
		return err
	}
	req.ContentLength = size
	req.Header.Set("Content-Type", "video/mp4")
	t = time.Now()
	resp, err := c.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, resp.Body)
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("PUT to storage -> %d", resp.StatusCode)
	}
	j.putMs = ms(time.Since(t))
	return nil
}

func waitDone(c *http.Client, api, token, id string, deadline time.Time) string {
	for time.Now().Before(deadline) {
		req, _ := http.NewRequest(http.MethodGet, api+"/v1/videos/"+id, nil)
		req.Header.Set("Authorization", "Bearer "+token)
		resp, err := c.Do(req)
		if err == nil {
			var v struct {
				Status string `json:"status"`
			}
			_ = json.NewDecoder(resp.Body).Decode(&v)
			resp.Body.Close()
			if v.Status == "complete" || v.Status == "failed" {
				return v.Status
			}
		}
		time.Sleep(500 * time.Millisecond)
	}
	return "timeout"
}
